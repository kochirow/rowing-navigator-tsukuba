// 練習の振り返り(review_web/)を手元で試すためのサーバー。
// ドライブの代わりに手元の ZIP(日付ごとのフォルダ)を読み、Apps Script の受け口と同じ形で返す。
// ZIP から再生用データへの詰め替えは、本番と同じ tool/gas/log_upload/Replay.gs を使う。
//
//   node tool/review_web/build_hazard.mjs
//   node tool/review_web/dev_server.mjs <ZIPの日付フォルダが並ぶフォルダ> [ポート=8766]
//   → http://localhost:8766/?api=http://localhost:8766/api
//   データ用サイト(Publish.gs)の代わりも試すとき:
//   → http://localhost:8766/?api=http://localhost:8766/api&data=http://localhost:8766/data/
//   (/data/ は新しい HOT 日だけを置いたことにし、それより前の日は ?a=day から読ませる)
//
// 判定(annotations)はメモリにだけ持つ(止めると消える)。
import { createServer } from 'node:http';
import { readFileSync, readdirSync, statSync, existsSync } from 'node:fs';
import { join, dirname, extname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { inflateRawSync } from 'node:zlib';
import vm from 'node:vm';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..', '..');
const logs = process.argv[2];
const port = Number(process.argv[3] || 8766);
const HOT = 10;
if (!logs) { console.error('使い方: node tool/review_web/dev_server.mjs <ZIPの日付フォルダが並ぶフォルダ> [ポート]'); process.exit(1); }

const ctx = { module: { exports: {} }, console, Date, JSON, Math, Number, String, Object, Array, isFinite, isNaN, RegExp };
vm.runInNewContext(readFileSync(join(root, 'tool/gas/log_upload/Replay.gs'), 'utf8'), ctx);
const R = ctx.module.exports;

function unzip(buf) {
  const files = {};
  let end = buf.length - 22;
  while (end >= 0 && buf.readUInt32LE(end) !== 0x06054b50) end--;
  let pos = buf.readUInt32LE(end + 16);
  const count = buf.readUInt16LE(end + 10);
  for (let i = 0; i < count; i++) {
    const method = buf.readUInt16LE(pos + 10), size = buf.readUInt32LE(pos + 20);
    const nlen = buf.readUInt16LE(pos + 28), elen = buf.readUInt16LE(pos + 30), clen = buf.readUInt16LE(pos + 32);
    const local = buf.readUInt32LE(pos + 42);
    const name = buf.slice(pos + 46, pos + 46 + nlen).toString('utf8');
    const data = local + 30 + buf.readUInt16LE(local + 26) + buf.readUInt16LE(local + 28);
    const raw = buf.slice(data, data + size);
    if (/(bundle_manifest\.json|track\.csv|tracks\.csv|alerts\.jsonl|events\.jsonl)$/.test(name)) {
      files[name] = (method === 8 ? inflateRawSync(raw) : raw).toString('utf8');
    }
    pos += 46 + nlen + elen + clen;
  }
  return files;
}

const cache = {};
function dayRecords(date) {
  if (cache[date]) return cache[date];
  const dir = join(logs, date);
  return cache[date] = readdirSync(dir).filter(f => f.endsWith('.zip')).sort().flatMap(f => {
    try { return [R.buildReplayRecord_(unzip(readFileSync(join(dir, f))), f.normalize('NFC'))]; }
    catch (e) { console.warn('skip', f, e.message); return []; }
  });
}
const notes = {}, events = {};
const dates = () => readdirSync(logs).filter(d => /^\d{4}-\d{2}-\d{2}$/.test(d) && statSync(join(logs, d)).isDirectory()).sort();

const types = { '.html': 'text/html; charset=utf-8', '.json': 'application/json', '.js': 'text/javascript' };
createServer((req, res) => {
  const url = new URL(req.url, 'http://x');
  const send = (obj) => { res.writeHead(200, { 'Content-Type': 'application/json', 'Access-Control-Allow-Origin': '*' }); res.end(JSON.stringify(obj)); };
  const daysList = () => ({ ok: true, days: dates().map(date => ({ date, records: dayRecords(date).map(R.replaySummary_), labels: Object.fromEntries(Object.entries(notes[date] || {}).filter(([, n]) => n.v).map(([k, n]) => [k, n.v])), events: events[date] || null })).filter(d => d.records.length) });
  if (url.pathname === '/data/index.json') {
    const list = daysList();
    list.days.forEach((d, i) => { d.hot = i >= list.days.length - HOT; });
    return send(list);
  }
  const m = url.pathname.match(/^\/data\/days\/(\d{4}-\d{2}-\d{2})\.json$/);
  if (m) {
    const list = dates();
    if (list.indexOf(m[1]) < list.length - HOT) { res.writeHead(404); return res.end('not found'); }
    return send({ v: 1, date: m[1], records: dayRecords(m[1]), notes: notes[m[1]] || {} });
  }
  if (url.pathname === '/api' && req.method === 'GET') {
    const a = url.searchParams.get('a');
    if (a === 'days') return send(daysList());
    if (a === 'day') { const d = url.searchParams.get('d'); return send({ ok: true, date: d, records: dates().includes(d) ? dayRecords(d) : [], notes: notes[d] || {} }); }
    if (a === 'notes') { const d = url.searchParams.get('d'); return send({ ok: true, date: d, notes: notes[d] || {} }); }
    return send({ ok: true });
  }
  if (url.pathname === '/api' && req.method === 'POST') {
    let body = ''; req.on('data', c => body += c); req.on('end', () => {
      const b = JSON.parse(body);
      if (b.action === 'events') { events[b.date] = { algo: b.algo, ids: b.ids }; return send({ ok: true }); }
      if (b.action === 'annotate') {
        const entry = { at: new Date().toISOString(), who: b.who || '', v: b.label, memo: b.memo || '' };
        const day = notes[b.date] = notes[b.date] || {};
        const prev = day[b.eventId] || { hist: [] };
        day[b.eventId] = { v: entry.v, memo: entry.memo, hist: [entry, ...prev.hist] };
        return send({ ok: true, note: day[b.eventId] });
      }
      send({ ok: false, error: 'bad_request' });
    });
    return;
  }
  let p = url.pathname;
  if (p.endsWith('/')) p += 'index.html';
  const file = join(root, 'review_web', p);
  if (!file.startsWith(join(root, 'review_web')) || !existsSync(file)) { res.writeHead(404); return res.end('not found'); }
  res.writeHead(200, { 'Content-Type': types[extname(file)] || 'application/octet-stream' });
  res.end(readFileSync(file));
}).listen(port, () => console.log(`http://localhost:${port}/?api=http://localhost:${port}/api`));
