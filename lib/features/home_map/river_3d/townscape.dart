import 'dart:math' as math;
import 'dart:ui';

import 'banks.dart' show bankTopMeters;
import 'buildings.dart';
import 'camera.dart';

double _haze(double meters) => math.min(.9, 1 - math.exp(-meters / 560));
Color _air(int rgb, double haze) =>
    Color.lerp(Color(rgb), const Color(0xffd8e5e6), haze)!;

// 遠景の単色シルエットは20 mごとの大気色を使い回す。
final _silhouettes =
    List.generate(66, (i) => _air(0xff91a5ae, _haze(i * 20.0)));

/// 建物の足元を標高に合わせ、近くの棟は壁と屋根、遠くの街区は薄い輪郭で表す。
void drawTownscape(Canvas canvas, RiverCamera camera, RiverBuildings buildings,
    {double Function(Offset center)? groundAt}) {
  final paint = Paint();
  final face = Path(), roof = Path(), trim = Path(), glass = Path();
  final light = camera.orient(.8, .6);
  final silhouette = 560 * math.min(1.0, camera.zoom / 1.35);

  void fill(List<Offset> points, Color color) {
    face
      ..reset()
      ..addPolygon(points, true);
    canvas.drawPath(face, paint..color = color);
  }

  for (final b in buildings.visible(camera)) {
    final center = b.center, u = b.along, v = b.across;
    final nearest = center.dy + u.dy.abs() + v.dy.abs();
    // 拡大時に手前の足元まで画面上端を越えた棟は、標高の参照も省く。
    if (camera.horizonY < 0 && camera.local(0, nearest, 0).dy < 0) continue;
    final ground = groundAt?.call(center) ?? bankTopMeters;
    if (!ground.isFinite || !camera.canProject(nearest, ground + b.height)) {
      continue;
    }
    Offset project(Offset p, double z) => camera.local(p.dx, p.dy, ground + z);
    if (b.distance > silhouette) {
      final top = project(center, b.height);
      final base = project(center, 0);
      final radius = u * u.dx.sign + v * v.dx.sign;
      final l = project(center - radius, 0);
      final r = project(center + radius, 0);
      final tone = math.min(b.distance ~/ 20, _silhouettes.length - 1);
      canvas.drawRect(Rect.fromLTRB(l.dx, top.dy, r.dx, base.dy),
          paint..color = _silhouettes[tone]);
      continue;
    }

    final haze = _haze(b.distance);
    Color air(int rgb) => _air(rgb, haze);
    final rings = b.rings;
    final exterior = rings?.first ??
        [center - u - v, center + u - v, center + u + v, center - u + v];
    final eaves = b.height - (b.pitched ? 1.7 : 0);
    final detailed = b.distance < 225;
    // 真上から見て幅の広い住宅には寄棟、細長いものには切妻を使う。
    late final hip = (exterior[2] - exterior[1]).distanceSquared >
        .56 * (exterior[1] - exterior[0]).distanceSquared;
    late final ridgeA = (exterior[0] + exterior[3]) / 2;
    late final ridgeB = (exterior[1] + exterior[2]) / 2;
    late final inset = hip ? (ridgeB - ridgeA) * .27 : Offset.zero;
    late final start = project(ridgeA + inset, b.height);
    late final end = project(ridgeB - inset, b.height);

    if (!b.pitched) {
      roof
        ..reset()
        ..fillType = PathFillType.evenOdd;
    }
    for (int k = 0; k < (rings?.length ?? 1); k++) {
      final corners = rings?[k] ?? exterior;
      final top = [for (final p in corners) project(p, eaves)];
      final low = [for (final p in corners) project(p, 0)];
      for (int i = 0; i < corners.length; i++) {
        final j = (i + 1) % corners.length;
        // 東北平面から艇の座標への変換で左右が反転する。手前を向く面だけを描く。
        if (!_facing(low[i], low[j], top[i])) continue;
        final d = corners[j] - corners[i];
        final width = d.distance;
        if (width == 0) continue;
        final exposure = (light.dy * d.dx - light.dx * d.dy) / width;
        final wall = switch (exposure) {
          > .707 => 0xfff9f8ef,
          > 0 => 0xffe0e6e1,
          > -.707 => 0xffccd7d9,
          _ => 0xffacbec8,
        };
        fill([
          low[i],
          low[j],
          top[j],
          if (b.pitched && !hip && i.isOdd) i == 1 ? end : start,
          top[i]
        ], air(wall));

        if (!detailed ||
            (low[j].dx - low[i].dx).abs() < 12 ||
            (top[i].dy - low[i].dy).abs() < 10) {
          continue;
        }
        _facade(trim, glass, low[i], low[j], top[i], top[j], width, eaves);
        canvas.drawPath(trim, paint..color = const Color(0x33426070));
        canvas.drawPath(
            glass, paint..color = air(exposure < 0 ? 0xff849da9 : 0xff98afba));
      }
      if (b.pitched) {
        void slope(Offset l, Offset r, Offset p, Offset q, int rgb) {
          if (_facing(l, r, p)) fill([l, r, p, q], air(rgb));
        }

        slope(top[0], top[1], end, start, 0xff758d9d);
        slope(top[2], top[3], start, end, 0xff9cb1bc);
        if (hip) {
          if (_facing(top[1], top[2], end)) {
            fill([top[1], top[2], end], air(0xff879faa));
          }
          if (_facing(top[3], top[0], start)) {
            fill([top[3], top[0], start], air(0xffbdc8cc));
          }
        }
      } else {
        roof.addPolygon(top, true);
      }
    }
    if (!b.pitched) {
      canvas.drawPath(roof, paint..color = air(0xffe7edeb));
    }
  }
}

bool _facing(Offset a, Offset b, Offset c) =>
    (b.dx - a.dx) * (c.dy - a.dy) < (b.dy - a.dy) * (c.dx - a.dx);

/// 壁の四隅を共有し、軒下・基礎と全階の窓を壁ごとに2回の描画にまとめる。
void _facade(Path trim, Path glass, Offset a, Offset b, Offset c, Offset d,
    double width, double height) {
  trim.reset();
  glass.reset();
  final floors = (height / 2.85).round().clamp(1, 5);
  final bays = (width / 3.6).round().clamp(1, 7);
  Offset left(double t) => a + (c - a) * t;
  Offset right(double t) => b + (d - b) * t;
  final band = .12 / floors;
  trim
    ..addPolygon([a, b, right(band), left(band)], true)
    ..addPolygon([left(1 - band), right(1 - band), d, c], true);
  for (int floor = 0; floor < floors; floor++) {
    final sill = (floor + .32) / floors;
    final head = (floor + .76) / floors;
    final lower = left(sill), upper = left(head);
    final step = (right(sill) - lower) / bays.toDouble();
    final topStep = (right(head) - upper) / bays.toDouble();
    for (int i = 0; i < bays; i++) {
      glass.addPolygon([
        lower + step * (i + .2),
        lower + step * (i + .8),
        upper + topStep * (i + .8),
        upper + topStep * (i + .2)
      ], true);
    }
  }
}
