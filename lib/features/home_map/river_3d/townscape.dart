import 'dart:math' as math;
import 'dart:ui';

import 'banks.dart' show bankTopMeters;
import 'buildings.dart';
import 'camera.dart';

/// 岸の天端を基準に、近くの棟は壁と屋根、遠くの街区は薄い輪郭で表す。
void drawTownscape(
    Canvas canvas, RiverCamera camera, RiverBuildings buildings) {
  const ground = bankTopMeters;
  final paint = Paint();
  final path = Path();
  final roofPath = Path();
  final shadowPath = Path();
  void face(List<Offset> points, Color color) {
    path
      ..reset()
      ..addPolygon(points, true);
    canvas.drawPath(path, paint..color = color);
  }

  final silhouette = 560 * math.min(1.0, camera.zoom / 1.35);
  for (final b in buildings.visible(camera)) {
    final center = b.center, u = b.along, v = b.across;
    Offset project(Offset p, double z) => camera.local(p.dx, p.dy, ground + z);
    final haze = (1 - math.exp(-b.distance / 560)).clamp(0.0, .9);
    Color air(int rgb) =>
        Color.lerp(Color(rgb), const Color(0xffd8e5e6), haze)!;

    if (b.distance > silhouette) {
      final roof = project(center, b.height);
      final base = project(center, -ground);
      final l = project(center - u * u.dx.sign - v * v.dx.sign, 0);
      final r = project(center + u * u.dx.sign + v * v.dx.sign, 0);
      canvas.drawRect(Rect.fromLTRB(l.dx, roof.dy, r.dx, base.dy),
          paint..color = air(0xff859ca3));
      continue;
    }
    final pitched = b.pitched;
    final eaves = b.height - (pitched ? 1.7 : 0);
    final rings = b.rings;
    final exterior = rings?.first ??
        [center - u - v, center + u - v, center + u + v, center - u + v];
    final wall = air(0xfff8f6ed), shade = air(0xffb1c0c5);
    if (b.distance < 230) {
      shadowPath
        ..reset()
        ..fillType = PathFillType.evenOdd;
      for (int k = 0; k < (rings?.length ?? 1); k++) {
        shadowPath.addPolygon([
          for (final p in rings?[k] ?? exterior)
            project(p + const Offset(2, -1), 0)
        ], true);
      }
      canvas.drawPath(shadowPath, paint..color = const Color(0x25506763));
    }
    if (!pitched) {
      roofPath
        ..reset()
        ..fillType = PathFillType.evenOdd;
    }
    for (int k = 0; k < (rings?.length ?? 1); k++) {
      final corners = rings?[k] ?? exterior;
      final top = [for (final p in corners) project(p, eaves)];
      final low = [for (final p in corners) project(p, 0)];
      late final left = project((corners[0] + corners[3]) / 2, b.height);
      late final right = project((corners[1] + corners[2]) / 2, b.height);
      for (int i = 0; i < corners.length; i++) {
        final j = (i + 1) % corners.length;
        final edge = low[j] - low[i], rise = top[i] - low[i];
        if (edge.dx * rise.dy <= edge.dy * rise.dx) continue;
        final d = corners[j] - corners[i];
        final lit = rings == null ? i.isEven : d.dx.abs() > d.dy.abs();
        final color = lit ? wall : shade;
        face([
          low[i],
          low[j],
          top[j],
          if (pitched && i.isOdd) i == 1 ? right : left,
          top[i]
        ], color);
        if (edge.dx.abs() > 22 && rise.dy.abs() > 12) {
          Offset pane(double t, double z) =>
              project(Offset.lerp(corners[i], corners[j], t)!, eaves * z);
          final glass = air(0xff91a8b2);
          for (final start in const [.14, .55]) {
            face([
              pane(start, .51),
              pane(start + .30, .51),
              pane(start + .30, .74),
              pane(start, .74)
            ], glass);
          }
        }
      }
      if (pitched) {
        // 棟線は輪郭の長辺に沿わせ、奥の屋根面から塗る。
        void roofA() => face([top[0], top[1], right, left], air(0xff7c919c));
        void roofB() => face([left, right, top[2], top[3]], air(0xffadbdc2));
        if (corners[3].dy + corners[2].dy > corners[0].dy + corners[1].dy) {
          roofA();
          roofB();
        } else {
          roofB();
          roofA();
        }
      } else {
        roofPath.addPolygon(top, true);
      }
    }
    if (!pitched) {
      canvas.drawPath(roofPath, paint..color = air(0xffe2e8e7));
    }
  }
}
