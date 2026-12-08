/**
 * 練習の振り返り(Web ページ review_web/)へ、ドライブのログを渡す。
 *
 * - ZIP を受け取ったら、同じフォルダに再生用の小さなファイル `<ZIPの名前>.replay.json` を作る。
 *   ZIP の中で再生に使うのは位置と警告だけなので、診断用の events.jsonl などは入れない
 *   (1件 約150〜230KB。ZIP は原本としてそのまま残す)。
 * - 一覧(`?a=days`)とその日のデータ(`?a=day&d=YYYY-MM-DD`)を返す。
 * - 安全の出来事に付けた判定(衝突・ニアミス・問題なし)とメモを、その日のフォルダの
 *   annotations.json へ履歴ごと残す。
 *
 * 読み出しと判定の保存に部員の確認はしない(2026-12-05 利用者決定「誰でもアクセスできていい情報」)。
 * 部外に公開するときに対策を入れる。
 *
 * 集計(セット・強度・安全の出来事の検出)は Web ページでやる。決まりを直しても、
 * ドライブのデータを作り直さずに済むようにするため。ここは形を詰め替えるだけにする。
 *
 * 過去の ZIP は backfillReplays() をエディタから実行して一括で変換する。
 */

// replay.json の形を変えたら上げる。古い形のファイルは backfillReplays() が作り直す。
const REPLAY_VERSION = 1;
const REPLAY_SUFFIX = '.replay.json';
const REPLAY_INDEX_NAME = 'replay_index.json';
const ANNOTATIONS_NAME = 'annotations.json';
const LABELS = ['collision', 'nearmiss', 'ok'];
// 1回の実行の上限(6分)より前に区切り、続きは1分後の自分に任せる。
const BACKFILL_BUDGET_MS = 4.5 * 60 * 1000;
const BACKFILL_HANDLER = 'backfillReplays';

// ───────── ZIP → 再生用データ(Apps Script に依存しない部分。node でも試せる) ─────────

/** ISO 8601 の時刻を UNIX 秒にする。小数部は6桁まで来るので3桁に切る。Z が無ければ UTC とみなす。 */
function isoSec_(s) {
  if (!s) return null;
  let t = String(s).trim().replace(/Z$/, '');
  const m = t.match(/^(.*?)(\.\d+)?$/);
  t = m[1] + (m[2] ? m[2].substring(0, 4).padEnd(4, '0') : '') + 'Z';
  const v = Date.parse(t);
  return isNaN(v) ? null : v / 1000;
}

function num_(x) {
  if (x === undefined || x === null || x === '') return null;
  const v = Number(x);
  return isFinite(v) ? v : null;
}

const r1_ = v => Math.round(v * 10) / 10;
const r2_ = v => Math.round(v * 100) / 100;
const r6_ = v => Math.round(v * 1e6) / 1e6;

/** CSV を見出しつきの行の配列にする(引用符・改行入りの欄にも対応)。 */
function parseCsvRows_(text) {
  const rows = [];
  let row = [], field = '', q = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (q) {
      if (c === '"') { if (text[i + 1] === '"') { field += '"'; i++; } else q = false; }
      else field += c;
    } else if (c === '"') q = true;
    else if (c === ',') { row.push(field); field = ''; }
    else if (c === '\n' || c === '\r') {
      if (c === '\r' && text[i + 1] === '\n') i++;
      row.push(field); field = '';
      if (row.length > 1 || row[0] !== '') rows.push(row);
      row = [];
    } else field += c;
  }
  if (field !== '' || row.length) { row.push(field); rows.push(row); }
  if (!rows.length) return [];
  const head = rows[0];
  return rows.slice(1).map(r => { const o = {}; head.forEach((h, k) => { o[h] = r[k] === undefined ? '' : r[k]; }); return o; });
}

function jsonLines_(text) {
  const out = [];
  for (const line of (text || '').split('\n')) {
    if (!line.trim()) continue;
    try { out.push(JSON.parse(line)); } catch (e) { /* 途中で切れた行は読み飛ばす */ }
  }
  return out;
}

