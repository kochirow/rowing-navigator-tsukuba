/**
 * 練習の振り返りのデータを、Firebase Hosting のデータ用サイト(rn-review-data.web.app)へ
 * 静的なファイルとして配る(2026-12-08 利用者決定 案B)。
 *
 * 開くたびに Apps Script がドライブを読むと、1日分に7〜12秒かかっていた(起動に約1.5秒、
 * ファイル1つに1〜1.5秒)。Hosting の CDN から読めば1秒以内になる。
 *
 *   https://rn-review-data.web.app/index.json        日付ごとの記録の一覧(全期間)
 *   https://rn-review-data.web.app/days/<日付>.json  その日の全記録と判定(直近の日だけ)
 *
 * 置くのは直近 HOT_DAYS 日の分だけにする。それより古い日、合計が HOT_BYTES を超えた分は
 * 古い日から外し、ページは今までどおり Apps Script(?a=day)からドライブを読む。
 * ドライブの ZIP と replay.json は消さない。
 *
 * 無料枠(Spark):Hosting の保存 10GB、転送 360MB/日。超えてもサイトが止まるだけで課金はない。
 * 1日分は圧縮後 0.1〜0.6MB。1年分でも 100MB 前後の見込み。古い版は RETAINED_RELEASES 個だけ残す。
 *
 * 配るのは、ZIP の受け取り・判定の保存の1分後(まとめて1回)。手で配り直すときは
 * エディタから publishReviewData() を実行する。最初に一度 setupReviewHosting() を実行する。
 */

const REVIEW_SITE = 'rn-review-data';
// 直近この日数の分を Hosting に置く(2026-12-08 利用者「直近半年か1年くらい」)。
const HOT_DAYS = 365;
// Hosting に置く分の合計(圧縮後)の上限。無料の保存枠 10GB に対し、残す版の数を掛けても収まる大きさ。
const HOT_BYTES = 1.5 * 1024 * 1024 * 1024;
// 残す版の数。古い版のファイルも保存枠に数えられるため、少なくしておく。
const RETAINED_RELEASES = 3;
const PUBLISH_HANDLER = 'publishReviewData';
const PUBLISH_BUDGET_MS = 4 * 60 * 1000;
const PUBLISH_DELAY_MS = 60 * 1000;
const HOSTING_MANIFEST_NAME = 'hosting_manifest.json';
const HOSTING_API = 'https://firebasehosting.googleapis.com/v1beta1/';
// データ用サイトの全ファイルに付ける見出し。ページ(rowing-navigator-tsukuba.web.app)から読めるようにし、
// 検索には出さない。no-cache でも CDN は配り直し(リリース)まで端で返すので速い。
const REVIEW_SITE_CONFIG = {
  headers: [{ glob: '**', headers: { 'Access-Control-Allow-Origin': '*', 'Cache-Control': 'no-cache', 'X-Robots-Tag': 'noindex, nofollow' } }],
};

// ───────── Apps Script に依存しない部分(node でも試せる) ─────────

/**
 * Hosting に置く日を選ぶ。新しい日から順に、HOT_DAYS 日以内で、合計が上限を超えない分。
 * days: [{date, size}](size は圧縮後のバイト数。分からなければ 0)
 */
function chooseHotDays_(days, today, hotDays, hotBytes) {
  const limit = new Date(today.getTime() - hotDays * 86400000).toISOString().substring(0, 10);
  const out = [];
  let total = 0;
  for (const d of [...days].sort((a, b) => (a.date < b.date ? 1 : -1))) {
    if (d.date < limit) break;
    if (total + (d.size || 0) > hotBytes) break;
    total += d.size || 0;
    out.push(d.date);
  }
  return out;
}

/**
 * Hosting の REST API で、files の内容を新しい版として公開する。
 * files: { '/path': { hash, bytes? } }(hash は gzip した中身の SHA-256。bytes は gzip 済み)
 * io.call(method, path, body) → JSON、io.upload(url, bytes)、
 * io.regen(path) → {hash, bytes}(Hosting が中身を求めたのに bytes を持っていないとき作り直す)
 */
