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
export const maxPeers = 50;
// Retired sessions count until the SFU confirms their closure.
export const maxSessions = 70;
// Ended subscriptions stay in the SDP. Rebuild before it grows large.
export const maxMids = 160;

// The free allowance is 1,000 GB a month for the whole account. Counting the
// last 31 days stays below it wherever the billing month starts.
const limit = 970e9;
const resume = 900e9;
const windowDays = 31;
const dayMs = 86400000;
// Opus is capped at 32 kbps, about 60 kbps with packet headers: assume twice
// that while someone holds the button. A muted track only sends DTX packets,
// about 1.5 kbps: assume 8. To be checked against Cloudflare's measured usage.
const talkBytesPerMs = 128 / 8;
const idleBytesPerMinute = (8000 / 8) * 60;
const pairs = (n) => n * (n - 1);
// Everyone talking for the minute a shutdown may take.
const headroom = pairs(maxPeers) * talkBytesPerMs * 60000;

function charge(state, now, bytes) {
  const day = Math.floor(now / dayMs);
  state.days[day] = (state.days[day] ?? 0) + bytes;
}

// Charge everyone's talk up to now. peers: every session that may still
// receive audio, including unclosed ones.
export function settle(state, peers, now) {
  state.days ??= { [Math.floor(now / dayMs)]: state.reserved ?? 0 };
  for (const p of peers) {
    if (!p.talk) continue;
    charge(
      state,
      now,
      Math.max(0, now - (p.billed ?? now)) * talkBytesPerMs * (peers.length - 1),
    );
    p.billed = now;
  }
}

export function budget(state, env, now, peers, joining = 0) {
  check(!env.CLOSED, 503);
  settle(state, peers, now);
  const today = Math.floor(now / dayMs);
  for (const day of Object.keys(state.days))
    if (Number(day) <= today - windowDays) delete state.days[day];
  // Charge each started minute once, for the largest room seen in it.
  const minute = Math.floor(now / 60000);
  if (state.minute !== minute) {
    state.minute = minute;
    state.charged = 0;
  }
  const direct = peers.reduce((n, p) => n + (p.direct?.length ?? 0), 0);
  const idle =
    (pairs(peers.length + joining) + direct) * idleBytesPerMinute;
  if (idle > state.charged) {
    charge(state, now, idle - state.charged);
    state.charged = idle;
  }
  const projected =
    Object.values(state.days).reduce((a, b) => a + b, 0) + headroom;
  if (projected >= limit) state.stopped = true;
  else if (projected < resume) state.stopped = false;
  check(!state.stopped, 429);
  return { until: now + leaseMs, near: projected >= 940e9 };
}

export function press(me, data, now) {
  const { seq, down } = data;
  check(Number.isSafeInteger(seq) && seq > 0 && typeof down === "boolean");
  if (seq <= me.seq) return;
  me.seq = seq;
  if (down) {
    me.talk = seq;
    me.deadline = now + 120000;
    me.billed = now;
    me.stoppedBy = null;
  } else {
    me.talk = null;
  }
}

// Shown next to the verified name. Chosen by the phone, so keep it harmless.
export const boatLabel = (v) =>
  typeof v === "string" ? v.replace(/[^\p{L}\p{N}+-]/gu, "").slice(0, 6) : "";

export const isLive = (p, now) => !p.closing && p.until > now;

// The number of published tracks: one for everyone, or also one per button.
export function checkOffer(sdp) {
  check(typeof sdp === "string" && sdp.startsWith("v=0"));
  const media = sdp.split(/^(?=m=)/m).slice(1);
  check(media.length === 1 || media.length === 4);
  media.forEach((m, i) =>
    check(
      m.startsWith("m=audio ") &&
        /^a=sendonly\r?$/m.test(m) &&
        new RegExp(`^a=mid:${i}\\r?$`, "m").test(m),
    ),
  );
  return media.length;
}

export const trackOk = (t) => !t.errorCode && /^\d{1,5}$/.test(t.mid);

// Peers whose published audio this listener has not been offered yet.
export function missing(peers, me, now) {
  return peers.filter(
    (p) => p !== me && p.active && isLive(p, now) && !me.subs.includes(p.key),
  );
}

// People who can hear this peer, plus the stop order for its own talk.
export function snapshot(peers, me, now, hears = () => true) {
  return {
    people: peers
      .filter(
        (p) =>
          p !== me && p.active && isLive(p, now) && p.subs.includes(me.key),
      )
      .map((p) => ({
        key: p.key,
        name: p.name,
        boat: p.boat ?? "",
        talk: hears(p) ? (p.talk ?? null) : null,
        direct: hears(p) && Boolean(p.talk && p.talkTo),
      })),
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
