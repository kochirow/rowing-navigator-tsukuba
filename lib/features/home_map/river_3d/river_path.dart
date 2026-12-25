import 'dart:math' as math;
import 'dart:ui';

import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'camera.dart';

/// 水面の線分をカメラ手前の平面で切る。視点の後ろへ回った端点を反転させない。
Path riverPath(RiverCamera camera, List<LatLng> points,
    {bool closed = false, bool gapAtMidpoint = false, double clipMargin = 10}) {
  final path = Path();
  Offset? pen;
  _project(camera, points, closed, clipMargin, (from, to, entire) {
    final previous = pen;
    if (previous == null || (previous - from).distanceSquared > .01) {
      path.moveTo(from.dx, from.dy);
    }
    // 到達域の頂点を残し、画面内に両端が見える長い辺だけ中央を切る。
    if (gapAtMidpoint && entire && (to - from).distanceSquared >= 16 * 16) {
      final middle = (from + to) * .5;
      final halfGap = (to - from) * (3 / (to - from).distance);
      path.lineTo(middle.dx - halfGap.dx, middle.dy - halfGap.dy);
      path.moveTo(middle.dx + halfGap.dx, middle.dy + halfGap.dy);
    }
    path.lineTo(to.dx, to.dy);
    pen = to;
  });
  return path;
}

/// 水面上では水平線からの画素距離が投影倍率に比例する。遠景にも細い芯を残す。
void drawLaneCenter(Canvas canvas, RiverCamera camera, List<LatLng> points,
    Color color, Color rim) {
  final border = Path(), core = Path(), distant = Path();
  Offset? last;
  final base = camera.center.dy - camera.horizonY;
  double radius(Offset p) =>
      (1.55 * (p.dy - camera.horizonY) / base).clamp(.62, 3.2);
  _project(camera, points, false, 6, (a, b, entire) {
    final d = b - a;
    if (d.distanceSquared < 1e-8) return;
    final ra = radius(a), rb = radius(b);
    // 最小幅に達した遠景では線をまとめ、断面ごとの縁と継ぎ目の生成を省く。
    if (ra == .62 && rb == .62) {
      if (last != a) distant.moveTo(a.dx, a.dy);
      distant.lineTo(b.dx, b.dy);
      last = b;
      return;
    }
    last = null;
    final normal = Offset(-d.dy, d.dx) / d.distance;
    void strip(Path path, double start, double end) {
      final u = normal * start, v = normal * end;
      path
        ..addPolygon([a - u, b - v, b + v, a + u], true)
        ..addOval(Rect.fromCircle(center: b, radius: end));
    }

    strip(border, ra * 1.46 + .4, rb * 1.46 + .4);
    strip(core, ra, rb);
  });
  final paint = Paint()
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;
  void draw(Path tapered, Color fill, double width) {
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = fill;
    canvas.drawPath(distant, paint);
    canvas.drawPath(tapered, paint..style = PaintingStyle.fill);
  }

  draw(border, rim, 2.61);
  draw(core, color, 1.24);
}

void _project(
    RiverCamera camera,
    List<LatLng> points,
    bool closed,
    double clipMargin,
    void Function(Offset a, Offset b, bool entire) segmentAt) {
  if (points.length < 2) return;
  const near = 3.0;
  var a = closed ? points.last : points.first;
  var da = camera.depth(a);
  final screen = Offset.zero & camera.size;
  final bounds = screen.inflate(clipMargin);
  for (final b in points.skip(closed ? 0 : 1)) {
    final db = camera.depth(b);
    if (da >= near || db >= near) {
      var start = a, end = b;
      if ((da < near) != (db < near)) {
        final ratio = (near - da) / (db - da);
        final edge = LatLng(a.latitude + (b.latitude - a.latitude) * ratio,
            a.longitude + (b.longitude - a.longitude) * ratio);
        if (da < near) {
          start = edge;
        } else {
          end = edge;
        }
      }
      final p = camera.project(start);
      final q = camera.project(end);
      if (p != null && q != null && p.isFinite && q.isFinite) {
        final segment = closed ? (p, q) : _clip(p, q, bounds);
        if (segment != null) {
          final (from, to) = segment;
          segmentAt(
              from,
              to,
              da >= near &&
                  db >= near &&
                  screen.contains(p) &&
                  screen.contains(q));
        }
      }
    }
    a = b;
    da = db;
  }
}

/// 画面に入る線分だけを破線に分割する。
(Offset, Offset)? _clip(Offset a, Offset b, Rect bounds) {
  var low = 0.0, high = 1.0;
  final d = b - a;
  for (final (start, delta, min, max) in [
    (a.dx, d.dx, bounds.left, bounds.right),
    (a.dy, d.dy, bounds.top, bounds.bottom),
  ]) {
    if (delta.abs() < 1e-9) {
      if (start < min || start > max) return null;
      continue;
    }
    final u = (min - start) / delta, v = (max - start) / delta;
    low = math.max(low, math.min(u, v));
    high = math.min(high, math.max(u, v));
    if (low > high) return null;
  }
  return (a + d * low, a + d * high);
}