function hostingDeploy_(io, site, files, config) {
  const version = io.call('POST', 'sites/' + site + '/versions', { config });
  const paths = Object.keys(files);
  const populate = list => {
    const required = new Set();
    let uploadUrl = null;
    for (let i = 0; i < list.length; i += 1000) {
      const map = {};
      for (const p of list.slice(i, i + 1000)) map[p] = files[p].hash;
      const r = io.call('POST', version.name + ':populateFiles', { files: map });
      uploadUrl = r.uploadUrl || uploadUrl;
      for (const h of r.uploadRequiredHashes || []) required.add(h);
    }
    return { required, uploadUrl };
  };
  let { required, uploadUrl } = populate(paths);
  const regenerated = [];
  for (const hash of required) {
    const p = paths.find(x => files[x].hash === hash);
    let f = files[p];
    if (!f.bytes) {
      f = files[p] = io.regen(p);
      if (f.hash !== hash) { regenerated.push(p); continue; }
    }
    io.upload(uploadUrl + '/' + hash, f.bytes);
  }
  if (regenerated.length) {
    // 作り直した中身の hash が前と違うときは、その分だけ登録し直して送る。
    ({ required, uploadUrl } = populate(regenerated));
    for (const hash of required) {
      const p = regenerated.find(x => files[x].hash === hash);
      io.upload(uploadUrl + '/' + hash, files[p].bytes);
    }
  }
  io.call('PATCH', version.name + '?update_mask=status', { status: 'FINALIZED' });
  io.call('POST', 'sites/' + site + '/releases?versionName=' + encodeURIComponent(version.name), null);
  return { version: version.name, uploaded: required.size, files: paths.length };
}

// ───────── Apps Script ─────────

function gzipJson_(value) {
  const bytes = Utilities.gzip(Utilities.newBlob(JSON.stringify(value), 'application/json')).getBytes();
  const hash = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, bytes)
      .map(b => ((b + 256) % 256).toString(16).padStart(2, '0')).join('');
  return { hash, bytes, size: bytes.length };
}

/** いまの認可で得られる権限(スコープ)の一覧。トークンそのものはログに出さない。 */
function grantedScopes_(token) {
  try {
    const r = UrlFetchApp.fetch('https://oauth2.googleapis.com/tokeninfo', { method: 'post', payload: { access_token: token }, muteHttpExceptions: true });
    return (JSON.parse(r.getContentText()).scope || '').split(' ').filter(x => x);
  } catch (e) {
    return ['(確認できませんでした: ' + e.message + ')'];
  }
}

/** エディタから実行すると、Hosting に必要な権限が付いているかをログに出す。 */
function checkReviewHostingAuth() {
  const scopes = grantedScopes_(ScriptApp.getOAuthToken());
  console.log('付いている権限:\n' + scopes.join('\n'));
  const ok = scopes.some(x => /\/auth\/(cloud-platform|firebase)$/.test(x));
  console.log(ok ? 'Hosting に必要な権限は付いています。' : 'Hosting に必要な権限(cloud-platform か firebase)がありません。appsscript.json を保存し直して、もう一度実行して許可してください。');
}

function hostingIo_() {
  const token = ScriptApp.getOAuthToken();
  const headers = {
    Authorization: 'Bearer ' + token,
    // API の利用を Firebase のプロジェクトに付ける(Apps Script の既定のプロジェクトでは
    // Hosting の API が有効になっていないため)。
    'X-Goog-User-Project': prop_('FIREBASE_PROJECT_ID') || DEFAULT_PROJECT_ID,
  };
  const check = (r, what) => {
    const code = r.getResponseCode();
    if (code >= 300) {
      const text = r.getContentText();
      // 権限が足りないときは、実際に付いている権限を添える(どこで落ちたかを見分けるため)。
      const scopes = /ACCESS_TOKEN_SCOPE_INSUFFICIENT/.test(text) ? '\n付いている権限: ' + grantedScopes_(token).join(' ') : '';
      throw fail_('hosting_' + code, what + ' ' + text.substring(0, 300) + scopes);
    }
    return r.getContentText();
  };
  return {
    call(method, path, body) {
      const opt = { method: method.toLowerCase(), headers, muteHttpExceptions: true };
      if (body) { opt.contentType = 'application/json'; opt.payload = JSON.stringify(body); }
      const text = check(UrlFetchApp.fetch(HOSTING_API + path, opt), method + ' ' + path);
      return text ? JSON.parse(text) : {};
    },
    upload(url, bytes) {
      check(UrlFetchApp.fetch(url, { method: 'post', headers, contentType: 'application/octet-stream', payload: bytes, muteHttpExceptions: true }), 'upload');
    },
  };
}

/**
 * その日のデータ(全記録と判定)と、変わったかを見分ける印。
 * 印は索引だけから作る(replay.json は作り直すたびに別のファイルになり、判定を保存すると
 * notesAt が変わる)。変わっていない日はドライブを読まない。
 */
function dayBundleSource_(date, day, summaries) {
  const sig = summaries.map(s => s.file).sort().join(',') + '|' + (day.notesAt || '');
  const load = () => {
    const records = [];
    for (const s of summaries) {
      try { records.push(JSON.parse(DriveApp.getFileById(s.file).getBlob().getDataAsString('UTF-8'))); }
      catch (e) { console.warn('replay_read_failed ' + date + ' ' + s.file + ': ' + e.message); }
    }
    const folder = childFolder_(rootFolder_(), date);
    const notes = (readJsonFile_(folder, ANNOTATIONS_NAME).data || { events: {} }).events;
    return { v: 1, date, records, notes };
  };
  return { sig, load };
}

