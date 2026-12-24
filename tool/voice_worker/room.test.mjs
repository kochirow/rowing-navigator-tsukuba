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
