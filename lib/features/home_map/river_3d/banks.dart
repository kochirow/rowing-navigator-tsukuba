import 'dart:math' as math;
import 'dart:ui';

import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import '../../../models/static_obstacle_model.dart';
import '../../../utils/geo_math.dart';
import '../../../utils/heading.dart';
import 'camera.dart';

const bankTopMeters = 2.6;

/// 校正済みの岸線をつないで護岸を描く。高さと法面の幅は表示用の寸法（m）。
/// 湖のように岸線が途切れる場所は、登録された区間だけを描画する。
void drawRiverBanks(
    Canvas canvas, RiverCamera camera, Iterable<StaticObstacle> nearby,
    {Rect? landExtent}) {
  final edges = <(LatLng, LatLng)>[];
  final normals = <LatLng, Offset>{};
  for (final obstacle in nearby) {
    final edge = obstacle.shoreline;
    if (edge == null || edge.$1 == edge.$2) continue;
    if (camera.depth(edge.$1) < -200 && camera.depth(edge.$2) < -200) continue;
    // 基準線の進行方向に対して右側が陸。共有点では両側の法線を平均する。
    final bearing = degreesToRadians(getHeading(edge.$1, edge.$2));
    final normal = Offset(math.cos(bearing), -math.sin(bearing));
    for (final p in [edge.$1, edge.$2]) {
      normals[p] = (normals[p] ?? Offset.zero) + normal;
    }
    edges.add(edge);
  }
  if (edges.isEmpty) return;

  double depth((LatLng, LatLng) e) => camera.depth(e.$1) + camera.depth(e.$2);
  edges.sort((a, b) => depth(b).compareTo(depth(a)));
  final crossSections = <LatLng, List<LatLng>>{};
  for (final MapEntry(key: p, value: n) in normals.entries) {
    final bearing = radiansToDegrees(math.atan2(n.dx, n.dy));
    crossSections[p] = [
      for (final (offset, _, _) in _profile)
        offset == 0 ? p : computeOffset(p, offset, bearing),
    ];
  }

  final top = Offset(0, camera.horizonY);
  final bottom = Offset(0, camera.size.height * .60);
  final bounds = Offset.zero & camera.size;
  canvas.save();
  canvas.clipRect(bounds);
  for (var i = 0; i < _profile.length - 1; i++) {
    final (_, h, color) = _profile[i];
    final nextHeight = _profile[i + 1].$2;
    final paint = Paint()
      ..shader = Gradient.linear(top, bottom, [
        const Color(0xffdce8e8),
        Color.lerp(const Color(0xffdce8e8), color, .78)!,
        color,
      ], [
        0,
        .46,
        1
      ]);
    final strip = Path();
    for (final (a, b) in edges) {
      final u = crossSections[a]!, v = crossSections[b]!;
      // 地形の収録範囲外まで伸びる護岸には従来の草地を補う。
      if (i == 0 &&
          landExtent != null &&
          landExtent.contains(Offset(u.first.longitude, u.first.latitude)) &&
          landExtent.contains(Offset(v.first.longitude, v.first.latitude))) {
        continue;
      }
      final face = _projectFace(camera, [
        (u[i], h),
        (v[i], h),
        (v[i + 1], nextHeight),
        (u[i + 1], nextHeight)
      ]);
      if (face.length >= 3) strip.addPolygon(face, true);
    }
    canvas.drawPath(strip, paint);
  }
  canvas.restore();
}

// 奥の草地から斜面、天端、壁面、水際へ。各色はこの頂点から次までの面に使う。
const _profile = <(double, double, Color)>[
  (180, bankTopMeters, Color(0xffdcd6bd)),
  (11, bankTopMeters, Color(0xffbfb396)),
  (4, 1.4, Color(0xffded3b5)),
  (1.2, 1.4, Color(0xfff9f7ec)),
  (0, 1.4, Color(0xffb6c4c1)),
  (0, 1.16, Color(0xffede9dd)),
  (0, .20, Color(0xff768d95)),
  (0, 0, Color(0xff516d78)),
  (-.32, 0, Color(0x00000000)),
];

/// 視点の手前まで延びる長い区間を切る。高さ2.6mの頂点でも投影可能な奥行きを残す。
List<Offset> _projectFace(RiverCamera camera, List<(LatLng, double)> face) {
  const near = 3.0;
  final points = <Offset>[];
  void append(LatLng p, double h) {
    final xy = camera.project(p, h);
    if (xy != null && xy.isFinite) points.add(xy);
  }

  var (a, ha) = face.last;
  var da = camera.depth(a);
  for (final (b, hb) in face) {
    final db = camera.depth(b);
    if ((da < near) != (db < near)) {
      final t = (near - da) / (db - da);
      append(
          LatLng(a.latitude + (b.latitude - a.latitude) * t,
              a.longitude + (b.longitude - a.longitude) * t),
          ha + (hb - ha) * t);
    }
    if (db >= near) append(b, hb);
    a = b;
    ha = hb;
    da = db;
  }
  return points;
}
