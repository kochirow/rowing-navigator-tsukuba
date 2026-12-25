// Test-only entry. Runs the real Room in workerd with a movable clock, so a
// two-hour practice does not take two hours. Never deployed.
import { AsyncLocalStorage } from "node:async_hooks";
import worker, { Room } from "./worker.mjs";

// Free Workers may make 50 outgoing requests per event, including the work an
// event leaves behind.
const events = new AsyncLocalStorage();
let mostRequests = 0;
const realFetch = globalThis.fetch;
globalThis.fetch = (...args) => {
  const event = events.getStore();
  if (event) mostRequests = Math.max(mostRequests, ++event.n);
  return realFetch(...args);
};

const realNow = Date.now.bind(Date);
let shift = 0;
Date.now = () => realNow() + shift;

export class SimRoom extends Room {
  constructor(ctx, env) {
    const count = { rows: 0, alarmAt: null };
    const storage = {
      get: (k) => ctx.storage.get(k),
      put: (k, v) => {
        count.rows++;
        return ctx.storage.put(k, v);
      },
      getAlarm: async () => null,
      setAlarm: async (at) => {
        count.rows++;
        count.alarmAt = at;
      },
    };
    super(
      new Proxy(ctx, {
        get: (t, k) => {
          if (k === "storage") return storage;
          const v = t[k];
          return typeof v === "function" ? v.bind(t) : v;
        },
      }),
      env,
    );
    this.count = count;
  }

  webSocketMessage(ws, raw) {
    return events.run({ n: 0 }, () => super.webSocketMessage(ws, raw));
  }

  alarm() {
    return events.run({ n: 0 }, () => super.alarm());
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname !== "/sim") return super.fetch(request);
    shift += Number(url.searchParams.get("shift") ?? 0);
    if (url.searchParams.has("restart")) this.ctx.abort();
    // Pretend that yesterday's calls used this many bytes.
    if (url.searchParams.has("used")) {
      const yesterday = Math.floor(Date.now() / 86400000) - 1;
      this.state.days = { [yesterday]: Number(url.searchParams.get("used")) };
    }
    const { count } = this;
    if (count.alarmAt !== null && count.alarmAt <= Date.now()) {
      count.alarmAt = null;
      await this.alarm();
    }
    return Response.json({
      rows: count.rows,
      peers: this.state.peers,
      days: this.state.days,
      mostRequests,
      stopped: this.state.stopped,
    });
  }
}

export default {
  fetch(request, env) {
    if (new URL(request.url).pathname === "/sim")
      return env.ROOM.get(env.ROOM.idFromName("pilot")).fetch(request);
    return worker.fetch(request, env);
  },
};
