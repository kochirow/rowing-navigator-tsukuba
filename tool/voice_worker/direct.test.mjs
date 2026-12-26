import test from "node:test";
import assert from "node:assert/strict";
import { offer, simulate, tick, until } from "./sim.mjs";

async function room(t, ...uids) {
  const s = await simulate(t);
  const phones = uids.map(s.phone);
  for (const p of phones) assert.equal(await p.enter(), 200);
  await until(
    () => phones.every((p) => p.names().length === uids.length - 1),
    "full room",
  );
  return { ...s, phones };
}

test("only the chosen person receives, sees and can answer", async (t) => {
  const { phones, sfu } = await room(t, "A", "B", "C");
  const [a, b, c] = phones;
  const button = await a.ring("B");
  assert.deepEqual(sfu.hears("A", "direct1"), ["B"]);
  assert.deepEqual(b.room.slots, []);
  await a.talk(button);
  await until(() => b.room.people.find((p) => p.name === "A").direct, "call");
  const seen = c.room.people.find((p) => p.name === "A");
  assert.deepEqual([seen.talk, seen.direct], [null, false]);
  assert.equal((await c.call("stop", { target: a.key, talk: 1 })).status, 403);
  // The answer is prepared while B is still listening.
  const answer = await until(() => b.button("A")?.ready && b.button("A"), "answer");
  await a.release();
  await b.talk(answer);
  await until(() => a.room.people.find((p) => p.name === "B").direct, "reply");
  await b.release();
  assert.deepEqual(sfu.hears("B", "direct1"), ["A"]);
  // Everyone still hears the common track.
  assert.deepEqual(sfu.hears("A", "voice"), ["B", "C"]);
  assert.deepEqual(sfu.leaks, []);
});

test("a group call is answered to the whole group", async (t) => {
  const { phones, sfu } = await room(t, "A", "B", "C", "D");
  const [a, b, , d] = phones;
  await a.talk(await a.ring("B", "C"));
  await until(() => b.button("A", "C")?.ready, "answer");
  assert.deepEqual(sfu.hears("B", "direct1"), ["A", "C"]);
  assert.deepEqual(d.room.slots, []);
  assert.deepEqual(sfu.leaks, []);
});

test("each phone is told whose voice every track carries", async (t) => {
  const { phones } = await room(t, "A", "B", "C");
  const [a, b, c] = phones;
  await a.ring("B");
  const from = (p) =>
    p.tracks.map((x) => [x.from, x.direct]).sort((x, y) => (x + "" < y + "" ? -1 : 1));
  const own = (...list) => list.sort((x, y) => (x + "" < y + "" ? -1 : 1));
  assert.deepEqual(from(b), own([a.key, false], [a.key, true], [c.key, false]));
  // Not even the existence of the individual track reaches the others.
  assert.deepEqual(from(c), own([a.key, false], [b.key, false]));
  assert.equal(new Set(b.tracks.map((x) => x.mid)).size, b.tracks.length);
});

test("a fourth group waits for the phone and for the old listener", async (t) => {
  const { phones, sfu, sim } = await room(t, "A", "B", "C", "D", "E");
  const [a] = phones;
  const first = await a.ring("B");
  await a.ring("C");
  await a.ring("D");
  // The phone has not confirmed yet: it may still talk to B on this button.
  const arm = a.arm;
  a.arm = () => {};
  await a.call("group", { to: a.keys("E") });
  await until(() => a.button("E"), "button");
  await tick(200);
  assert.equal(a.button("E").slot, first.slot);
  assert.deepEqual(sfu.hears("A", "direct1"), ["B"]);
  await a.talk(first);
  await until(() => a.room.stoppedBy, "refusal");
  assert.deepEqual(sfu.leaks, []);
  a.arm = arm;
  a.release();
  // B's old path cannot be closed: E must not become ready.
  sfu.fail = (op) => op === "close";
  a.arm();
  await tick(300);
  assert.equal(a.button("E").ready, false);
  sfu.fail = () => false;
  await until(async () => {
    await sim(2000);
    await Promise.all(phones.map((p) => p.reset || p.call("beat")));
    return a.button("E")?.ready;
  }, "E");
  assert.deepEqual(sfu.hears("A", "direct1"), ["E"]);
  assert.deepEqual(sfu.leaks, []);
});

