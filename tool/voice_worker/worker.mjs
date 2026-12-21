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
        signal: AbortSignal.timeout(4000),
        redirect: "manual",
      },
    );
    check(r.ok, 502);
    const result = await r.json();
    check(!result.errorCode, 502);
    return result;
  }

  async cleanup(state) {
    const expired = state.peers.filter(
      (p) => p.closing || p.until <= Date.now(),
    );
    await Promise.all(
      expired.map(async (p) => {
        p.closing = true;
        try {
          const result = await this.api(
            p.sessionId + "/tracks/close",
            { force: true, tracks: p.mids.map((mid) => ({ mid })) },
            "PUT",
          );
          check(
            result.tracks?.length === p.mids.length &&
              !result.tracks.some((t) => t.errorCode),
            502,
          );
          state.peers = state.peers.filter((peer) => peer !== p);
        } catch {
          console.error("Voice track closure unconfirmed. Check SFU.");
        }
      }),
    );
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
        if (data.op === "join") await this.cleanup(state);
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
      await db.put("state", state);
      if (state.peers.length) {
        await db.setAlarm(Date.now() + 5000);
        await this.cleanup(state);
        await db.put("state", state);
        if (state.peers.length)
          await db.setAlarm(
            Math.min(
              ...state.peers.map((p) =>
                p.closing ? Date.now() + 5000 : p.until,
              ),
            ),
          );
        else await db.deleteAlarm();
      }
    }
  }

  fetch(request) {
    return this.ctx.blockConcurrencyWhile(() => this.run(request));
  }
  alarm() {
    return this.ctx.blockConcurrencyWhile(() => this.run());
  }
}
