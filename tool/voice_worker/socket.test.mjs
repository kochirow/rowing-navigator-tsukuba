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
  for (let i = 0; i < 29; i++) await sim(10000).then(beats);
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

test("an administrator can close the service", async (t) => {
  const { phone, sfu } = await simulate(t, { CLOSED: "1" });
  assert.equal(await phone("D").connect(), 503);
  assert.equal(sfu.calls, 0);
});

test("budget cutoff during a call closes every session", async (t) => {
  const { phones, phone, sfu, sim } = await trio(t);
  await sim(0, "&used=969e9");
  phones[0].call("beat");
  await until(() => phones.every((p) => p.closeCode === 4429), "hang up");
  await sim();
  await until(() => sfu.closed.size === 3, "closure");
  assert.equal(await phone("D").connect(), 429);
});

test("a cutoff found by a new caller persists until usage expires", async (t) => {
  const { phone, sfu, sim, restart } = await trio(t);
  assert.equal((await sim(0, "&used=969e9")).stopped, false);
  assert.equal(await phone("D").connect(), 429);
  await until(async () => (await sim()).peers.length === 0, "everyone gone");
  assert.equal((await sim(60000)).stopped, true);
  await restart();
  assert.equal(await phone("E").connect(), 429);
  assert.equal(sfu.closed.size, 3);
  await sim(31 * 86400000);
  assert.equal(await phone("E").enter(), 200);
});

test("the boat is shown and can change during a call", async (t) => {
  const { phone } = await simulate(t);
  const [a, b] = ["A", "B"].map(phone);
  await a.enter();
  await b.connect();
  await b.join({ boat: "4+" });
  await until(() => a.room.people[0]?.boat === "4+", "boat");
  await b.call("boat", { boat: "監視" });
  await until(() => a.room.people[0]?.boat === "監視", "new boat");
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

test("unconfirmed closure is retried without blocking the others", async (t) => {
  const { phone, sfu, sim } = await simulate(t);
  sfu.fail = (op) => op === "close";
  const a = phone("A");
  await a.enter();
  await a.call("leave");
  await sim();
  let { peers } = await sim();
  assert.equal(peers.length, 1);
  assert.equal(peers[0].failures, 1);
  assert.equal(await phone("B").enter(), 200);
  sfu.fail = () => false;
  await sim(6000);
  ({ peers } = await sim());
  assert.deepEqual(
    peers.map((p) => p.name),
    ["B"],
  );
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

test("50 phones start together and stay within the free limits", async (t) => {
  const { phone, sfu, sim, db } = await simulate(t);
  sfu.delay = () => tick(5);
  const phones = Array.from({ length: 50 }, (_, i) => phone("P" + i));
  const heard = (n) =>
    until(async () => {
      await sim(); // Runs a due alarm.
      return phones.every((p) => p.names().length === n);
    }, n + " others");
  const start = performance.now();
  assert.deepEqual(
    await Promise.all(phones.map((p) => p.enter())),
    Array(50).fill(200),
  );
  await heard(49);
  t.diagnostic(`all connected after ${Math.round(performance.now() - start)} ms`);
  assert.equal(await phone("Q").enter(), 409);
  assert.deepEqual(sfu.violations, []);

  // Ten simulated minutes, two talks every ten seconds.
  const before = (await sim()).rows;
  const reads = db.reads;
  let messages = 0;
  for (let round = 0; round < 60; round++) {
    await sim(10000);
    const replies = await Promise.all(phones.map((p) => p.call("beat")));
    assert.ok(replies.every((r) => r.status === 200));
    for (const p of [phones[round % 50], phones[(round + 25) % 50]]) {
      p.seq = (p.seq ?? 0) + 2;
      await p.call("press", { seq: p.seq - 1, down: true });
      await p.call("press", { seq: p.seq, down: false });
    }
    messages += 54;
  }
  const { rows, mostRequests } = await sim();
  const day = (n) => n * 6 * 6; // six hours
  t.diagnostic(
    `six hours: ${day(messages) / 20} requests, ${day(rows - before)} rows, ` +
      `${day(db.reads - reads)} reads, at most ${mostRequests} calls per event`,
  );
  assert.equal(phones.some((p) => p.reset), false);
  // Free daily limits: 100,000 requests and rows, 50,000 Firestore reads.
  assert.ok(day(messages) / 20 < 50000 && day(rows - before) < 50000);
  assert.ok(day(db.reads - reads) < 25000);

  // Everyone goes home at once.
  await Promise.all(phones.map((p) => p.call("leave")));
  await until(async () => (await sim(1000)).peers.length === 0, "all closed");
  assert.equal(sfu.closed.size, 50);
  assert.ok((await sim()).mostRequests <= 50);
});
