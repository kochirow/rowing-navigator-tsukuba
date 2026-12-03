import 'package:google_maps_flutter/google_maps_flutter.dart';

/// 同梱プロファイルの「転回エリア」(艇が向きを変え・休む水面。2026-12-03 利用者決定)。
///
/// **危険区域ではない。StaticObstacleへ変換・空間索引への登録をしてはならない。**
/// 港の中([HarborArea])・桟橋エリア([MooringArea])と同じく、水上の場所の宣言である。
/// 中にいる間だけ:
///
/// - 休憩(分速100m未満)は、3秒の確定を待たずにすぐ音を止める。
/// - 徐行(分速150m未満)の間は、岸などの危険区域に鳴らさない。
/// - 岸は、到達が「艇種の停止時間＋1秒」以内のときだけ1回読み上げる。
/// - 他艇は、誤差の帯を除いても当たり、当たるまで5秒以内のときだけ鳴らす。
/// - 逆走注意は読み上げない。
///
/// 検知・表示・記録・位置共有は変えない。日常的に艇が混み、輪を描いて
/// 向きを変える場所なので、そこで鳴る警告は正常な運用で鳴る警告になる(原則4)。
class TurningArea {
  final String id;
  final String name;
  final List<LatLng> points;

  const TurningArea({
    required this.id,
    required this.name,
    required this.points,
  });

  factory TurningArea.fromJson(Map<String, dynamic> map) {
    final id = map['id'];
    final name = map['name'];
    final kind = map['kind'];
    final rawPoints = map['points'];
    if (id is! String ||
        id.isEmpty ||
        id.length > 128 ||
        name is! String ||
        kind != 'turningArea' ||
        rawPoints is! List ||
        rawPoints.length < 3 ||
        rawPoints.length > 1000) {
      throw const FormatException('Invalid turning area');
    }
    final points = <LatLng>[];
    for (final raw in rawPoints) {
      if (raw is! Map || raw['lat'] is! num || raw['lng'] is! num) {
        throw const FormatException('Invalid turning area point');
      }
      final lat = (raw['lat'] as num).toDouble();
      final lng = (raw['lng'] as num).toDouble();
      if (!lat.isFinite ||
          !lng.isFinite ||
          lat < -90 ||
          lat > 90 ||
          lng < -180 ||
          lng > 180) {
        throw const FormatException('Turning area point is out of range');
      }
      points.add(LatLng(lat, lng));
    }
    return TurningArea(id: id, name: name, points: List.unmodifiable(points));
  }
}
