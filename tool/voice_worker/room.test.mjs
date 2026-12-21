import test from "node:test";
import assert from "node:assert/strict";
import { budget, step } from "./room.mjs";
import { Room } from "./worker.mjs";

const now = 1000000;
const env = {
  PERIOD_START: "100",
  PERIOD_END: "5000000",
  OTHER_BYTES: "0",
  UNTIL: "2000000",
};

test("reserve once per minute, persist cutoff, require verified rollover", () => {
  const state = {};
  budget(state, env, now);
  const first = state.reserved;
  budget(state, env, now);
  assert.equal(state.reserved, first);
  assert.throws(
    () => budget(state, { ...env, OTHER_BYTES: "949000000000" }, now),
    { status: 429 },
  );
  assert.throws(() => budget(structuredClone(state), env, now), {
    status: 429,
  });
  assert.throws(() => budget(state, { ...env, OTHER_BYTES: "" }, now), {
    status: 503,
  });
  budget(
    state,
    {
      ...env,
      PERIOD_START: "5000000",
      PERIOD_END: "9000000",
      UNTIL: "7000000",
    },
    6000000,
  );
  assert.equal(state.stopped, false);
});

async function setup() {
  const peers = [];
  let sid = 0;
  async function api(path, body) {
    if (path === "new") return { sessionId: "s" + ++sid };
    if (path.endsWith("renegotiate")) return {};
    const local = body.tracks[0].location === "local";
    return {
      tracks: body.tracks.map((t, i) => ({ mid: local ? "0" : String(i + 1) })),
      sessionDescription: { type: local ? "answer" : "offer", sdp: "v=0" },
    };
  }
  const call = (uid, op, extra = {}) =>
    step(
      peers,
      { uid, name: uid },
      { op, key: peers.find((p) => p.uid === uid)?.key, ...extra },
      api,
      now,
      now + 15000,
    );
  for (const uid of ["A", "B", "C"]) {
    await call(uid, "join", {
      sdp: "v=0\r\nm=audio 9\r\na=mid:0\r\na=sendonly\r\n",
    });
    if ((await call(uid, "poll")).sdp)
      await call(uid, "answer", { sdp: "v=0" });
  }
  return { peers, call };
}

test("three simultaneous senders, stale stop and reordered release", async () => {
  const { peers, call } = await setup();
  assert.equal((await call("C", "poll")).people.length, 0);
  for (const uid of ["A", "B"]) {
    await call(uid, "poll");
    await call(uid, "answer", { sdp: "v=0" });
  }
  for (const uid of ["A", "B", "C"])
    await call(uid, "press", { seq: 1, down: true });
  const snapshot = await call("C", "poll");
  assert.deepEqual(
    snapshot.people.map((p) => p.talk),
    [1, 1],
  );
  const stop = { target: peers[0].key, talk: 1 };
  await call("C", "stop", stop);
  assert.equal(peers[0].stoppedBy, "C");
  assert.equal(peers[1].talk, 1);
  await call("A", "press", { seq: 3, down: true });
  await call("C", "stop", stop);
  await call("A", "press", { seq: 2, down: false });
  assert.equal(peers[0].talk, 3);
  assert.equal(peers[0].stoppedBy, null);
});

test("no session substitution, unauthorized stop or duplicate join", async () => {
  const { peers, call } = await setup();
  await assert.rejects(call("A", "poll", { key: peers[1].key }), {
    status: 409,
  });
  await assert.rejects(call("A", "stop", { target: peers[2].key, talk: 1 }), {
    status: 403,
  });
  await assert.rejects(call("C", "join"), { status: 409 });
  await assert.rejects(call("D", "join", { sdp: "m=video 0" }), {
    status: 400,
  });
});

test("failed closure remains queued until confirmed", async () => {
  const room = new Room({}, env);
  const state = { peers: [{ sessionId: "x", mids: ["0"], until: 0 }] };
  room.api = async () => ({ tracks: [{ errorCode: "failed" }] });
  await room.cleanup(state);
  assert.equal(state.peers[0].closing, true);
  room.api = async () => ({ tracks: [{ mid: "0" }] });
  await room.cleanup(state);
  assert.equal(state.peers.length, 0);
});

test("preflight checks membership and window without SFU or reservation", async () => {
  const state = { peers: [] };
  const storage = { get: async () => state, put: async () => {} };
  const time = Date.now();
  const room = new Room({ storage }, {
    TEAM: "test", APP_SECRET: "stub", APP_ID: "stub", OTHER_BYTES: "0",
    PERIOD_START: time - 1000, PERIOD_END: time + 120000, UNTIL: time + 60000,
  });
  const probe = () => room.run({ headers: new Headers(), json: async () => ({ team: "test", op: "preflight" }) });
  assert.equal((await probe()).status, 403);
  room.member = async () => ({ uid: "test" });
  assert.deepEqual(await (await probe()).json(), { ready: true });
  assert.deepEqual(state, { peers: [] });
  room.env.UNTIL = time - 1;
  assert.equal((await probe()).status, 503);
});
