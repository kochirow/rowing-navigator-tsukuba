import test from "node:test";
import assert from "node:assert/strict";
import { budget, checkOffer } from "./room.mjs";

const now = 1000000;
const env = {
  PERIOD_START: "100",
  PERIOD_END: "5000000",
  OTHER_BYTES: "0",
  UNTIL: "2000000",
};

const stream = 960000; // bytes per listener, speaker and minute

test("reserve the largest room of each minute once", () => {
  const state = {};
  const at = (time, peers) => budget(state, env, time, peers);
  at(now, 2);
  assert.equal(state.reserved, 2 * stream);
  at(now, 2);
  at(now, 14);
  at(now, 3);
  assert.equal(state.reserved, 14 * 13 * stream);
  at(now + 60000, 3);
  assert.equal(state.reserved, (14 * 13 + 6) * stream);
});

test("a month of full practices fits, the cutoff persists until rollover", () => {
  assert.ok(60 * 60 * 14 * 13 * stream < 950e9);
  const state = {};
  // One minute of a full room must still fit below 950 GB.
  const room = 14 * 13 * stream;
  const edge = { ...env, OTHER_BYTES: String(950e9 - room - 1) };
  budget(state, edge, now, 0);
  assert.equal(state.stopped, false);
  assert.throws(() => budget(state, edge, now, 2), { status: 429 });
  assert.throws(() => budget(structuredClone(state), env, now, 2), {
    status: 429,
  });
  assert.throws(() => budget(state, { ...env, OTHER_BYTES: "" }, now, 2), {
    status: 503,
  });
  const next = {
    ...env,
    PERIOD_START: "5000000",
    PERIOD_END: "9000000",
    UNTIL: "7000000",
  };
  budget(state, next, 6000000, 2);
  assert.equal(state.stopped, false);
  assert.equal(state.reserved, 2 * stream);
});

test("only one send-only audio track can be published", () => {
  const sdp = "v=0\r\nm=audio 9\r\na=mid:0\r\na=sendonly\r\n";
  checkOffer(sdp);
  for (const bad of [
    undefined,
    sdp + "m=video 9\r\n",
    sdp.replace("sendonly", "sendrecv"),
    sdp.replace("mid:0", "mid:1"),
  ])
    assert.throws(() => checkOffer(bad), { status: 400 });
});
