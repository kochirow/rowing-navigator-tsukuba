import test from "node:test";
import assert from "node:assert/strict";
import { simulate, tick, until } from "./sim.mjs";

async function trio(t, env) {
  const s = await simulate(t, env);
  const phones = ["A", "B", "C"].map(s.phone);
  for (const p of phones) assert.equal(await p.enter(), 200);
  await until(() => phones.every((p) => p.names().length === 2), "full room");
  return { ...s, phones };
}

test("attestation, membership and team are checked before a socket opens", async (t) => {
  const { phone, db, sfu } = await simulate(t);
  assert.equal(await phone("A").connect({ token: "bad" }), 401);
  assert.equal(await phone("A").connect({ team: "other" }), 403);
  db.outsiders.add("X");
  assert.equal(await phone("X").connect(), 403);
  db.status = 500;
  assert.equal(await phone("A").connect(), 502);
  assert.equal(sfu.calls, 0);
});

test("talk, stop and release reach the others without polling", async (t) => {
  const { phones, sfu } = await trio(t);
  const [a, b, c] = phones;
  await a.call("press", { seq: 1, down: true });
  await b.call("press", { seq: 1, down: true });
  const talks = () => c.room.people.map((p) => p.talk);
  await until(() => talks().every((x) => x === 1), "both talks");
  await c.call("stop", { target: a.key, talk: 1 });
  await until(() => a.room.stoppedBy === "C", "stop order");
  assert.equal(a.room.seq, 1);
  assert.equal(b.room.stoppedBy, null);
  // A late stop for the old talk must not end the next one.
  await a.call("press", { seq: 3, down: true });
  await c.call("stop", { target: a.key, talk: 1 });
  await a.call("press", { seq: 2, down: false });
  await tick(50);
  assert.equal(a.room.stoppedBy, null);
  assert.equal(a.room.seq, 3);
  assert.deepEqual(sfu.violations, []);
});

test("a lost socket resumes the same session and audio path", async (t) => {
  const { phones, sfu, sim } = await trio(t);
  const [a, b] = phones;
  const sessions = sfu.sessions.size;
  a.ws.close(1000);
  await sim(20000);
  assert.deepEqual(b.names(), ["A", "C"]);
  assert.equal(await a.connect({ key: a.key }), 101);
  assert.equal((await a.call("beat")).status, 200);
  assert.equal(sfu.sessions.size, sessions);
  assert.equal(sfu.closed.size, 0);
  // Wrong owner or expired lease cannot resume.
  assert.equal(await b.connect({ key: a.key }), 409);
  a.ws.close(1000);
  await sim(31000);
  assert.equal(await a.connect({ key: a.key }), 409);
});

test("expiry removes a silent phone, closes its SFU session and tells others", async (t) => {
  const { phones, sfu, sim } = await trio(t);
  const [a, b, c] = phones;
  await sim(20000);
  await b.call("beat");
  await c.call("beat");
  await sim(11000);
  await until(() => sfu.closed.size === 1, "closure");
  await until(() => b.names().join() === "C", "roster");
  assert.equal(a.reset, true);
  assert.equal((await a.call("beat")).status, 409);
});

test("rejoin after force quit is immediate, a live second device is refused", async (t) => {
  const { phones, phone } = await trio(t);
  const [a, b] = phones;
  const twin = phone("A");
  assert.equal(await twin.enter(), 409);
  assert.equal(a.reset, false);
  a.ws.close(1000);
  await tick(50);
  assert.equal(await twin.join(), 200);
  // A phone that still looks attached may replace its own lost session.
  const again = phone("A");
  await again.connect();
  assert.equal(await again.join({ replaces: twin.key }), 200);
  await until(() => b.names().join() === "A,C", "no ghost");
});

test("one slow phone does not delay the others", async (t) => {
  const { phones, phone, sfu } = await trio(t);
  const gate = Promise.withResolvers();
  sfu.delay = (op) => (op === "new" ? gate.promise : null);
  const slow = phone("D");
  await slow.connect();
  const joining = slow.join();
  await tick(50);
  const start = performance.now();
  await phones[0].call("press", { seq: 1, down: true });
  await until(() => phones[1].room.people.some((p) => p.talk), "talk");
  assert.ok(performance.now() - start < 1000);
  gate.resolve();
  assert.equal(await joining, 200);
  await until(() => phones[0].names().length === 3, "late join");
});

