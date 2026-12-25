import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'navigable_water.dart';

/// 航路中心線の頂点順に対する、レーンの規定進行方向。
enum LaneDirection { along, against }

/// 安全判定に使う、向きが検証済みの航路レーン。
///
/// [NavigableWater] は地図表示・作図検証用のまま残す。安全経路へ渡す
/// データは、この専用型で `kind` と `direction` を検証してから扱う。
class ChannelLane {
  final String id;
  final String name;
  final LaneDirection direction;
  final String? centerlineId;
  final List<LatLng> points;

  /// 一人称表示の往路・復路。桜川河口と霞ヶ浦で往路の [direction] が逆になる。
  final String? displayLeg;

  /// このレーンで逆走判定を出してよいか。
  ///
  /// 桜川・河口・霞ヶ浦ともにレーン内の逆走を判定する。
  /// 開水面ではレーンから外れる航跡も多い（設計原則 1.2b）。
  ///
  /// 2026-08-06 実機ログ: 霞ヶ浦で全5端末の航跡の 17〜44% が
  /// どちらのレーンにも入っていなかった。レーンを片側50m 広げても
  /// A は 28.8%、B は 19.1%、C は 22.0% が外に残る。
  /// 10% 未満にするには両レーンが重なるほど広げるしかなく、
  /// そこまで広げると「逆走」に意味が無くなる。
  ///
  /// 逆走判定そのものは正しく働いていた(同じ艇に載せた2台が同じ時刻に
  /// 同期して発火していた)。**ずれているのはレーンと実際の航跡である。**
  final bool reverseGuidanceEnabled;

  const ChannelLane({
    required this.id,
    required this.name,
    required this.direction,
    this.centerlineId,
    required this.points,
    this.displayLeg,
    this.reverseGuidanceEnabled = true,
  });

  factory ChannelLane.fromJson(Map<String, dynamic> map) {
    final id = map['id'];
    final name = map['name'];
    final kind = map['kind'];
    final rawDirection = map['direction'];
    final rawCenterlineId = map['centerlineId'];
    final rawReverseGuidance = map['reverseGuidance'];
    final rawPoints = map['points'];
    final direction = switch (rawDirection) {
      'along' => LaneDirection.along,
      'against' => LaneDirection.against,
      _ => null,
    };
    if (id is! String ||
        id.isEmpty ||
        id.length > 128 ||
        name is! String ||
        kind != 'lane' ||
        direction == null ||
        (rawCenterlineId != null &&
            (rawCenterlineId is! String ||
                rawCenterlineId.isEmpty ||
                rawCenterlineId.length > 128)) ||
        rawPoints is! List ||
        rawPoints.length < 3 ||
        rawPoints.length > 1000) {
      throw const FormatException('Invalid channel lane');
    }

    final points = <LatLng>[];
    for (final raw in rawPoints) {
      if (raw is! Map || raw['lat'] is! num || raw['lng'] is! num) {
        throw const FormatException('Invalid channel lane point');
      }
      final lat = (raw['lat'] as num).toDouble();
      final lng = (raw['lng'] as num).toDouble();
      if (!lat.isFinite ||
          !lng.isFinite ||
          lat < -90 ||
          lat > 90 ||
          lng < -180 ||
          lng > 180) {
        throw const FormatException('Channel lane point is out of range');
      }
      points.add(LatLng(lat, lng));
    }

    return ChannelLane(
      id: id,
      name: name,
      direction: direction,
      centerlineId: rawCenterlineId as String?,
      points: List.unmodifiable(points),
      displayLeg: NavigableWater.parseLeg(map['leg']),
      // 未指定は従来どおり有効。
      reverseGuidanceEnabled:
          rawReverseGuidance is bool ? rawReverseGuidance : true,
    );
  }
}
