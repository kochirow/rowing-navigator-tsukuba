import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import '../../../models/static_obstacle_model.dart';
import '../../../utils/geo_math.dart';
import '../../../utils/heading.dart';
import 'camera.dart';

const bankTopMeters = 2.6;
typedef _Edge = (LatLng, LatLng);

/// 校正済みの岸線から法面の断面を作る。測位で候補が変わるか、端点が動いた時だけ再計算する。
class _Banks {
  _Banks(this.edges) {
    final normals = <LatLng, Offset>{};
    final sections = <LatLng, List<LatLng>>{};
    for (final (a, b) in edges) {
      // 基準線の進行方向に対して右側が陸。共有点では両側の法線を平均する。
      final bearing = degreesToRadians(getHeading(a, b));
      final normal = Offset(math.cos(bearing), -math.sin(bearing));
      normals[a] = (normals[a] ?? Offset.zero) + normal;
      normals[b] = (normals[b] ?? Offset.zero) + normal;
    }
    for (final MapEntry(key: p, value: n) in normals.entries) {
      final bearing = radiansToDegrees(math.atan2(n.dx, n.dy));
      sections[p] = [
        for (final (offset, _, _) in _profile)
          offset == 0 ? p : computeOffset(p, offset, bearing),
      ];
    }
    for (final (a, b) in edges) {
      // 経緯度の両方向に赤道での上限を使い、湾曲部の端まで外接円に含める。
      final dx = b.longitude - a.longitude, dy = b.latitude - a.latitude;
      segments.add((
        u: sections[a]!,
        v: sections[b]!,
        center: LatLng(
            (a.latitude + b.latitude) / 2, (a.longitude + b.longitude) / 2),
        radius: 56000 * math.sqrt(dx * dx + dy * dy),
      ));
    }
  }

  final List<_Edge> edges;
  final segments =
      <({List<LatLng> u, List<LatLng> v, LatLng center, double radius})>[];
  static _Banks _last = _Banks(const []);

  static _Banks forEdges(List<_Edge> edges) {
    if (!listEquals(edges, _last.edges)) _last = _Banks(edges);
    return _last;
  }
}

/// 高さと法面の幅は表示用の寸法（m）。登録のない場所は地理院の護岸面で補う。
void drawRiverBanks(
    Canvas canvas, RiverCamera camera, Iterable<StaticObstacle> nearby,
    {Rect? landExtent}) {
  final banks = _Banks.forEdges([
    for (final area in nearby)
      if (area.shoreline case final edge? when edge.$1 != edge.$2) edge,
  ]);
  if (banks.edges.isEmpty) return;

  final strips = List<Path?>.filled(_profile.length - 1, null);
  // 壁の高さが約1画素になる距離から、斜面と壁面の2面にまとめる。
  final distant = camera.size.shortestSide * camera.zoom * 1.75;
  for (final (:u, :v, :center, :radius) in banks.segments) {
    // 地形の収録範囲外まで伸びる護岸には従来の草地を補う。
    final field = landExtent == null ||
        !landExtent.contains(Offset(u.first.longitude, u.first.latitude)) ||
        !landExtent.contains(Offset(v.first.longitude, v.first.latitude));
    final span = field ? _profile.first.$1 : _profile[1].$1;
    if (!camera.inFrustum(camera.relative(center), radius + span)) continue;
    final nearDepth = camera.depth(center) - radius;
    final indices = nearDepth > distant ? _far : _near;
    Offset? lastU, lastV;
    for (var k = field ? 0 : 1; k < indices.length - 1; k++) {
      final i = indices[k], j = indices[k + 1];
      final h = _profile[i].$2, nextHeight = _profile[j].$2;
      final path = strips[i] ??= Path();
      if (nearDepth > span + bankTopMeters + 3) {
        // 全頂点がカメラより奥なら、面ごとのクリッピングを省ける。
        final p = lastU ?? camera.project(u[i], h);
        final q = lastV ?? camera.project(v[i], h);
        final r = lastV = camera.project(v[j], nextHeight);
        final s = lastU = camera.project(u[j], nextHeight);
        if (p == null || q == null || r == null || s == null) continue;
        path
          ..moveTo(p.dx, p.dy)
          ..lineTo(q.dx, q.dy)
          ..lineTo(r.dx, r.dy)
          ..lineTo(s.dx, s.dy)
          ..close();
      } else {
        final face = _projectFace(camera,
            [(u[i], h), (v[i], h), (v[j], nextHeight), (u[j], nextHeight)]);
        if (face.length >= 3) path.addPolygon(face, true);
      }
    }
  }

  final top = Offset(0, camera.horizonY);
  final bottom = Offset(0, camera.size.height * .60);
  canvas.save();
  canvas.clipRect(Offset.zero & camera.size);
  final paint = Paint();
  for (var i = 0; i < strips.length; i++) {
    final path = strips[i];
    if (path == null) continue;
    final color = _profile[i].$3;
    paint.shader = Gradient.linear(top, bottom, [
      const Color(0xffdce8e8),
      Color.lerp(const Color(0xffdce8e8), color, .78)!,
      color,
    ], const [
      0,
      .46,
      1
    ]);
    canvas.drawPath(path, paint);
  }
  canvas.restore();
}

// 奥の草地から斜面、天端、壁面、水際へ。各色はこの頂点から次までの面に使う。
const _near = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
const _far = [0, 1, 8, 12];
const _profile = <(double, double, Color)>[
  (180, bankTopMeters, Color(0xffc4ccab)),
  (11, bankTopMeters, Color(0xffb2c3a1)),
  (9.6, 2.52, Color(0xffe4e4d9)),
  (7.25, 2.5, Color(0xff98b198)),
  (4, 1.4, Color(0xffa9bfa1)),
  (2.7, 1.4, Color(0xffc1cbb1)),
  (1.2, 1.4, Color(0xffebece3)),
  (.25, 1.4, Color(0xfffcfcf5)),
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
