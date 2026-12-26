import { createRemoteJWKSet, jwtVerify } from "jose";
import {
  boatLabel,
  budget,
  check,
  checkOffer,
  Failure,
  isLive,
  maxPeers,
  maxSessions,
  maxMids,
  missing,
  press,
  settle,
  snapshot,
  stop,
  trackOk,
} from "./room.mjs";
import {
  address,
  arm,
  buttonsOf,
  canHear,
  depart,
  inherit,
  review,
  select,
  stale,
  trackNames,
  wanted,
} from "./direct.mjs";

const keys = createRemoteJWKSet(
  new URL("https://firebaseappcheck.googleapis.com/v1/jwks"),
);
// An answer grows by about 1 KB for every participant.
const maxMessage = 262144;
const answerMs = 15000;
// Each check reads Firestore twice. Fifty phones share its free daily reads.
const memberMs = 300000;
const saveEveryMs = 10000;
// A free Worker may make 50 outgoing requests per event. Larger rooms continue
// in the next alarm.
const syncsPerEvent = 40;
const syncsPerAlarm = 10;
const closesPerAlarm = 10;
const tracksPerCall = 64;

async function attest(token, env) {
  try {
    const { payload } = await jwtVerify(token, keys, {
      algorithms: ["RS256"],
      issuer: "https://firebaseappcheck.googleapis.com/" + env.NUMBER,
      audience: "projects/" + env.NUMBER,
      requiredClaims: ["exp", "sub"],
    });
    return [env.IOS_APP, env.ANDROID_APP].filter(Boolean).includes(payload.sub);
  } catch {
    return false;
  }
}

const refuse = (status) =>
  new Response(null, { status, headers: { "Cache-Control": "no-store" } });

export default {
  async fetch(request, env) {
    if (new URL(request.url).pathname !== "/call") return refuse(404);
    if (request.headers.get("Upgrade") !== "websocket") return refuse(426);
    // 401 means the app attestation only. Membership failures are 403.
    if (!(await attest(request.headers.get("X-Firebase-AppCheck"), env)))
      return refuse(401);
    return env.ROOM.get(env.ROOM.idFromName("pilot")).fetch(request);
  },
};

function send(ws, body) {
  try {
    ws.send(JSON.stringify(body));
  } catch {
    // The peer lease, not the socket, decides when a participant is gone.
  }
}
function hangUp(ws, code) {
  try {
    ws.close(code);
  } catch {
    // Already closed.
  }
}