/** ファイル名 `HHmm_<名前>_<航行|監視>_<記録ID>.zip` から名前と種類を取り出す。 */
function nameFromFile_(fileName) {
  const m = String(fileName).normalize('NFC').match(/^\d{4}_(.+?)_(航行|監視)_/);
  return m ? { who: m[1], kind: m[2] === '航行' ? 'nav' : 'watch' } : null;
}

/**
 * ZIP の中身(パス → 文字列)から、再生用の1記録を作る。
 * 形は Web ページ(review_web/index.html)の読み込みと対になっている。
 */
function buildReplayRecord_(files, fileName) {
  const find = suffix => { const k = Object.keys(files).find(n => n.endsWith(suffix)); return k ? files[k] : null; };
  const bm = JSON.parse(find('bundle_manifest.json') || '{}');
  const named = nameFromFile_(fileName) || {};
  const who = named.who || '';
  if ((bm.sessions || []).length) {
    const s = bm.sessions[0];
    const pts = [];
    for (const r of parseCsvRows_(find('track.csv') || '')) {
      const lat = num_(r.filtered_lat), lng = num_(r.filtered_lng), t = isoSec_(r.timestamp);
      if (lat === null || lng === null || t === null) continue;
      const sp = num_(r.spm);
      // [時刻, 緯度, 経度, 速さ m/s, 向き°, SR(無ければ0), 港の中なら1]
      pts.push([r1_(t), r6_(lat), r6_(lng), r2_(num_(r.speed_mps) || 0), Math.round(num_(r.heading_deg) || 0), sp ? r1_(sp) : 0, r.in_harbor_area === 'true' ? 1 : 0]);
    }
    const alerts = [];
    for (const j of jsonLines_(find('alerts.jsonl'))) {
      if (j.event !== 'transition' || j.toPhase !== 'alerting') continue;
      // [時刻, 種類, 内部レベル, 距離 m, 相手(区域ID・艇)]
      alerts.push([j.t / 1000, j.category, j.riskLevel === undefined ? null : j.riskLevel, j.distanceMeters === undefined ? null : j.distanceMeters, j.targetRef || null]);
    }
    return { v: REPLAY_VERSION, kind: 'nav', who, id: s.id, boatType: s.boatType || null, dist: s.distanceMeters || null, sec: s.practiceSec || null, start: isoSec_(s.startedAt), pts, alerts };
  }
  if ((bm.practiceLogs || []).length) {
    const p = bm.practiceLogs[0];
    const boats = {}, observer = [];
    for (const r of parseCsvRows_(find('tracks.csv') || '')) {
      const lat = num_(r.lat), lng = num_(r.lng), t = isoSec_(r.utc_time);
      if (lat === null || lng === null || t === null) continue;
      const row = [r1_(t), r6_(lat), r6_(lng), r2_(num_(r.speed_mps) || 0), Math.round(num_(r.course_deg) || 0)];
      if (r.source === 'observer') { row.push(Math.round(num_(r.age_sec) || 0)); observer.push(row); }
      else { row.push(r.warn_band || '0'); const a = String(r.boat_alias || '').normalize('NFC'); (boats[a] = boats[a] || []).push(row); }
    }
    const bands = [];
    for (const j of jsonLines_(find('events.jsonl'))) {
      if (j.type === 'recorder_background' && j.details) bands.push([isoSec_(j.details.from), isoSec_(j.details.to)]);
    }
    return { v: REPLAY_VERSION, kind: 'watch', who, id: p.id, start: isoSec_(p.startedAt), sec: p.durationSec || null, boats, observer, bands };
  }
  throw new Error('no record in bundle');
}

/** 一覧に載せる要約(位置の列は持たない)。 */
function replaySummary_(rec) {
  const s = { kind: rec.kind, who: rec.who, id: rec.id, start: rec.start, sec: rec.sec };
  if (rec.kind === 'nav') { s.boatType = rec.boatType; s.dist = rec.dist; }
  else s.boats = Object.keys(rec.boats).length;
  return s;
}

// ───────── ドライブ ─────────

