import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'river_palette.dart';

/// startからtipへ向かう立体矢印。tipOnly:trueは同一形状の頭部だけを再描画する。
void drawCourseArrow(Canvas canvas, Offset start, Offset tip, Color color,
    {bool tipOnly = false, bool clipped = false}) {
  if (!tip.isFinite) return;
  final base = color.withAlpha(255); // 再描画時の濃度変化を防ぐ
  final sideColor = Color.lerp(base, Colors.black, 0.5)!;

  void drawRing() {
    // 白い輪は水面上の目標座標にだけ付ける。
    if (clipped) return;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..color = sideColor;
    canvas.drawCircle(tip, 7, ring);
    canvas.drawCircle(
        tip,
        7,
        ring
          ..strokeWidth = 2
          ..color = Colors.white);
  }

  final delta = tip - start;
  final len = delta.distance;
  if (!len.isFinite || len < 1) {
    drawRing(); // 方向が定まらない場合は目標リングのみ
    return;
  }

  final u = delta / len;
  final n = Offset(-u.dy, u.dx);
  Offset at(double along, double side) => start + u * along + n * side;

  // 25px未満は全体を縮小。短い矢印では頭部を詰めて軸を残す。
  final k = math.min(1.0, len / 25);
  final headLen = math.min(24.0, len * 0.64);
  final headHalf = 13 * k * (headLen / 24).clamp(0.8, 1.0);
  final shaftHalf = 4.5 * k;
  final neck = len - headLen;
  final depth = const Offset(2.5, 3.5) * k; // 画面右下への厚み

  final top = <Offset>[
    at(0, -shaftHalf),
    at(neck, -shaftHalf),
    at(neck, -headHalf),
    tip,
    at(neck, headHalf),
    at(neck, shaftHalf),
    at(0, shaftHalf),
  ];

  // 上面を厚み方向に掃引した外形。巻き方向を揃えて穴を防ぐ。
  final body = Path()
    ..addPolygon(top, true)
    ..addPolygon([for (final p in top) p + depth], true);
  for (var i = 0; i < top.length; i++) {
    final a = top[i], b = top[(i + 1) % top.length];
    final e = b - a;
    final quad = [a, b, b + depth, a + depth];
    final positive = e.dx * depth.dy - e.dy * depth.dx >= 0;
    body.addPolygon(positive ? quad : quad.reversed.toList(), true);
  }

  canvas.save();
  if (tipOnly) {
    canvas.clipPath(Path()
      ..addPolygon([
        at(neck - 6, -24),
        at(len + 14, -24),
        at(len + 14, 24),
        at(neck - 6, 24),
      ], true));
  }

  // 濃紺と白の二重縁で、明るい岸と暗い水面の両方に輪郭を残す。
  final rim = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = 5
    ..color = RiverPalette.courseRim;
  canvas.drawPath(body, rim);
  canvas.drawPath(
      body,
      rim
        ..strokeWidth = 3
        ..color = Colors.white);
  canvas.drawPath(body, Paint()..color = sideColor);
  canvas.drawPath(Path()..addPolygon(top, true), Paint()..color = base);

  // 左上光源による稜線両側の明暗。
  for (final s in const [-1.0, 1.0]) {
    final light = s * (n.dx * -0.58 + n.dy * -0.81);
    final facet = Color.lerp(
        base, light >= 0 ? Colors.white : Colors.black, 0.24 * light.abs())!;
    canvas.drawPath(
        Path()
          ..addPolygon([
            start,
            at(0, s * shaftHalf),
            at(neck, s * shaftHalf),
            at(neck, s * headHalf),
            tip,
          ], true),
        Paint()..color = facet);
  }
  canvas.drawLine(
      start,
      tip,
      Paint()
        ..strokeWidth = 1
        ..color = Color.lerp(base, Colors.white, 0.35)!);
  canvas.restore();
  drawRing();
}
