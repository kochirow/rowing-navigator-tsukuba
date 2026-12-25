import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../theme/map_layer_spec.dart';

/// 朝の通常地図。橋や岸沿いの道を目印に残し、陸を明るくする。
/// 水面は既存の航行地図と同色にし、他艇・危険区域との明度差を保つ。
const firstPersonMapStyle = '''
[
  {"elementType":"geometry","stylers":[{"color":"#c6cba9"}]},
  {"elementType":"labels","stylers":[{"visibility":"off"}]},
  {"featureType":"administrative","stylers":[{"visibility":"off"}]},
  {"featureType":"poi","stylers":[{"visibility":"off"}]},
  {"featureType":"transit","stylers":[{"visibility":"off"}]},
  {"featureType":"landscape.man_made","elementType":"geometry.fill","stylers":[{"color":"#e5e8e5"}]},
  {"featureType":"landscape.man_made","elementType":"geometry.stroke","stylers":[{"color":"#aebcbd"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#fff3dc"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#17405a"}]}
]
''';

/// 現在のレーンから求めた経路だけを描く。測位ごとに同じ ID で差し替える。
Set<Polyline> firstPersonRouteLines(List<LatLng> route) {
  if (route.length < 2 ||
      route.any((p) => !p.latitude.isFinite || !p.longitude.isFinite)) {
    return const {};
  }
  final points = List<LatLng>.unmodifiable(route);
  return {
    // 既定の倍率で片側レーンの一部に収め、白い予測線と重なっても縁を残す。
    Polyline(
      polylineId: const PolylineId('first_person_route_band'),
      points: points,
      color: const Color(0x5000E5EB),
      width: 16,
      zIndex: firstPersonRouteZIndex - 1,
      jointType: JointType.round,
    ),
    Polyline(
      polylineId: const PolylineId('first_person_route'),
      points: points,
      color: const Color(0xE020E7EF),
      width: 3,
      zIndex: firstPersonRouteZIndex,
      jointType: JointType.round,
    ),
  };
}
