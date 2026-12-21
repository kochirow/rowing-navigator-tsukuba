// One invited team per land trial. Never accept arbitrary SFU session or track IDs.
export class Failure extends Error {
  constructor(status) {
    super();
    this.status = status;
  }
}
export function check(value, status = 400) {
  if (!value) throw new Failure(status);
}

const limit = 950e9;
export function budget(state, env, now) {
  const start = Number(env.PERIOD_START),
    end = Number(env.PERIOD_END);
  const until = Number(env.UNTIL),
    base = Number(env.OTHER_BYTES);
  check(
    start <= now &&
      now < end &&
      end - start <= 32 * 86400000 &&
      until > now &&
      until <= end &&
      until <= now + 3600000 &&
      /^\d+$/.test(env.OTHER_BYTES) &&
      Number.isSafeInteger(base),
    503,
  );
  if (state.period !== start) {
    check(!state.end || start >= state.end, 503);
    Object.assign(state, { period: start, end, reserved: 0, stopped: false });
  }
  check(end === state.end, 503);
  // Reserve every started minute for all 14x13 streams at 1 Mbps each,
  // plus a minute for delayed shutdown. A trial estimate, not a billing cap.
  const minute = Math.floor(now / 60000);
  const charge = 14 * 13 * 125000 * 60;
  if (state.minute !== minute) {
    state.reserved += charge;
    state.minute = minute;
  }
  const projected = base + state.reserved + charge;
  if (projected >= limit) state.stopped = true;
  check(!state.stopped, 429);
  return { until: Math.min(now + 15000, until), near: projected >= 900e9 };
}

export function press(me, data, now) {
  const { seq, down } = data;
  check(Number.isSafeInteger(seq) && seq > 0 && typeof down === "boolean");
  if (seq <= me.seq) return;
  me.seq = seq;
  if (down) {
    me.talk = seq;
    me.deadline = now + 120000;
    me.stoppedBy = null;
  } else {
    me.talk = null;
  }
}

function validateTracks(result, count) {
  check(
    result.tracks?.length === count &&
      result.tracks.every((t) => !t.errorCode && /^\d{1,5}$/.test(t.mid)),
    502,
  );
}

export async function step(peers, user, data, api, now, until) {
  const { op, sdp, key } = data;
  // Retired sessions still count against the budget until SFU closure.
  const me = peers.find(
    (p) => p.uid === user.uid && !p.closing && p.until > now,
  );
  if (op === "join") {
    check(!me && peers.length < 14, 409);
    check(
      typeof sdp === "string" &&
        sdp.startsWith("v=0") &&
        /^a=sendonly\r?$/m.test(sdp) &&
        /^m=audio /m.test(sdp) &&
        sdp.match(/^m=/gm)?.length === 1 &&
        /^a=mid:0\r?$/m.test(sdp),
    );
    const { sessionId } = await api("new");
    check(typeof sessionId === "string" && /^[\w-]+$/.test(sessionId), 502);
    const p = {
      uid: user.uid,
      name: user.name,
      key: crypto.randomUUID(),
      sessionId,
      until,
      seq: 0,
      subs: [],
      mids: ["0"],
      active: false,
    };
    peers.push(p);
    const result = await api(sessionId + "/tracks/new", {
      sessionDescription: { type: "offer", sdp },
      tracks: [{ location: "local", mid: "0", trackName: "voice" }],
    });
    validateTracks(result, 1);
    check(result.sessionDescription?.type === "answer", 502);
    return { key: p.key, sdp: result.sessionDescription.sdp };
  }
  check(me && me.key === key && !me.closing && now < me.until, 409);
  me.until = until;
  if (op === "leave") {
    me.closing = true;
    return {};
  }
  if (op === "answer") {
    check(me.pending && typeof sdp === "string" && sdp.startsWith("v=0"));
    await api(
      me.sessionId + "/renegotiate",
      { sessionDescription: { type: "answer", sdp } },
      "PUT",
    );
    me.subs.push(...me.pending);
    me.pending = null;
    return {};
  }
  const others = peers.filter(
    (p) => p !== me && p.active && !p.closing && p.until > now,
  );
  if (op === "press") {
    check(me.active, 409);
    press(me, data, now);
    return {};
  }
  if (op === "stop") {
    const target = others.find((p) => p.key === data.target);
    check(me.active && target && me.subs.includes(target.key), 403);
    if (target.talk && target.talk === data.talk && !target.stoppedBy) {
      target.stoppedBy = me.name;
      // Keep the talk visible until the sender actually releases the gate.
    }
    return {};
  }
  check(op === "poll" && !me.pending, 409);
  me.active = true;
  const add = others.filter((p) => !me.subs.includes(p.key));
  const snapshot = {
    people: others
      .filter((p) => p.subs.includes(me.key))
      .map(({ key, name, talk }) => ({ key, name, talk })),
    stoppedBy: me.stoppedBy,
    seq: me.seq,
  };
  if (!add.length) return snapshot;
  check(me.subs.length + add.length <= 40, 409);
  const result = await api(me.sessionId + "/tracks/new", {
    tracks: add.map((p) => ({
      location: "remote",
      sessionId: p.sessionId,
      trackName: "voice",
    })),
  });
  validateTracks(result, add.length);
  me.mids.push(...result.tracks.map((t) => String(t.mid)));
  check(result.sessionDescription?.type === "offer", 502);
  me.pending = add.map((p) => p.key);
  return { ...snapshot, sdp: result.sessionDescription.sdp };
}
