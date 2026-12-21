import test from "node:test";
import assert from "node:assert/strict";
import { Room } from "./worker.mjs";

function setup() {
  const now = Date.now();
  let state = {
    peers: [
      {
        uid: "A",
        key: "old",
        sessionId: "expired",
        mids: ["0"],
        until: now - 60000,
        closing: true,
      },
    ],
  };
  const storage = {
    get: async () => structuredClone(state),
    put: async (_, value) => {
      state = structuredClone(value);
    },
    setAlarm: async () => {},
    deleteAlarm: async () => {},
  };
  const room = new Room(
    { storage, blockConcurrencyWhile: (fn) => fn() },
    {
      TEAM: "test",
      APP_ID: "test",
      APP_SECRET: "stub",
      OTHER_BYTES: "0",
      PERIOD_START: now - 1000,
      PERIOD_END: now + 120000,
      UNTIL: now + 60000,
    },
  );
  room.member = async () => ({ uid: "A", name: "A" });
  const call = (op, key) =>
    room.fetch({
      json: async () => ({
        team: "test",
        op,
        key,
        sdp: "v=0\r\nm=audio 9\r\na=mid:0\r\na=sendonly\r\n",
      }),
    });
  return { room, call, state: () => state };
}

test("slow closure cannot block rejoin, overwrite new state or revive old keys", async () => {
  const { room, call, state } = setup();
  const inspection = Promise.withResolvers();
  const started = Promise.withResolvers();
  room.api = async (path) => {
    if (path === "expired") {
      started.resolve();
      return inspection.promise;
    }
    if (path === "new") return { sessionId: "new" };
    assert.equal(path, "new/tracks/new");
    return {
      tracks: [{ mid: "0" }],
      sessionDescription: { type: "answer", sdp: "sdp" },
    };
  };
  const alarm = room.alarm();
  await started.promise;
  assert.equal((await call("preflight")).status, 200);
  const response = await call("join");
  assert.equal(response.status, 200);
  const { key } = await response.json();
  assert.equal((await call("poll", "old")).status, 409);
  assert.equal((await call("poll", key)).status, 200);
  assert.equal((await call("join")).status, 409);
  inspection.resolve({ gone: true });
  await alarm;
  assert.deepEqual(
    state().peers.map((p) => p.key),
    [key],
  );
  assert.equal(state().peers[0].active, true);
});

test("unconfirmed closure retries outside calls and keeps the 14 session cap", async () => {
  const { room, call, state } = setup();
  let attempts = 0;
  room.api = async () => {
    attempts++;
    throw new Error("timeout");
  };
  await room.alarm();
  assert.equal(state().peers[0].closing, true);
  assert.ok(state().peers[0].retryAt > Date.now());
  assert.equal(attempts, 2);
  for (let i = 1; i < 14; i++)
    state().peers.push({ ...state().peers[0], key: String(i) });
  assert.equal((await call("join")).status, 409);
  assert.equal(attempts, 2);
});

test("410 on session inspection retires a stale entry without a second close", async (t) => {
  const { room, state } = setup();
  const mock = t.mock.method(
    globalThis,
    "fetch",
    async () => new Response(null, { status: 410 }),
  );
  await room.alarm();
  assert.equal(mock.mock.callCount(), 1);
  assert.equal(mock.mock.calls[0].arguments[1].method, "GET");
  assert.deepEqual(state().peers, []);
});

test("close accepts already closed mids but never discards missing ones", async () => {
  const { room } = setup();
  const p = { sessionId: "s", mids: ["0", "1"], until: Date.now() };
  const tracks = [{ mid: "0" }, { mid: "1", errorCode: "close_track_error" }];
  room.api = async () => ({ tracks });
  assert.equal(await room.closePeer(p), true);
  tracks[1].mid = "0";
  assert.equal(await room.closePeer(p), false);
});
