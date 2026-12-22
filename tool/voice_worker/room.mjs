// Pure rules for one invited team. No network or storage access here.
export class Failure extends Error {
  constructor(status) {
    super();
    this.status = status;
  }
}
export function check(value, status = 400) {
  if (!value) throw new Failure(status);
}

// Clients renew every 10 s. A shorter gap keeps the audio and resumes signaling.
export const leaseMs = 30000;
export const maxPeers = 14;
// Subscriptions to departed peers stay in the SDP. Rebuild before it grows large.
export const maxSubs = 64;

const limit = 950e9;
// Opus is capped at 32 kbps, about 60 kbps with packet headers. Assume twice
// that for every stream, all the time, although silence sends far less.
// An estimate to be checked against Cloudflare's measured usage.
const streamBytesPerMinute = (128000 / 8) * 60;
const roomBytes = (n) => n * (n - 1) * streamBytesPerMinute;

// peers: every session that may still receive audio, including unclosed ones.
export function budget(state, env, now, peers) {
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
      until <= now + 3 * 3600000 &&
      /^\d+$/.test(env.OTHER_BYTES) &&
      Number.isSafeInteger(base),
    503,
  );
  if (state.period !== start) {
    check(!state.end || start >= state.end, 503);
    Object.assign(state, { period: start, end, reserved: 0, stopped: false });
  }
  check(end === state.end, 503);
  // Reserve each started minute for the largest room seen in it, plus one full
  // room minute for delayed shutdown. Not a billing cap.
  const minute = Math.floor(now / 60000);
  if (state.minute !== minute) {
    state.minute = minute;
    state.charged = 0;
  }
  const charge = Math.max(state.charged ?? 0, roomBytes(peers));
  state.reserved += charge - (state.charged ?? 0);
  state.charged = charge;
  const projected = base + state.reserved + roomBytes(maxPeers);
  if (projected >= limit) state.stopped = true;
  check(!state.stopped, 429);
  return { until: Math.min(now + leaseMs, until), near: projected >= 900e9 };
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

export const isLive = (p, now) => !p.closing && p.until > now;

export function checkOffer(sdp) {
  check(
    typeof sdp === "string" &&
      sdp.startsWith("v=0") &&
      /^a=sendonly\r?$/m.test(sdp) &&
      /^m=audio /m.test(sdp) &&
      sdp.match(/^m=/gm)?.length === 1 &&
      /^a=mid:0\r?$/m.test(sdp),
  );
}

export const trackOk = (t) => !t.errorCode && /^\d{1,5}$/.test(t.mid);

// Peers whose published audio this listener has not been offered yet.
export function missing(peers, me, now) {
  return peers.filter(
    (p) => p !== me && p.active && isLive(p, now) && !me.subs.includes(p.key),
  );
}

// People who can hear this peer, plus the stop order for its own talk.
export function snapshot(peers, me, now) {
  return {
    people: peers
      .filter(
        (p) =>
          p !== me && p.active && isLive(p, now) && p.subs.includes(me.key),
      )
      .map(({ key, name, talk }) => ({ key, name, talk: talk ?? null })),
    stoppedBy: me.stoppedBy ?? null,
    seq: me.seq,
  };
}

// A stop names one talk of one speaker, so a late order cannot hit the next talk.
export function stop(peers, me, data, now) {
  const target = peers.find((p) => p.key === data.target);
  check(
    me.active && target && isLive(target, now) && me.subs.includes(target.key),
    403,
  );
  // Keep the talk visible until the sender actually releases the gate.
  if (target.talk && target.talk === data.talk) target.stoppedBy ??= me.name;
}
