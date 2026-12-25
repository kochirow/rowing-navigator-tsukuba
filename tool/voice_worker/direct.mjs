// Individual calls. Every phone publishes one track for everyone and one per
// button. A button's track is subscribed only for the members of its group.
//
// The microphone opens on the phone, without asking the server. So a button may
// only move to another group in this order:
//   1. the phone confirms ("arm") that it no longer talks to the old group,
//   2. the SFU confirms that nobody of the old group is subscribed,
//   3. every member of the new group is subscribed.
// Only then is the button shown as ready.
import { check, isLive } from "./room.mjs";

export const trackNames = ["voice", "direct1", "direct2", "direct3"];
const buttons = trackNames.length - 1;
const absentMs = 30000;

const emptySlots = () => Array(buttons).fill(null);
const label = (p) => [p.boat, p.name].filter(Boolean).join(" ");
const groupOf = (state, id) => state.groups?.find((g) => g.id === id);
const isMember = (state, id, uid) =>
  groupOf(state, id)?.uids.includes(uid) === true;
const online = (state, uid, now) =>
  state.peers.find((p) => p.uid === uid && isLive(p, now));

// Everything that may reach this session, including unconfirmed changes.
export const held = (p) => [...(p.direct ?? []), ...(p.adding ?? [])];

function allowed(state, me, d) {
  const from = state.peers.find((p) => p.key === d.from);
  return from?.slots?.[d.slot]?.id === d.id && isMember(state, d.id, me.uid);
}

export const stale = (state, me) =>
  (me.direct ?? []).filter((d) => !allowed(state, me, d));

// Tracks prepared for this listener, but not subscribed yet.
export function wanted(state, me, now) {
  const have = held(me);
  return state.peers.flatMap((p) =>
    p === me || !p.active || !isLive(p, now)
      ? []
      : (p.slots ?? []).flatMap((s, slot) =>
          s?.armed &&
          isMember(state, s.id, me.uid) &&
          !have.some(
            (d) => d.from === p.key && d.slot === slot && d.id === s.id,
          )
            ? [{ from: p.key, slot, id: s.id }]
            : [],
        ),
  );
}

export function isReady(state, me, slot, now) {
  const s = me.slots?.[slot];
  const group = s?.armed && groupOf(state, s.id);
  if (!group || !group.uids.includes(me.uid)) return false;
  const mine = (d) => d.from === me.key && d.slot === slot;
  return (
    // Retired sessions count as well, until the SFU confirms their closure.
    state.peers.every((p) =>
      held(p).every(
        (d) => !mine(d) || (d.id === s.id && group.uids.includes(p.uid)),
      ),
    ) &&
    group.uids.every((uid) => {
      if (uid === me.uid) return true;
      const p = online(state, uid, now);
      return p?.active && p.direct?.some((d) => mine(d) && d.id === s.id);
    })
  );
}

// Give the group one of the phone's buttons. The least recently used one moves.
export function assign(state, p, id, now) {
  if (!p.slots) return;
  let i = p.slots.findIndex((s) => s?.id === id);
  if (i >= 0) {
    p.slots[i].at = now;
    return;
  }
  const busy = p.talk ? p.talkTo?.slot : null;
  const age = (n) => (n === busy ? Infinity : (p.slots[n]?.at ?? 0));
  i = [...p.slots.keys()].reduce((a, b) => (age(b) < age(a) ? b : a));
  p.slots[i] = { id, at: now, armed: false };
}

export function select(state, me, to, now) {
  check(me.active && me.slots, 409);
  check(Array.isArray(to) && to.length > 0 && to.length <= state.peers.length);
  const people = to.map((key) =>
    state.peers.find((p) => p.key === key && p !== me),
  );
  check(
    people.every((p) => p?.active && isLive(p, now)),
    409,
  );
  const members = [me, ...new Set(people)];
  const uids = members.map((p) => p.uid).sort();
  state.groups ??= [];
  let group = state.groups.find((g) => g.uids.join("\n") === uids.join("\n"));
  if (!group) {
    group = {
      id: crypto.randomUUID(),
      uids,
      names: Object.fromEntries(members.map((p) => [p.uid, label(p)])),
      gone: {},
    };
    state.groups.push(group);
  }
  assign(state, me, group.id, now);
}

export function arm(me, { slot, id }) {
  const s = me.slots?.[slot];
  if (s?.id === id && !(me.talk && me.talkTo?.slot === slot)) s.armed = true;
}

// Where a new talk goes. Recipients get a button to answer with.
export function address(state, me, data, now) {
  me.talkTo = null;
  if (data.slot === undefined) return;
  me.talkTo = { slot: data.slot, id: data.group };
  if (
    me.slots?.[data.slot]?.id !== data.group ||
    !isReady(state, me, data.slot, now)
  ) {
    me.stoppedBy = "相手の準備ができていないため";
    return;
  }
  me.slots[data.slot].at = now;
  for (const uid of groupOf(state, data.group).uids)
    if (uid !== me.uid) {
      const p = online(state, uid, now);
      if (p) assign(state, p, data.group, now);
    }
}

export const canHear = (state, me, p) =>
  !p.talkTo || isMember(state, p.talkTo.id, me.uid);

export function depart(state, uid) {
  for (const g of state.groups ?? []) g.uids = g.uids.filter((u) => u !== uid);
}

// A rejoining phone keeps its buttons, but has to arm them again.
export function inherit(state, uid) {
  const old = state.peers.findLast((p) => p.uid === uid && p.slots);
  return (old?.slots ?? emptySlots()).map((s) =>
    s && isMember(state, s.id, uid) ? { ...s, armed: false } : null,
  );
}

// Drop people who are gone for good, and stop talks that lost their group.
export function review(state, now) {
  if (!state.groups?.length) return;
  const { peers } = state;
  for (const g of state.groups) {
    for (const uid of g.uids) {
      if (online(state, uid, now)) delete g.gone[uid];
      else g.gone[uid] ??= now;
    }
    g.uids = g.uids.filter((uid) => !(now - g.gone[uid] >= absentMs));
  }
  const used = new Set(peers.flatMap((p) => p.slots ?? []).map((s) => s?.id));
  state.groups = state.groups.filter((g) => g.uids.length > 1 && used.has(g.id));
  const keys = new Set(peers.map((p) => p.key));
  for (const p of peers) {
    if (p.slots)
      p.slots = p.slots.map((s) =>
        s && isMember(state, s.id, p.uid) ? s : null,
      );
    // The speaker's session is gone, so there is nothing left to receive.
    if (p.direct) p.direct = p.direct.filter((d) => keys.has(d.from));
    if (p.talk && p.talkTo && !isReady(state, p, p.talkTo.slot, now))
      p.stoppedBy ??= "相手の接続が変わったため";
  }
}

export const buttonsOf = (state, me, now) =>
  (me.slots ?? []).flatMap((s, slot) => {
    const group = s && groupOf(state, s.id);
    if (!group) return [];
    return {
      slot,
      id: s.id,
      armed: s.armed,
      ready: isReady(state, me, slot, now),
      names: group.uids
        .filter((uid) => uid !== me.uid)
        .map((uid) => {
          const p = online(state, uid, now);
          return p ? label(p) : group.names[uid];
        }),
    };
  });