test("a slow subscription for the old group blocks the new one", async (t) => {
  const { phones, sfu } = await room(t, "A", "B", "C", "D", "E");
  const [a] = phones;
  let free;
  const slow = new Promise((r) => (free = r));
  sfu.delay = (op, id) =>
    op === "tracks/new" && sfu.sessions.get(id).uid === "B" ? slow : null;
  await a.call("group", { to: a.keys("B") });
  await until(() => a.button("B")?.armed, "armed");
  await tick(150);
  for (const who of ["C", "D"]) await a.ring(who);
  await a.call("group", { to: a.keys("E") });
  await until(() => sfu.hears("A", "direct1").includes("E"), "E");
  await tick(150);
  assert.equal(a.button("E").ready, false);
  free();
  await until(() => a.button("E").ready, "E ready");
  assert.deepEqual(sfu.hears("A", "direct1"), ["E"]);
});

test("leaving ends the call, a lost connection keeps the button", async (t) => {
  const { phones, sfu, phone, sim } = await room(t, "A", "B", "C");
  const [a, b, c] = phones;
  const pair = await a.ring("B");
  const both = await a.ring("B", "C");
  assert.notEqual(pair.slot, both.slot);
  await a.talk(pair);
  // B rebuilds its session.
  b.ws.close(1000);
  const again = phone("B");
  await again.connect();
  assert.equal(await again.join({ replaces: b.key }), 200);
  await until(() => a.room.stoppedBy, "stop");
  await until(() => a.button("B")?.ready, "same button");
  assert.equal(a.button("B").id, pair.id);
  await until(() => a.button("B", "C")?.ready, "group");
  await a.talk(a.button("B", "C"));
  await again.call("leave");
  await until(() => !a.button("B") && a.button("C"), "B gone");
  a.release();
  await c.call("leave");
  await until(() => a.room.slots.length === 0, "no buttons");
  await sim(1000);
  assert.deepEqual(sfu.leaks, []);
});

test("a phone without buttons still takes part and hears calls", async (t) => {
  const { phones, phone, sfu } = await room(t, "A", "B");
  const old = phone("O");
  await old.connect();
  assert.equal(await old.join({ sdp: offer }), 200);
  const [a] = phones;
  await until(() => a.names().includes("O"), "old phone");
  assert.equal((await old.call("group", { to: old.keys("A") })).status, 409);
  assert.equal((await a.call("group", { to: [a.key] })).status, 409);
  assert.equal((await a.call("group", { to: [] })).status, 400);
  const button = await a.ring("O");
  assert.equal(sfu.hears("A", "direct" + (button.slot + 1)).length, 1);
});

test("random calls, group changes and rejoins never reach anyone else", async (t) => {
  // Timing varies as well, so a failure prints the seed but may need repeats.
  let seed = 1 + Math.floor(Math.random() * 1e6);
  t.diagnostic("seed " + seed);
  const rnd = (n) => (seed = (seed * 48271) % 2147483647) % n;
  const { phones, phone, sfu, sim } = await room(
    t, "A", "B", "C", "D", "E", "F", "G", "H",
  );
  sfu.delay = () => tick(rnd(30));
  const late = (p) => ((p.lag = () => 1 + rnd(120)), p);
  phones.forEach(late);
  let talks = 0;
  for (let round = 0; round < 700; round++) {
    const i = rnd(phones.length);
    const p = phones[i];
    if (p.reset || p.ws.readyState !== 1) {
      // The app closes the microphone when its connection is lost.
      p.gate = null;
      sfu.gates.delete(p.uid);
      phones[i] = late(phone(p.uid));
      await phones[i].enter();
      continue;
    }
    const open = p.room.slots.filter((s) => s.ready);
    const dice = rnd(100);
    if (p.gate) p.release();
    else if (dice < 45 && open.length) {
      talks++;
      p.talk(open[rnd(open.length)]);
    } else if (dice < 80 && p.room.people.length) {
      const to = p.room.people.filter(() => rnd(4) === 0).map((q) => q.key);
      if (to.length) p.call("group", { to });
    } else if (dice < 83) {
      p.call("leave").then(() => (p.reset = true));
      p.release();
    } else if (dice < 86) {
      sfu.gates.delete(p.uid);
      p.ws.close(1000);
    }
    else if (dice < 90) await sim(500);
    if (rnd(3) === 0) await tick(rnd(25));
  }
  t.diagnostic(`${talks} individual talks`);
  assert.ok(talks > 30);
  assert.deepEqual(sfu.leaks, []);
  assert.deepEqual(sfu.violations, []);
});