test("an unanswered offer or failed SFU change replaces only that session", async (t) => {
  const { phones, phone, sfu, sim } = await trio(t);
  const [a, b, c] = phones;
  a.answering = false;
  const d = phone("D");
  await d.enter();
  await until(() => a.offers >= 2, "offer");
  await sim(16000);
  assert.equal((await a.call("beat")).status, 409);
  assert.equal(a.reset, true);
  await b.call("beat");
  await c.call("beat");
  assert.equal(b.reset || c.reset || d.reset, false);
  // Cutting the socket halfway through an exchange also forces a new session.
  b.answering = false;
  const e = phone("E");
  await e.enter();
  await until(() => sfu.sessions.get("s2").offered, "pending offer");
  b.ws.close(1000);
  assert.equal(await b.connect({ key: b.key }), 409);
  await b.connect();
  b.answering = true;
  assert.equal(await b.join({ replaces: b.key }), 200);
  sfu.fail = (op, id) => op === "tracks/new" && id === "s3";
  await phone("F").enter();
  await until(() => c.reset, "C replaced");
  assert.deepEqual(sfu.violations, []);
});

test("removed member loses the call, a Firestore outage alone does not", async (t) => {
  const { phones, db, sim } = await trio(t);
  const [a, b, c] = phones;
  const beats = () => Promise.all([a, b, c].map((p) => p.call("beat")));
  for (let i = 0; i < 2; i++) await sim(10000).then(beats);
  await sim(10000);
  db.status = 500;
  for (let i = 0; i < 2; i++) assert.equal((await a.call("beat")).status, 502);
  assert.equal(a.reset, false);
  db.status = 200;
  assert.equal((await b.call("beat")).status, 200);
  db.outsiders.add("A");
  assert.equal((await a.call("beat")).status, 403);
  await until(() => b.names().join() === "C", "removal");
  assert.equal(a.reset, true);
});

test("end of the trial window closes every session and refuses new ones", async (t) => {
  const { phones, phone, sfu, sim } = await trio(t, {
    UNTIL: String(Date.now() + 15000),
  });
  await sim(16000);
  assert.equal(await phone("D").connect(), 503);
  await sim();
  await until(() => sfu.closed.size === 3, "closure");
  await until(() => phones.every((p) => p.closeCode === 4503), "hang up");
});

test("budget cutoff closes every session and stays closed", async (t) => {
  const { phones, phone, sfu, sim } = await trio(t, {
    // Room for one full minute plus about two minutes of three phones.
    OTHER_BYTES: String(950e9 - 14 * 13 * 960000 - 2.5 * 6 * 960000),
  });
  for (let i = 0; i < 24 && phones[0].closeCode === null; i++) {
    await sim(10000);
    await Promise.race([
      Promise.all(phones.map((p) => p.call("beat"))),
      tick(300),
    ]);
  }
  await until(() => phones.every((p) => p.closeCode === 4429), "hang up");
  await sim();
  await until(() => sfu.closed.size === 3, "closure");
  assert.equal(await phone("D").connect(), 429);
});

test("a cutoff found by a new caller persists after everyone left", async (t) => {
  // Three phones fit in the first minute. The next minute does not.
  const { phones, phone, sfu, sim, restart } = await trio(t, {
    OTHER_BYTES: String(950e9 - 14 * 13 * 960000 - 9 * 960000),
  });
  assert.equal((await sim()).stopped, false);
  let status = 101;
  for (let i = 0; i < 5 && status === 101; i++) {
    await sim(15000);
    status = await phone("D" + i).connect();
    if (status === 101) await Promise.all(phones.map((p) => p.call("beat")));
  }
  assert.equal(status, 429);
  await until(async () => (await sim()).peers.length === 0, "everyone gone");
  assert.equal((await sim(60000)).stopped, true);
  assert.equal(await phone("E").connect(), 429);
  await restart();
  assert.equal(await phone("E").connect(), 429);
  assert.equal((await sim()).stopped, true);
  assert.equal(sfu.closed.size, 3);
});

test("all 14 phones recover together after a short and a long outage", async (t) => {
  const { phone, sfu, sim } = await simulate(t);
  const phones = Array.from({ length: 14 }, (_, i) => phone("P" + i));
  await Promise.all(phones.map((p) => p.enter()));
  const full = () =>
    until(() => phones.every((p) => p.names().length === 13), "all 14");
  await full();
  for (const p of phones) p.ws.close(1000);
  await sim(20000);
  const resumed = await Promise.all(phones.map((p) => p.connect(p)));
  assert.deepEqual(resumed, Array(14).fill(101));
  assert.equal(sfu.sessions.size, 14);
  for (const p of phones) p.ws.close(1000);
  await sim(40000);
  for (const p of phones) p.room = { people: [] };
  const joined = await Promise.all(phones.map((p) => p.enter()));
  assert.deepEqual(joined, Array(14).fill(200));
  await full();
  assert.equal((await sim()).peers.length, 14);
  assert.deepEqual(sfu.violations, []);
});