function unzipToTexts_(zipBlob) {
  const blob = zipBlob.copyBlob().setContentType('application/zip');
  const files = {};
  for (const b of Utilities.unzip(blob)) {
    const n = b.getName();
    if (/(bundle_manifest\.json|track\.csv|tracks\.csv|alerts\.jsonl|events\.jsonl)$/.test(n)) {
      // 航行ログの events.jsonl は診断用で大きく、再生に使わないので読まない。
      if (/events\.jsonl$/.test(n) && !/practice_/.test(n)) continue;
      files[n] = b.getDataAsString('UTF-8');
    }
  }
  return files;
}

/**
 * ZIP のファイルから replay.json を作り、同じ記録の古い replay.json を置き換える。
 * 戻り値は一覧用の要約。
 */
function writeReplayFor_(zipFile, folder) {
  const rec = buildReplayRecord_(unzipToTexts_(zipFile.getBlob()), zipFile.getName());
  const key = (zipFile.getDescription() || '').split('\n')[0];
  const name = zipFile.getName().replace(/\.zip$/, '') + REPLAY_SUFFIX;
  const old = [];
  const it = folder.getFiles();
  while (it.hasNext()) {
    const f = it.next();
    if (f.isTrashed() || !f.getName().endsWith(REPLAY_SUFFIX)) continue;
    const d = (f.getDescription() || '').split('\n')[0];
    if (f.getName() === name || (key && d === key)) old.push(f);
  }
  const file = folder.createFile(Utilities.newBlob(JSON.stringify(rec), 'application/json', name));
  file.setDescription(key + '\nzip=' + zipFile.getId() + ' v=' + REPLAY_VERSION);
  for (const f of old) f.setTrashed(true);
  const summary = replaySummary_(rec);
  summary.file = file.getId();
  summary.key = key;
  return summary;
}

function teamOfKey_(key) {
  const m = String(key || '').match(/^key=([^/]+)\//);
  return m ? m[1] : null;
}

function readJsonFile_(folder, name) {
  const it = folder.getFilesByName(name);
  while (it.hasNext()) {
    const f = it.next();
    if (!f.isTrashed()) return { file: f, data: JSON.parse(f.getBlob().getDataAsString('UTF-8')) };
  }
  return { file: null, data: null };
}

function writeJsonFile_(folder, name, data, current) {
  const text = JSON.stringify(data);
  if (current) { current.setContent(text); return current; }
  return folder.createFile(Utilities.newBlob(text, 'application/json', name));
}

/** 一覧の索引(保存先フォルダの直下)を読み、fn で書き換えて保存する。ロックの中で呼ぶ。 */
function updateIndex_(fn) {
  const root = rootFolder_();
  const cur = readJsonFile_(root, REPLAY_INDEX_NAME);
  const idx = cur.data && cur.data.v === 1 ? cur.data : { v: 1, days: {} };
  fn(idx);
  writeJsonFile_(root, REPLAY_INDEX_NAME, idx, cur.file);
  return idx;
}

function putSummary_(idx, day, summary) {
  const d = idx.days[day] = idx.days[day] || { records: [], labels: {}, events: null };
  // 同じ記録(説明の key が同じ、または種類と記録IDが同じ)の古い要約を除く。
  d.records = d.records.filter(r => !((summary.key && r.key === summary.key) || (r.kind === summary.kind && r.id === summary.id)));
  d.records.push(summary);
  d.records.sort((a, b) => a.start - b.start);
}

/** Code.gs の saveZip_ の後に呼ぶ。失敗してもログの受け取りは成功のまま返す。 */
function afterZipSaved_(saved) {
  try {
    const lock = LockService.getScriptLock();
    lock.waitLock(30000);
    try {
      const summary = writeReplayFor_(saved.file, saved.folder);
      updateIndex_(idx => putSummary_(idx, saved.day, summary));
    } finally {
      lock.releaseLock();
    }
    schedulePublish_();
  } catch (error) {
    console.warn('replay_failed ' + saved.day + ' ' + saved.file.getName() + ': ' + (error && error.message ? error.message : error));
  }
}

// ───────── 読み出し(doGet から呼ぶ) ─────────

function viewTeams_() {
  return allowedTeamIds_();
}

function visible_(summary, teams) {
  return !teams.length || teams.indexOf(teamOfKey_(summary.key)) >= 0;
}

/** 日付ごとの記録の一覧。判定の付いた出来事と、最後に数えた出来事の ID も添える。 */
function replayDays_() {
  const cur = readJsonFile_(rootFolder_(), REPLAY_INDEX_NAME);
  const idx = cur.data || { days: {} };
  const teams = viewTeams_();
  const days = [];
  for (const date of Object.keys(idx.days).sort()) {
    const d = idx.days[date];
    const records = d.records.filter(r => visible_(r, teams)).map(r => { const o = Object.assign({}, r); delete o.key; delete o.file; return o; });
    if (!records.length) continue;
    days.push({ date, records, labels: d.labels || {}, events: d.events || null });
  }
  return { ok: true, v: REPLAY_VERSION, days };
}

/** その日の再生用データをまとめて返す。 */
function replayDay_(date) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date || '')) throw fail_('bad_request', 'date');
  const cur = readJsonFile_(rootFolder_(), REPLAY_INDEX_NAME);
  const d = cur.data && cur.data.days[date];
  if (!d) return { ok: true, date, records: [], notes: {} };
  const teams = viewTeams_();
  const records = [];
  for (const s of d.records) {
    if (!visible_(s, teams)) continue;
    try { records.push(JSON.parse(DriveApp.getFileById(s.file).getBlob().getDataAsString('UTF-8'))); }
    catch (e) { console.warn('replay_read_failed ' + date + ' ' + s.file + ': ' + e.message); }
  }
  const folder = childFolder_(rootFolder_(), date);
  const notes = (readJsonFile_(folder, ANNOTATIONS_NAME).data || { events: {} }).events;
  return { ok: true, date, records, notes };
}

