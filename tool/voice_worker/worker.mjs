import { createRemoteJWKSet, jwtVerify } from "jose";
import { budget, check, Failure, step } from "./room.mjs";

const keys = createRemoteJWKSet(
  new URL("https://firebaseappcheck.googleapis.com/v1/jwks"),
);
const reply = (body, status = 200) =>
  Response.json(body, {
    status,
    headers: { "Cache-Control": "no-store" },
  });

export default {
  async fetch(request, env) {
    if (request.method !== "POST" || new URL(request.url).pathname !== "/call")
      return reply({}, 404);
    const size = Number(request.headers.get("content-length"));
    if (!(size > 0 && size <= 98304)) return reply({}, 413);
    try {
      const token = request.headers.get("X-Firebase-AppCheck");
      const { payload } = await jwtVerify(token, keys, {
        algorithms: ["RS256"],
        issuer: "https://firebaseappcheck.googleapis.com/" + env.NUMBER,
        audience: "projects/" + env.NUMBER,
        requiredClaims: ["exp", "sub"],
      });
      check(payload.sub === env.IOS_APP, 403);
    } catch {
      return reply({ stage: "appCheck" }, 403);
    }
    return env.ROOM.get(env.ROOM.idFromName("pilot")).fetch(request);
  },
};

export class Room {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
    this.cache = new Map();
  }

  async member(headers, uid) {
    const { PROJECT, TEAM } = this.env;
    const auth = headers.get("authorization");
    check(
      /^Bearer \S+$/.test(auth) &&
        /^[\w-]{1,128}$/.test(uid) &&
        typeof uid === "string" &&
        TEAM &&
        /^[\w-]+$/.test(TEAM),
      403,
    );
    const cached = this.cache.get(uid);
    if (
      cached &&
      cached.team === TEAM &&
      cached.auth === auth &&
      cached.until > Date.now()
    )
      return cached;
    // Firestore rules only allow the owner to GET users/{uid}. Also require
    // the canonical member document, since teamId alone is not membership.
    const read = async (path) => {
      const r = await fetch(
        "https://firestore.googleapis.com/v1/projects/" +
          PROJECT +
          "/databases/(default)/documents/" +
          path,
        {
          headers: {
            Authorization: auth,
            "X-Firebase-AppCheck": headers.get("X-Firebase-AppCheck"),
          },
          signal: AbortSignal.timeout(2500),
          redirect: "manual",
        },
      );
      check(r.ok, 403);
      return (await r.json()).fields;
    };
    check((await read("users/" + uid)).teamId?.stringValue === TEAM, 403);
    const member = await read("teams/" + TEAM + "/members/" + uid);
    const name = member.displayName?.stringValue?.trim().slice(0, 24);
    check(name, 403);
    const user = { uid, auth, name, team: TEAM, until: Date.now() + 30000 };
    if (this.cache.size >= 32) this.cache.clear();
    this.cache.set(uid, user);
    return user;
  }

  async api(path, body, method = "POST") {
    const { APP_ID, APP_SECRET } = this.env;
    const r = await fetch(
      "https://rtc.live.cloudflare.com/v1/apps/" + APP_ID + "/sessions/" + path,
      {
        method,
        headers: {
          Authorization: "Bearer " + APP_SECRET,
          "Content-Type": "application/json",
        },
        body: body && JSON.stringify(body),
        signal: AbortSignal.timeout(method === "GET" ? 15000 : 4000),
        redirect: "manual",
      },
    );
    if (r.status === 410 && method === "GET") return { gone: true };
    check(r.ok, 502);
    const result = await r.json();
    check(!result.errorCode, 502);
    return result;
  }

  async save(state) {
    const db = this.ctx.storage;
    const now = Date.now();
    for (const p of state.peers) {
      if (p.until <= now) p.closing = true;
      if (p.closing) p.retryAt ??= now;
    }
    await db.put("state", state);
    if (state.peers.length) {
      await db.setAlarm(
        Math.min(...state.peers.map((p) => (p.closing ? p.retryAt : p.until))),
      );
    } else {
      await db.deleteAlarm();
    }
  }

  async closePeer(p) {
    try {
      if (p.failures || p.until < Date.now() - 30000) {
        const session = await this.api(p.sessionId, undefined, "GET");
        if (session.gone === true) return true;
      }
    } catch {
      // A failed inspection does not prove closure. Still try force-close.
    }
    try {
      const result = await this.api(
        p.sessionId + "/tracks/close",
        { force: true, tracks: p.mids.map((mid) => ({ mid })) },
        "PUT",
      );
      return (
        result.tracks?.length === p.mids.length &&
        p.mids.every((mid) =>
          result.tracks.some(
            (t) =>
              String(t.mid) === mid &&
              (!t.errorCode || t.errorCode === "close_track_error"),
          ),
        )
      );
    } catch {
      return false;
    }
  }

  async run(request) {
    const db = this.ctx.storage;
    const state = (await db.get("state")) ?? { peers: [] };
    let data;
    try {
      if (request) {
        data = await request.json().catch(() => null);
        check(
          data &&
            data.team === this.env.TEAM &&
            this.env.APP_SECRET &&
            this.env.APP_ID,
          403,
        );
        const user = await this.member(request.headers, data.uid);
        const now = Date.now();
        if (data.op === "preflight") {
          // Validate the window without reserving bandwidth or starting the SFU.
          budget({ ...state }, this.env, now);
          check(!state.team || state.team === data.team, 503);
          return reply({ ready: true });
        }
        const lease = budget(state, this.env, now);
        check(!state.team || state.team === data.team, 503);
        state.team = data.team;
        for (const p of state.peers) {
          if (p.talk && now >= p.deadline) p.stoppedBy ??= "時間制限";
        }
        const result = await step(
          state.peers,
          user,
          data,
          this.api.bind(this),
          now,
          lease.until,
        );
        return reply({ ...result, near: lease.near, lease: lease.until - now });
      }
    } catch (e) {
      const status = e instanceof Failure ? e.status : 502;
      if (status === 429 || status === 503) {
        for (const p of state.peers) p.closing = true;
      }
      return reply({}, status);
    } finally {
      await this.save(state);
    }
  }

  fetch(request) {
    return this.ctx.blockConcurrencyWhile(() => this.run(request));
  }

  async alarm() {
    const db = this.ctx.storage;
    // Make expiry irreversible before releasing the lock for SFU network I/O.
    const due = await this.ctx.blockConcurrencyWhile(async () => {
      const state = (await db.get("state")) ?? { peers: [] };
      const now = Date.now();
      const pending = state.peers.filter(
        (p) => (p.closing ? (p.retryAt ?? 0) : p.until) <= now,
      );
      for (const p of pending) {
        p.closing = true;
        p.retryAt = now + 22000;
      }
      await this.save(state);
      return pending;
    });
    if (!due.length) return;
    const closed = await Promise.all(due.map((p) => this.closePeer(p)));
    await this.ctx.blockConcurrencyWhile(async () => {
      // A new join may have reused the user ID while close was in flight.
      const state = await db.get("state");
      state.peers = state.peers.filter((p) => {
        const i = due.findIndex(
          (q) => q.key === p.key && q.sessionId === p.sessionId,
        );
        if (i < 0 || !p.closing) return true;
        if (closed[i]) return false;
        p.failures = Math.min((p.failures ?? 0) + 1, 6);
        p.retryAt = Date.now() + 5000 * 2 ** (p.failures - 1);
        console.warn("Voice track closure deferred");
        return true;
      });
      await this.save(state);
    });
  }
}