/**
 * データ用サイトを配り直す。変わった日だけドライブから読み直す。
 * 時間が足りなければ、読み終えた分だけ配って1分後に続きをする。
 */
function publishReviewData() {
  for (const t of ScriptApp.getProjectTriggers()) if (t.getHandlerFunction() === PUBLISH_HANDLER) ScriptApp.deleteTrigger(t);
  const props = PropertiesService.getScriptProperties();
  const running = Number(props.getProperty('REVIEW_PUBLISH_RUNNING_UNTIL') || 0);
  if (running > Date.now()) { schedulePublish_(); return; }
  props.setProperty('REVIEW_PUBLISH_RUNNING_UNTIL', String(Date.now() + 6 * 60 * 1000));
  const started = Date.now();
  try {
    const root = rootFolder_();
    const cur = readJsonFile_(root, HOSTING_MANIFEST_NAME);
    const man = cur.data && cur.data.v === 1 ? cur.data : { v: 1, days: {} };
    const idx = readJsonFile_(root, REPLAY_INDEX_NAME).data || { days: {} };
    const teams = viewTeams_();
    const visible = date => (idx.days[date].records || []).filter(r => visible_(r, teams));
    const dates = Object.keys(idx.days).filter(d => visible(d).length);
    const hot = new Set(chooseHotDays_(dates.map(date => ({ date, size: (man.days[date] || {}).size || 0 })), new Date(), HOT_DAYS, HOT_BYTES));
    const files = {};
    const fresh = {};
    let left = false, built = 0;
    for (const date of dates.filter(d => hot.has(d)).sort().reverse()) {
      const src = dayBundleSource_(date, idx.days[date], visible(date));
      const old = man.days[date];
      if (old && old.sig === src.sig) {
        files['/days/' + date + '.json'] = { hash: old.hash, date, load: src.load };
        fresh[date] = old;
        continue;
      }
      if (Date.now() - started > PUBLISH_BUDGET_MS) { left = true; if (old) { files['/days/' + date + '.json'] = { hash: old.hash, date, load: src.load }; fresh[date] = old; } continue; }
      const g = gzipJson_(src.load());
      files['/days/' + date + '.json'] = { hash: g.hash, bytes: g.bytes, date, load: src.load };
      fresh[date] = { sig: src.sig, hash: g.hash, size: g.size };
      built++;
    }
    const list = replayDays_();
    for (const d of list.days) d.hot = !!fresh[d.date];
    list.publishedAt = new Date().toISOString();
    const ig = gzipJson_(list);
    files['/index.json'] = { hash: ig.hash, bytes: ig.bytes };
    const io = hostingIo_();
    io.regen = path => { const f = files[path]; const g = gzipJson_(f.load()); fresh[f.date].hash = g.hash; fresh[f.date].size = g.size; return { hash: g.hash, bytes: g.bytes }; };
    const result = hostingDeploy_(io, REVIEW_SITE, files, REVIEW_SITE_CONFIG);
    man.days = fresh;
    man.publishedAt = list.publishedAt;
    writeJsonFile_(root, HOSTING_MANIFEST_NAME, man, cur.file);
    console.log('公開: ' + Object.keys(fresh).length + ' 日分(作り直し ' + built + ' 日・送信 ' + result.uploaded + ' ファイル)' + (left ? '。続きを1分後に実行します' : ''));
    if (left) schedulePublish_();
  } finally {
    props.deleteProperty('REVIEW_PUBLISH_RUNNING_UNTIL');
  }
}

/** 1分後に配り直す(すでに予定があれば何もしない。続けて届いたログをまとめて1回で配る)。 */
function schedulePublish_() {
  try {
    if (!prop_('REVIEW_HOSTING_READY')) return;
    if (ScriptApp.getProjectTriggers().some(t => t.getHandlerFunction() === PUBLISH_HANDLER)) return;
    ScriptApp.newTrigger(PUBLISH_HANDLER).timeBased().after(PUBLISH_DELAY_MS).create();
  } catch (error) {
    console.warn('publish_schedule_failed: ' + (error && error.message ? error.message : error));
  }
}

/** エディタから一度だけ実行する。古い版を残す数を決め、最初の公開をする。 */
function setupReviewHosting() {
  const io = hostingIo_();
  io.call('PATCH', 'sites/' + REVIEW_SITE + '/channels/live?updateMask=retainedReleaseCount', { retainedReleaseCount: RETAINED_RELEASES });
  console.log('残す版の数: ' + RETAINED_RELEASES);
  PropertiesService.getScriptProperties().setProperty('REVIEW_HOSTING_READY', '1');
  publishReviewData();
}

if (typeof module !== 'undefined') module.exports = { chooseHotDays_, hostingDeploy_ };