test("repeated force quits never fill the room with ghosts", async (t) => {
  const { phone, sfu, sim } = await simulate(t);
  const phones = Array.from({ length: 14 }, (_, i) => phone("P" + i));
  await Promise.all(phones.map((p) => p.enter()));
  for (let i = 0; i < 40; i++) {
    const p = phones[i % 7];
    p.ws.close(1000);
    await tick(5);
    // The app retries a refused join. The closing session needs a moment.
    assert.equal(await p.connect(), 101);
    await until(async () => (await p.join()) === 200 || void (await sim()));
    await sim(3000);
    await Promise.all(phones.map((x) => x.call("beat")));
  }
  await sim();
  const { peers } = await sim();
  assert.equal(peers.length, 14);
  assert.equal(sfu.closed.size, 40);
  assert.equal(phones.some((p) => p.reset), false);
  await until(() => phones.every((p) => p.names().length === 13), "all 14");
  assert.deepEqual(sfu.violations, []);
});

test("unconfirmed closure is retried and still counts toward 14", async (t) => {
  const { phone, sfu, sim } = await simulate(t);
  sfu.fail = (op) => op === "close";
  const a = phone("A");
  await a.enter();
  await a.call("leave");
  await sim();
  let { peers } = await sim();
  assert.equal(peers.length, 1);
  assert.equal(peers[0].failures, 1);
  for (let i = 0; i < 13; i++) assert.equal(await phone("P" + i).enter(), 200);
  assert.equal(await phone("Q").enter(), 409);
  sfu.fail = () => false;
  await sim(6000);
  ({ peers } = await sim());
  assert.equal(peers.length, 13);
});

test("closure needs every track, or proof that the session is gone", async (t) => {
  const { phones, sfu, sim } = await trio(t);
  sfu.closing = (tracks) => tracks.slice(1);
  await phones[0].call("leave");
  await sim();
  assert.equal((await sim()).peers.length, 3);
  // Already closed tracks count as closed.
  sfu.closing = (tracks) =>
    tracks.map((x) => ({ ...x, errorCode: "close_track_error" }));
  await sim(6000);
  assert.equal((await sim()).peers.length, 2);
  // A failed close followed by 410 on inspection also proves closure.
  sfu.fail = (op) => op === "close";
  await phones[1].call("leave");
  await sim();
  assert.equal((await sim()).peers.length, 2);
  sfu.closed.add("s2");
  await phones[2].call("beat");
  await sim(6000);
  assert.equal((await sim()).peers.length, 1);
});

test("14 phones join at once and stay for an hour within free limits", async (t) => {
  // One simulated hour. Compare double the use with the daily limits.
  const { phone, sfu, sim, db } = await simulate(t, {
    UNTIL: String(Date.now() + 3590000),
  });
  sfu.delay = () => tick(5);
  const phones = Array.from({ length: 14 }, (_, i) => phone("P" + i));
  assert.deepEqual(
    await Promise.all(phones.map((p) => p.enter())),
    Array(14).fill(200),
  );
  await until(() => phones.every((p) => p.names().length === 13), "all 14");
  assert.deepEqual(sfu.violations, []);
  assert.equal(sfu.sessions.size, 14);
  let messages = 0;
  const before = (await sim()).rows;
  for (let round = 0; round < 354; round++) {
    await sim(10000);
    const replies = await Promise.all(phones.map((p) => p.call("beat")));
    assert.ok(replies.every((r) => r.status === 200));
    const p = phones[round % 14];
    await p.call("press", { seq: round * 2 + 1, down: true });
    await p.call("press", { seq: round * 2 + 2, down: false });
    messages += 16;
  }
  const rows = (await sim()).rows - before;
  assert.equal(phones.some((p) => p.reset), false);
  t.diagnostic(
    `59 min: ${messages} messages, ${rows} rows, ${db.reads} reads`,
  );
  // Daily free limits are 100,000 messages and rows. Two hours use twice this.
  assert.ok(messages * 2 < 20000 && rows * 2 < 20000);
});