// All state changes are synchronous on this.state. Network calls never hold a
// room-wide lock: one slow phone must not delay the others.
export class Room {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
    ctx.blockConcurrencyWhile(async () => {
      this.state = (await ctx.storage.get("state")) ?? { peers: [] };
      this.alarmAt = await ctx.storage.getAlarm();
      // An SFU call was cut off by a restart. Its outcome is unknown.
      for (const p of this.state.peers) {
        p.subs ??= [];
        if (p.mutating) {
          delete p.mutating;
          p.closing = true;
        }
      }
      await this.save();
    });
  }

  // --- storage -----------------------------------------------------------

  // A renewal alone may be stored late: leases outlive the gap after a restart.
  async save(renewal = false) {
    const { storage } = this.ctx;
    const now = Date.now();
    const { peers } = this.state;
    for (const p of peers) {
      if (p.until <= now) this.retire(p);
      if (p.closing) p.retryAt ??= now;
    }
    const jobs = [];
    if (!renewal || this.departed || !(now - this.savedAt < saveEveryMs)) {
      this.savedAt = now;
      jobs.push(storage.put("state", this.state));
    }
    if (peers.length) {
      // Renewals move leases later. An early alarm just re-arms itself, which
      // costs far fewer writes than moving the alarm on every renewal.
      const next = Math.min(
        ...peers.map((p) => (p.closing ? p.retryAt : p.until)),
        this.unsynced ? now : Infinity,
      );
      if (this.alarmAt == null || next < this.alarmAt) {
        this.alarmAt = next;
        jobs.push(storage.setAlarm(next));
      }
    }
    await Promise.all(jobs);
    // Every retirement is followed by a save, so nobody keeps a ghost.
    if (this.departed) {
      this.departed = false;
      this.broadcast();
    }
  }

  // --- external services -------------------------------------------------

  async member({ uid, team, auth, proof }) {
    const { PROJECT, TEAM } = this.env;
    check(
      TEAM &&
        /^[\w-]+$/.test(TEAM) &&
        team === TEAM &&
        /^Bearer \S+$/.test(auth) &&
        /^[\w-]{1,128}$/.test(uid),
      403,
    );
    // Firestore rules only allow the owner to GET users/{uid}. Also require
    // the canonical member document, since teamId alone is not membership.
    const read = async (path) => {
      const r = await fetch(
        "https://firestore.googleapis.com/v1/projects/" +
          PROJECT +
          "/databases/(default)/documents/" +
          path,
        {
          headers: { Authorization: auth, "X-Firebase-AppCheck": proof },
          signal: AbortSignal.timeout(4000),
          redirect: "manual",
        },
      );
      // Only a definite refusal ends a call. An outage is retried by the lease.
      check(r.ok, [401, 403, 404].includes(r.status) ? 403 : 502);
      return (await r.json()).fields ?? {};
    };
    check((await read("users/" + uid)).teamId?.stringValue === TEAM, 403);
    const member = await read("teams/" + TEAM + "/members/" + uid);
    const name = member.displayName?.stringValue?.trim().slice(0, 24);
    check(name, 403);
    return name;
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
        signal: AbortSignal.timeout(method === "GET" ? 15000 : 8000),
        redirect: "manual",
      },
    );
    if (r.status === 410 && method === "GET") return { gone: true };
    check(r.ok, 502);
    const result = await r.json();
    check(!result.errorCode, 502);
    return result;
  }

  // One SFU change at a time per session. A failure leaves the session in an
  // unknown state, so it is replaced instead of retried.
  async mutate(p, run) {
    check(!p.mutating && !p.closing, 409);
    p.mutating = true;
    await this.save();
    try {
      const result = await run();
      check(!p.closing, 409);
      return result;
    } catch (e) {
      this.retire(p);
      throw e;
    } finally {
      delete p.mutating;
    }
  }

  // --- participants ------------------------------------------------------

  sockets() {
    return this.ctx
      .getWebSockets()
      .filter((ws) => ws.readyState === 1)
      .map((ws) => ({ ws, at: ws.deserializeAttachment() ?? {} }));
  }

  socketOf(p) {
    return this.sockets().find(({ at }) => at.key === p.key)?.ws;
  }

  // Stop using a session. The alarm confirms the SFU closure separately.
  retire(p) {
    if (p.closing) return;
    settle(this.state, this.state.peers, Date.now());
    p.closing = true;
    p.talk = null;
    this.departed = true;
    for (const { ws, at } of this.sockets()) {
      if (at.key !== p.key) continue;
      ws.serializeAttachment({ ...at, key: null });
      send(ws, { op: "reset" });
    }
  }

  tell(ws, me, now) {
    if (!me?.active || !isLive(me, now)) return;
    send(ws, {
      op: "room",
      ...snapshot(this.state.peers, me, now, (p) => canHear(this.state, me, p)),
      slots: buttonsOf(this.state, me, now),
      near: this.near === true,
    });
  }

  broadcast() {
    const now = Date.now();
    review(this.state, now);
    const peers = new Map(this.state.peers.map((p) => [p.key, p]));
    for (const { ws, at } of this.sockets()) this.tell(ws, peers.get(at.key), now);
  }

  // Joining takes several steps per phone. When a whole club starts at once,
  // tell and connect everyone once per step instead of once per phone.
  gather() {
    if (this.gathering) return;
    this.gathering = true;
    this.ctx.waitUntil(
      new Promise((done) => setTimeout(done, 100)).then(() => {
        this.gathering = false;
        this.broadcast();
        return this.syncAll(syncsPerEvent);
      }),
    );
  }

  renew(p, now) {
    const { peers } = this.state;
    // A joining phone has no entry yet.
    const lease = budget(this.state, this.env, now, peers, p ? 0 : 1);
    this.near = lease.near;
    if (p) p.until = lease.until;
    return lease.until;
  }

  // Bring one listener's subscriptions in line. Called after any change, and
  // again on each renewal, so a skipped or failed step heals by itself.
  lacks(me, now = Date.now()) {
    const none = { ended: [], add: [] };
    if (!me.active || !isLive(me, now) || me.pending || me.mutating) return none;
    if (!this.socketOf(me)) return none;
    return {
      ended: stale(this.state, me),
      add: [
        ...missing(this.state.peers, me, now).map((p) => ({ from: p.key })),
        ...wanted(this.state, me, now),
      ],
    };
  }

  async sync(me) {
    const { ended, add } = this.lacks(me);
    // One SFU request per event and phone. gather() continues with the rest.
    if (ended.length) await this.unsubscribe(me, ended.slice(0, tracksPerCall));
    else if (add.length) await this.subscribe(me, add.slice(0, tracksPerCall));
  }

  async unsubscribe(me, ended) {
    try {
      await this.mutate(me, async () => {
        check(await this.closeTracks(me, ended.map((d) => d.mid)), 502);
      });
      me.direct = me.direct.filter((d) => !ended.includes(d));
      this.gather();
    } catch {
      // mutate already replaced the session and told the phone to rejoin.
    } finally {
      await this.save();
    }
  }

  async subscribe(me, add) {
    try {
      if (me.mids.length + add.length > maxMids) {
        this.retire(me);
        return;
      }
      // Count them as reaching this phone before the SFU even hears of them.
      me.adding = add.filter((d) => d.id);
      const speaker = new Map(this.state.peers.map((p) => [p.key, p]));
      let tracks = [];
      const sdp = await this.mutate(me, async () => {
        const result = await this.api(me.sessionId + "/tracks/new", {
          tracks: add.map((d) => ({
            location: "remote",
            sessionId: speaker.get(d.from).sessionId,
            trackName: trackNames[d.id ? d.slot + 1 : 0],
          })),
        });
        check(result.tracks?.length === add.length, 502);
        const got = add
          .map((d, i) => ({ ...d, mid: String(result.tracks[i].mid) }))
          .filter((_, i) => trackOk(result.tracks[i]));
        me.adding = got.filter((d) => d.id);
        if (!got.length) return null;
        check(result.sessionDescription?.type === "offer", 502);
        me.mids.push(...got.map((d) => d.mid));
        // Lets the phone file what it hears under the right person.
        tracks = got.map((d) => ({ mid: d.mid, from: d.from, direct: Boolean(d.id) }));
        me.pending = got.filter((d) => !d.id).map((d) => d.from);
        me.pendingAt = Date.now();
        return result.sessionDescription.sdp;
      });
      const ws = this.socketOf(me);
      if (sdp && ws) send(ws, { op: "offer", sdp, tracks });
    } catch {
      // mutate already replaced the session and told the phone to rejoin.
    } finally {
      await this.save();
    }
  }

  async syncAll(most) {
    const todo = this.state.peers.filter((p) => {
      const { ended, add } = this.lacks(p);
      return ended.length || add.length;
    });
    this.unsynced = todo.length > most;
    await Promise.all(todo.slice(0, most).map((p) => this.sync(p)));
    if (this.unsynced) await this.save();
  }

  // --- connection --------------------------------------------------------

  async fetch(request) {
    const h = request.headers;
    const uid = h.get("X-Voice-Uid");
    const key = h.get("X-Voice-Key");
    try {
      const { APP_ID, APP_SECRET, TEAM } = this.env;
      check(APP_ID && APP_SECRET, 503);
      const name = await this.member({
        uid,
        team: h.get("X-Voice-Team"),
        auth: h.get("Authorization"),
        proof: h.get("X-Firebase-AppCheck"),
      });
      const now = Date.now();
      check(!this.state.team || this.state.team === TEAM, 503);
      let me;
      if (key) {
        me = this.state.peers.find((p) => p.key === key && p.uid === uid);
        check(me && isLive(me, now), 409);
        // The SDP exchange was cut off halfway. Only a new session is safe.
        if (me.pending || me.mutating || !me.active) {
          this.retire(me);
          await this.save();
          throw new Failure(409);
        }
        this.renew(me, now);
        for (const { ws, at } of this.sockets()) {
          if (at.key !== key) continue;
          ws.serializeAttachment({ ...at, key: null });
          hangUp(ws, 4000);
        }
      } else {
        // Check the window before the phone opens its microphone. This must use
        // the real state, or a cutoff found here would be forgotten.
        budget(this.state, this.env, now, this.state.peers);
      }
      const [client, server] = Object.values(new WebSocketPair());
      this.ctx.acceptWebSocket(server);
      server.serializeAttachment({
        uid,
        name,
        key: me?.key ?? null,
        checked: now,
      });
      if (me) {
        await this.save();
        this.broadcast();
        this.ctx.waitUntil(this.sync(me));
      }
      return new Response(null, { status: 101, webSocket: client });
    } catch (e) {
      const status = e instanceof Failure ? e.status : 502;
      if (status === 429 || status === 503) await this.shutDown(status);
      return refuse(status);
    }
  }

  // The budget is used up, or an administrator closed the service. Close every session, not just the caller's.
  async shutDown(status) {
    settle(this.state, this.state.peers, Date.now());
    for (const p of this.state.peers) {
      p.closing = true;
      p.talk = null;
    }
    await this.save();
    for (const { ws, at } of this.sockets()) {
      ws.serializeAttachment({ ...at, key: null });
      hangUp(ws, 4000 + status);
    }
  }

  async webSocketMessage(ws, raw) {
    let data;
    try {
      check(typeof raw === "string" && raw.length <= maxMessage);
      data = JSON.parse(raw);
      check(data && typeof data === "object");
    } catch {
      return hangUp(ws, 1008);
    }
    let status = 200;
    let body;
    try {
      body = await this.handle(ws, data);
    } catch (e) {
      status = e instanceof Failure ? e.status : 502;
    }
    await this.save(data.op === "beat");
    send(ws, { id: data.id, status, ...body });
    if (status === 429 || status === 503) await this.shutDown(status);
  }

  webSocketClose(ws) {
    // Not a leave. The phone may resume within its lease.
    hangUp(ws, 1000);
  }

  async handle(ws, data) {
    const at = ws.deserializeAttachment();
    const now = Date.now();
    const { peers } = this.state;
    if (data.op === "join") return this.join(ws, at, data, now);

    const me = peers.find((p) => p.key === at.key);
    check(me && isLive(me, now), 409);
    switch (data.op) {
      case "beat":
        return this.beat(ws, at, me, data);
      case "ready":
        me.active = true;
        this.gather();
        return {};
      case "answer": {
        const { pending } = me;
        check(
          pending && typeof data.sdp === "string" && data.sdp.startsWith("v=0"),
        );
        await this.mutate(me, () =>
          this.api(
            me.sessionId + "/renegotiate",
            { sessionDescription: { type: "answer", sdp: data.sdp } },
            "PUT",
          ),
        );
        me.subs.push(...pending);
        (me.direct ??= []).push(...(me.adding ?? []));
        me.pending = null;
        me.adding = [];
        // Someone may have joined during this exchange.
        this.gather();
        return {};
      }
      case "boat":
        me.boat = boatLabel(data.boat);
        break;
      case "press":
        check(me.active, 409);
        settle(this.state, peers, now);
        press(me, data, now);
        if (me.talk === data.seq) {
          address(this.state, me, data, now);
          this.gather();
        }
        break;
      case "group":
        select(this.state, me, data.to, now);
        break;
      case "arm":
        arm(me, data);
        this.gather();
        return {};
      case "stop":
        check(
          peers.every((p) => p.key !== data.target || canHear(this.state, me, p)),
          403,
        );
        stop(peers, me, data, now);
        break;
      case "leave":
        ws.serializeAttachment({ ...at, key: null });
        this.retire(me);
        depart(this.state, me.uid);
        this.gather();
        break;
      default:
        check(false);
    }
    this.broadcast();
    return {};
  }

  async join(ws, at, data, now) {
    const { peers } = this.state;
    check(!at.key, 409);
    const lines = checkOffer(data.sdp);
    const mids = trackNames.slice(0, lines).map((_, i) => String(i));
    const old = peers.find((p) => p.uid === at.uid && isLive(p, now));
    if (old) {
      // Replace the caller's own lost session, or one with no phone attached
      // such as after a force quit. Never steal a working second device.
      check(old.key === data.replaces || !this.socketOf(old), 409);
      this.retire(old);
    }
    check(peers.filter((p) => isLive(p, now)).length < maxPeers, 409);
    check(peers.length < maxSessions, 409);
    const p = {
      uid: at.uid,
      name: at.name,
      boat: boatLabel(data.boat),
      key: crypto.randomUUID(),
      sessionId: null,
      until: this.renew(null, now),
      seq: 0,
      subs: [],
      mids,
      direct: [],
      slots: lines > 1 ? inherit(this.state, at.uid) : null,
      active: false,
    };
    this.state.team = this.env.TEAM;
    peers.push(p);
    // Attach before awaiting, so a failure or a restart can find this socket.
    ws.serializeAttachment({ ...at, key: p.key });
    try {
      const sdp = await this.mutate(p, async () => {
        const { sessionId } = await this.api("new");
        check(typeof sessionId === "string" && /^[\w-]+$/.test(sessionId), 502);
        p.sessionId = sessionId;
        const result = await this.api(sessionId + "/tracks/new", {
          sessionDescription: { type: "offer", sdp: data.sdp },
          tracks: mids.map((mid, i) => ({
            location: "local",
            mid,
            trackName: trackNames[i],
          })),
        });
        check(
          result.tracks?.length === lines && result.tracks.every(trackOk),
          502,
        );
        check(result.sessionDescription?.type === "answer", 502);
        return result.sessionDescription.sdp;
      });
      return { key: p.key, sdp, lease: p.until - Date.now() };
    } finally {
      this.gather();
    }
  }

  async beat(ws, at, me, data) {
    if (at.checked + memberMs <= Date.now()) {
      try {
        check(await attest(data.proof, this.env), 403);
        await this.member({ ...data, uid: at.uid, team: this.env.TEAM });
      } catch (e) {
        if (e instanceof Failure && e.status === 403) this.retire(me);
        throw e;
      }
      // The key may have changed while waiting. Do not write it back.
      ws.serializeAttachment({
        ...ws.deserializeAttachment(),
        checked: Date.now(),
      });
    }
    const now = Date.now();
    check(isLive(me, now), 409);
    if (me.pending && me.pendingAt + answerMs <= now) {
      this.retire(me);
      check(false, 409);
    }
    const lease = this.renew(me, now) - now;
    let expired = false;
    for (const p of this.state.peers) {
      if (!p.talk || p.stoppedBy || now < p.deadline) continue;
      p.stoppedBy = "時間制限";
      expired = true;
    }
    // Repeating the room to the caller heals a lost message.
    if (expired) this.broadcast();
    else this.tell(ws, me, now);
    this.ctx.waitUntil(this.sync(me));
    return { lease };
  }

  // --- closing -----------------------------------------------------------

  async closePeer(p) {
    // No session ID was ever received, so no media could be negotiated.
    if (!p.sessionId) return true;
    try {
      if (p.failures || p.until < Date.now() - 30000) {
        const session = await this.api(p.sessionId, undefined, "GET");
        if (session.gone === true) return true;
      }
    } catch {
      // A failed inspection does not prove closure. Still try force-close.
    }
    try {
      return await this.closeTracks(p, p.mids);
    } catch {
      return false;
    }
  }

  // True only if the SFU confirms every single track.
  async closeTracks(p, all) {
    for (let i = 0; i < all.length; i += tracksPerCall) {
      const mids = all.slice(i, i + tracksPerCall);
      const { tracks } = await this.api(
        p.sessionId + "/tracks/close",
        { force: true, tracks: mids.map((mid) => ({ mid })) },
        "PUT",
      );
      const closed = (mid) =>
        tracks.some(
          (t) =>
            String(t.mid) === mid &&
            (!t.errorCode || t.errorCode === "close_track_error"),
        );
      if (tracks?.length !== mids.length || !mids.every(closed)) return false;
    }
    return true;
  }

  async alarm() {
    this.alarmAt = null;
    await this.save();
    const now = Date.now();
    if (this.unsynced) await this.syncAll(syncsPerAlarm);
    const due = this.state.peers
      .filter((p) => p.closing && (p.retryAt ?? 0) <= now)
      .slice(0, closesPerAlarm);
    const ready = due.filter((p) => !p.mutating);
    for (const p of due) p.retryAt = now + (p.mutating ? 1000 : 22000);
    await this.save();
    if (!ready.length) return;
    const closed = await Promise.all(ready.map((p) => this.closePeer(p)));
    ready.forEach((p, i) => {
      if (closed[i]) return;
      p.failures = Math.min((p.failures ?? 0) + 1, 6);
      p.retryAt = Date.now() + 5000 * 2 ** (p.failures - 1);
      console.warn("Voice track closure deferred");
    });
    this.state.peers = this.state.peers.filter(
      (p) => !closed[ready.indexOf(p)],
    );
    await this.save();
  }
}
