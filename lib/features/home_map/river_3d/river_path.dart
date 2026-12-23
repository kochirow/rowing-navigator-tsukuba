import 'dart:math' as math;
import 'dart:ui';

import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'camera.dart';

/// 水面の線分をカメラ手前の平面で切る。視点の後ろへ回った端点を反転させない。
Path riverPath(RiverCamera camera, List<LatLng> points,
    {bool closed = false, bool gapAtMidpoint = false, double clipMargin = 10}) {
  final path = Path();
  if (points.length < 2) return path;
  const near = 3.0;
  var a = closed ? points.last : points.first;
  var da = camera.depth(a);
  final screen = Offset.zero & camera.size;
  final bounds = screen.inflate(clipMargin);
  Offset? pen;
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
          if (pen == null || (pen - from).distanceSquared > .01) {
            path.moveTo(from.dx, from.dy);
          }
          // 到達域の頂点を残し、画面内に両端が見える長い辺だけ中央を切る。
          if (gapAtMidpoint &&
              da >= near &&
              db >= near &&
              screen.contains(p) &&
              screen.contains(q) &&
              (to - from).distanceSquared >= 16 * 16) {
            final middle = (from + to) * .5;
            final halfGap = (to - from) * (3 / (to - from).distance);
            path.lineTo(middle.dx - halfGap.dx, middle.dy - halfGap.dy);
            path.moveTo(middle.dx + halfGap.dx, middle.dy + halfGap.dy);
          }
          path.lineTo(to.dx, to.dy);
          pen = to;
        }
      }
    }
    if (db < near && !closed) pen = null;
    a = b;
    da = db;
  }
  return path;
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
