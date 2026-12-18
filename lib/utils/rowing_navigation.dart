/// 方位をGoogle Mapsの0〜360度の範囲へ正規化する。
double normalizeBearing(double heading) {
  final safeHeading = heading.isFinite ? heading : 0.0;
  return safeHeading % 360;
}

/// ローイングのナビ画面で、艇の実際の進行方向を画面下へ向けるための
/// カメラ方位を返す。
///
/// Google Mapsではカメラの方位が画面上方向になるため、進行方位を180度
/// 回転させる。自艇マーカーは実際の進行方位を使うので、画面上では下向きになる。
double rowingMapBearing(double travelHeading) {
  final safeHeading = travelHeading.isFinite ? travelHeading : 0.0;
  return (safeHeading + 180) % 360;
}

const _livePaceLimit = 600;

/// 航行計器と同じく秒未満を切り捨てる。停止・漂流・欠測は0で表す。
int livePaceSeconds(double? metersPerSecond) {
  if (metersPerSecond == null ||
      !metersPerSecond.isFinite ||
      metersPerSecond <= 0) {
    return 0;
  }
  final seconds = 500 / metersPerSecond;
  return seconds < _livePaceLimit + 1 ? seconds.truncate() : 0;
}

/// 計器の数字部分。10分を超えるペースは表示しない。
String livePaceClock(int seconds) {
  if (seconds <= 0 || seconds > _livePaceLimit) return '--:--';
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

String livePaceLabel(double? metersPerSecond) =>
    '${livePaceClock(livePaceSeconds(metersPerSecond))} /500m';
