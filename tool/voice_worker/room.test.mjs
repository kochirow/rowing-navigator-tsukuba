import test from "node:test";
import assert from "node:assert/strict";
import { boatLabel, budget, checkOffer, press, settle } from "./room.mjs";

const day = 86400000;
const now = 100 * day;
const room = (n) => Array.from({ length: n }, () => ({}));
const used = (state) => Object.values(state.days).reduce((a, b) => a + b, 0);
const idle = 60000; // bytes per listener, speaker and minute
const headroom = 50 * 49 * 960000;

test("a silent minute is charged once, for its largest room", () => {
  const state = {};
  budget(state, {}, now, room(2));
  assert.equal(used(state), 2 * idle);
  budget(state, {}, now, room(20));
  budget(state, {}, now, room(3));
  assert.equal(used(state), 20 * 19 * idle);
  budget(state, {}, now + 60000, room(2), 1);
  assert.equal(used(state), (20 * 19 + 6) * idle);
});

test("talk is charged for its time and every listener", () => {
  const state = {};
  const peers = [{ seq: 0 }, {}, {}];
  settle(state, peers, now);
  press(peers[0], { seq: 1, down: true }, now);
  settle(state, peers, now + 1000);
  settle(state, peers, now + 3000);
  assert.equal(used(state), 3000 * 16 * 2);
  press(peers[0], { seq: 2, down: false }, now + 3000);
  settle(state, peers, now + 9000);
  assert.equal(used(state), 3000 * 16 * 2);
});

test("a month of practice fits below the cutoff", () => {
  // 60 hours with someone always talking and a second one half of the time.
  const month = (n) => 60 * 60 * (n * (n - 1) * idle + 1.5 * (n - 1) * 960000);
  assert.ok(month(20) < 300e9);
  assert.ok(month(50) < 900e9);
});

test("the cutoff persists until enough of the last 31 days has passed", () => {
  const state = { days: { 99: 970e9 - headroom - 1 } };
  assert.throws(() => budget(state, {}, now, room(2)), { status: 429 });
  assert.equal(state.stopped, true);
  state.days[99] -= 1e9;
  assert.throws(() => budget(structuredClone(state), {}, now, []), {
    status: 429,
  });
  assert.throws(() => budget(state, {}, now + 29 * day, []), { status: 429 });
  budget(state, {}, now + 30 * day, room(2));
  assert.equal(state.stopped, false);
  // The refused minute on day 100 is still in the window.
  assert.equal(used(state), 4 * idle);
});

test("usage counted by the previous version is kept", () => {
  const state = { reserved: 5e9, minute: 1, charged: 0 };
  budget(state, {}, now, []);
  assert.equal(used(state), 5e9);
  assert.throws(() => budget(state, { CLOSED: "1" }, now, []), { status: 503 });
});

test("a boat label cannot carry markup or long text", () => {
  assert.equal(boatLabel("4+"), "4+");
  assert.equal(boatLabel("監視"), "監視");
  assert.equal(boatLabel("<b>\n12345678"), "b12345");
  assert.equal(boatLabel(undefined), "");
});

test("a phone publishes one track, or one more per button", () => {
  const line = (i) => `m=audio 9\r\na=mid:${i}\r\na=sendonly\r\n`;
  const sdp = (...lines) => "v=0\r\n" + lines.join("");
  assert.equal(checkOffer(sdp(line(0))), 1);
  assert.equal(checkOffer(sdp(line(0), line(1), line(2), line(3))), 4);
  for (const bad of [
    sdp(),
    sdp(line(1)),
    sdp(line(0), line(1)),
    sdp(line(0), line(2), line(1), line(3)),
    sdp(line(0).replace("sendonly", "sendrecv")),
    sdp(line(0), line(1), line(2), line(3).replace("audio", "video")),
    null,
  ])
    assert.throws(() => checkOffer(bad), { status: 400 });
});