/** その日の判定とメモだけを返す(Hosting から読んだページが、最新の判定に差し替えるのに使う)。 */
function replayNotes_(date) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date || '')) throw fail_('bad_request', 'date');
  const it = rootFolder_().getFoldersByName(date);
  if (!it.hasNext()) return { ok: true, date, notes: {} };
  return { ok: true, date, notes: (readJsonFile_(it.next(), ANNOTATIONS_NAME).data || { events: {} }).events };
}

// ───────── 書き込み(doPost から呼ぶ。部員の確認はしない) ─────────

function cleanText_(s, max) {
  return typeof s === 'string' ? s.replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, '').trim().substring(0, max) : '';
}

/** 安全の出来事に判定とメモを付ける。履歴は消さずに先頭へ足す。 */
function annotate_(body) {
  const date = body.date, eventId = body.eventId;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date || '')) throw fail_('bad_request', 'date');
  if (typeof eventId !== 'string' || !/^[0-9A-Za-z_-]{1,80}$/.test(eventId)) throw fail_('bad_request', 'eventId');
  // 空文字は「判定を外す」。履歴には残す。
  if (body.label !== '' && LABELS.indexOf(body.label) < 0) throw fail_('bad_request', 'label');
  const entry = { at: new Date().toISOString(), who: cleanText_(body.who, 20), v: body.label, memo: cleanText_(body.memo, 500) };
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    const folder = childFolder_(rootFolder_(), date);
    const cur = readJsonFile_(folder, ANNOTATIONS_NAME);
    const data = cur.data || { v: 1, events: {} };
    const prev = data.events[eventId] || { hist: [] };
    data.events[eventId] = { v: entry.v, memo: entry.memo, hist: [entry].concat(prev.hist || []).slice(0, 100) };
    writeJsonFile_(folder, ANNOTATIONS_NAME, data, cur.file);
    updateIndex_(idx => { if (idx.days[date]) { idx.days[date].notesAt = entry.at; idx.days[date].labels = idx.days[date].labels || {}; if (entry.v) idx.days[date].labels[eventId] = entry.v; else delete idx.days[date].labels[eventId]; } });
    schedulePublish_();
    return { ok: true, note: data.events[eventId] };
  } finally {
    lock.releaseLock();
  }
}

