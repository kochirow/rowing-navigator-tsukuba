// # 練習の振り返り(Webページ)の設定値
//
// 自動回収したログ(Google ドライブ)から、その日の全艇の動き・競技の数字・
// 安全の出来事を見るページ。ページは Firebase Hosting(review_web/)、データは
// ログの受け口と同じ Apps Script(tool/gas/log_upload/Replay.gs)が渡す。
// 表示だけで、安全経路(判定・提示)には何も戻さない。

/// メニューの「部内全員の記録」で開くページ(練習の振り返り)。
///
/// 前提: 誰が開いても見られる(2026-12-05 利用者決定「誰でもアクセスできていい情報」)。
/// そのためアプリはログインの情報を渡さず、URL を開くだけにする。部外に公開するときに対策を入れる。
/// ページを直すたびのアプリの配布は要らない(Hosting へ置き直すだけ)。
const String practiceReviewUrl = 'https://rowing-navigator-tsukuba.web.app/';

/// その日の全艇の動きのページ。練習記録の詳細の「部内全員」から開く。
/// 日付は端末の時刻の日(ページの日付も日本時間の日で分けている)。
Uri practiceReviewDayUri(DateTime day) {
  String two(int v) => v.toString().padLeft(2, '0');
  final d = day.toLocal();
  return Uri.parse(
      '$practiceReviewUrl#/day/${d.year}-${two(d.month)}-${two(d.day)}');
}
