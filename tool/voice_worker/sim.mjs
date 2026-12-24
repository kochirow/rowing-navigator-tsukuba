// Fake SFU, Firestore and phones around the real Worker. No real audio.
import { build } from "esbuild";
import { exportJWK, generateKeyPair, SignJWT } from "jose";
import { Miniflare, Response } from "miniflare";
import { fileURLToPath } from "node:url";

const entry = fileURLToPath(new URL("./sim_entry.mjs", import.meta.url));
export const offer = "v=0\r\nm=audio 9\r\na=mid:0\r\na=sendonly\r\n";
export const tick = (ms = 20) => new Promise((r) => setTimeout(r, ms));
export async function until(probe, what = "condition") {
  for (let i = 0; i < 250; i++) {
    const value = await probe();
    if (value) return value;
    await tick();
  }
  throw new Error("Timed out waiting for " + what);
}

export async function simulate(t, env = {}) {
  const { publicKey, privateKey } = await generateKeyPair("RS256");
  const jwk = { ...(await exportJWK(publicKey)), kid: "k", alg: "RS256" };
  const proof = await new SignJWT({})
    .setProtectedHeader({ alg: "RS256", kid: "k" })
    .setIssuer("https://firebaseappcheck.googleapis.com/1")
    .setAudience("projects/1")
    .setSubject("ios")
    .setExpirationTime("24h")
    .sign(privateKey);

  const sfu = {
    sessions: new Map(),
    violations: [],
    closed: new Set(),
    delay: async () => {},
    fail: () => false,
    closing: (tracks) => tracks,
    calls: 0,
  };
  const db = { status: 200, outsiders: new Set(), reads: 0 };

  async function rtc(request, path) {
    sfu.calls++;
    const [id, ...rest] = path.split("/");
    const op = rest.join("/");
    if (id === "new") {
      await sfu.delay("new");
      if (sfu.fail("new")) return new Response("", { status: 500 });
      const sessionId = "s" + (sfu.sessions.size + 1);
      sfu.sessions.set(sessionId, { mid: 1, busy: false, offered: false });
      return Response.json({ sessionId });
    }
    const s = sfu.sessions.get(id);
    if (request.method === "GET")
      return sfu.closed.has(id)
        ? new Response("", { status: 410 })
        : Response.json({ tracks: [] });
    const body = await request.json();
    if (op === "tracks/close") {
      if (sfu.fail("close", id)) return new Response("", { status: 500 });
      const tracks = sfu.closing(body.tracks);
      if (tracks.length === body.tracks.length) sfu.closed.add(id);
      return Response.json({ tracks });
    }
    // The real SFU rejects overlapping negotiation on one session with 406.
    if (s.busy || (op === "tracks/new" && s.offered)) {
      sfu.violations.push(id + " " + op);
      return new Response("", { status: 406 });
    }
    s.busy = true;
    try {
      await sfu.delay(op, id);
      if (sfu.fail(op, id)) return new Response("", { status: 500 });
      if (op === "renegotiate") {
        s.offered = false;
        return Response.json({});
      }
      const local = body.tracks[0].location === "local";
      s.offered = !local;
      return Response.json({
        tracks: body.tracks.map(() => ({ mid: local ? "0" : String(s.mid++) })),
        sessionDescription: { type: local ? "answer" : "offer", sdp: "v=0" },
      });
    } finally {
      s.busy = false;
    }
  }

  const bundle = await build({
    entryPoints: [entry],
    bundle: true,
    format: "esm",
    write: false,
    target: "es2022",
    conditions: ["workerd", "worker"],
  });
  const now = Date.now();
  const mf = new Miniflare({
    modules: true,
    script: bundle.outputFiles[0].text,
    compatibilityDate: "2026-06-01",
    durableObjects: { ROOM: { className: "SimRoom", useSQLite: true } },
    bindings: {
      PROJECT: "p",
      NUMBER: "1",
      IOS_APP: "ios",
      TEAM: "team",
      APP_ID: "app",
      APP_SECRET: "stub",
      OTHER_BYTES: "0",
      PERIOD_START: String(now - 1000),
      PERIOD_END: String(now + 86400000),
      UNTIL: String(now + 3000000),
      ...env,
    },
    async outboundService(request) {
      const url = new URL(request.url);
      if (url.pathname.endsWith("/jwks")) return Response.json({ keys: [jwk] });
      if (url.hostname === "rtc.live.cloudflare.com")
        return rtc(request, url.pathname.split("/sessions/")[1]);
      db.reads++;
      const uid = url.pathname.split("/").pop();
      if (db.status !== 200) return new Response("", { status: db.status });
      return Response.json({
        fields: {
          teamId: { stringValue: db.outsiders.has(uid) ? "other" : "team" },
          displayName: { stringValue: uid },
        },
      });
    },
  });
  t.after(() => mf.dispose());
  const url = await mf.ready;

  const sim = async (shift = 0) =>
    (await mf.dispatchFetch("https://x/sim?shift=" + shift)).json();

  const restart = () =>
    mf.dispatchFetch("https://x/sim?restart").then(
      (r) => r.text(),
      () => {},
    );

  class Phone {
    constructor(uid) {
      this.uid = uid;
      this.reset = false;
      this.offers = 0;
      this.answering = true;
      this.room = { people: [] };
    }
    async connect({ key, token = proof, team = "team" } = {}) {
      const r = await mf.dispatchFetch("https://x/call", {
        headers: {
          Upgrade: "websocket",
          Authorization: "Bearer t",
          "X-Firebase-AppCheck": token,
          "X-Voice-Uid": this.uid,
          "X-Voice-Team": team,
          ...(key && { "X-Voice-Key": key }),
        },
      });
      if (r.status !== 101) return r.status;
      const ws = r.webSocket;
      this.ws = ws;
      this.closeCode = null;
      const waiting = new Map();
      let id = 0;
      ws.accept();
      ws.addEventListener("close", (e) => {
        if (this.ws === ws) this.closeCode = e.code;
      });
      ws.addEventListener("message", ({ data }) => {
        const m = JSON.parse(data);
        if (m.id) waiting.get(m.id)?.(m);
        else if (m.op === "reset") this.reset = true;
        else if (m.op === "room") this.room = m;
        else if (m.op === "offer") {
          this.offers++;
          // A closed app cannot answer an offer that was already on its way.
          if (this.answering && ws.readyState === 1)
            this.call("answer", { sdp: "v=0" });
        }
      });
      this.call = (op, extra = {}) =>
        new Promise((resolve) => {
          waiting.set(++id, resolve);
          ws.send(
            JSON.stringify({ id, op, auth: "Bearer t", proof, ...extra }),
          );
        });
      return 101;
    }
    async join(extra) {
      const r = await this.call("join", { sdp: offer, ...extra });
      if (r.status === 200) {
        this.key = r.key;
        this.reset = false;
        await this.call("ready");
      }
      return r.status;
    }
    async enter() {
      const status = await this.connect();
      return status === 101 ? this.join() : status;
    }
    names() {
      return this.room.people.map((p) => p.name).sort();
    }
  }
  return { url, proof, sfu, db, sim, restart, phone: (uid) => new Phone(uid) };
}