/**
 * Web ページが数えた、その日の安全の出来事の ID を覚える(一覧の「安全の確認 N件」に使う)。
 * 検出の決まりを変えたら Web 側の algo を上げる。違う algo の記録は一覧で使わない。
 */
function rememberEvents_(body) {
  const date = body.date;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date || '')) throw fail_('bad_request', 'date');
  if (typeof body.algo !== 'number' || !Array.isArray(body.ids) || body.ids.length > 500) throw fail_('bad_request', 'ids');
  const ids = body.ids.filter(x => typeof x === 'string' && /^[0-9A-Za-z_-]{1,80}$/.test(x));
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    let changed = false;
    updateIndex_(idx => {
      const d = idx.days[date];
      if (!d) return;
      changed = JSON.stringify(d.events) !== JSON.stringify({ algo: body.algo, ids });
      d.events = { algo: body.algo, ids };
    });
    if (changed) schedulePublish_();
    return { ok: true };
  } finally {
    lock.releaseLock();
  }
}

// ───────── 過去の ZIP の一括変換(エディタから実行) ─────────

/**
 * replay.json が無い(または古い形の)ZIP を変換し、一覧の索引を作り直す。
 * 6分の上限に近づいたら区切り、1分後に続きを自動で実行する。終わったらログに「完了」と出る。
 */
function backfillReplays() {
  const started = Date.now();
  for (const t of ScriptApp.getProjectTriggers()) if (t.getHandlerFunction() === BACKFILL_HANDLER) ScriptApp.deleteTrigger(t);
  const root = rootFolder_();
  const days = root.getFolders();
  let made = 0, failed = 0, left = false;
  const summaries = {};
  while (days.hasNext()) {
    const folder = days.next();
    const day = folder.getName();
    if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) continue;
    const zips = [], replays = {};
    const it = folder.getFiles();
    while (it.hasNext()) {
      const f = it.next();
      if (f.isTrashed()) continue;
      if (f.getName().endsWith('.zip')) zips.push(f);
      else if (f.getName().endsWith(REPLAY_SUFFIX)) replays[f.getName()] = f;
    }
    summaries[day] = [];
    for (const z of zips) {
      const r = replays[z.getName().replace(/\.zip$/, '') + REPLAY_SUFFIX];
      const ver = r && (r.getDescription() || '').match(/ v=(\d+)/);
      if (ver && Number(ver[1]) === REPLAY_VERSION) {
        try {
          const rec = JSON.parse(r.getBlob().getDataAsString('UTF-8'));
          const s = replaySummary_(rec); s.file = r.getId(); s.key = (z.getDescription() || '').split('\n')[0];
          summaries[day].push(s);
          continue;
        } catch (e) { /* 読めなければ作り直す */ }
      }
      if (Date.now() - started > BACKFILL_BUDGET_MS) { left = true; break; }
      try { summaries[day].push(writeReplayFor_(z, folder)); made++; }
      catch (e) { failed++; console.warn('replay_failed ' + day + '/' + z.getName() + ': ' + e.message); }
    }
    if (left) break;
  }
  if (left) {
    ScriptApp.newTrigger(BACKFILL_HANDLER).timeBased().after(60 * 1000).create();
    console.log('途中まで: 変換 ' + made + ' 件・失敗 ' + failed + ' 件。1分後に続きを実行します');
    return;
  }
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    updateIndex_(idx => {
      for (const day of Object.keys(summaries)) {
        const keep = idx.days[day] || { labels: {}, events: null };
        idx.days[day] = { records: [], labels: keep.labels || {}, events: keep.events || null, notesAt: keep.notesAt || null };
        for (const s of summaries[day]) putSummary_(idx, day, s);
        if (!idx.days[day].records.length) delete idx.days[day];
      }
    });
  } finally {
    lock.releaseLock();
  }
  console.log('完了: 変換 ' + made + ' 件・失敗 ' + failed + ' 件');
  schedulePublish_();
}

if (typeof module !== 'undefined') module.exports = { buildReplayRecord_, parseCsvRows_, isoSec_, nameFromFile_, replaySummary_ };
