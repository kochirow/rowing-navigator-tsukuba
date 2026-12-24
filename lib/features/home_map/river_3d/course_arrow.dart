import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'river_palette.dart';

/// 艇首から目標へ伸びる進路矢印。艇と重なる場合は矢尻だけを前面に描き直す。
void drawCourseArrow(Canvas canvas, Offset start, Offset tip, Color color,
    {bool tipOnly = false, bool clipped = false}) {
  final delta = tip - start;
  final length = delta.distance;
  if (!length.isFinite || length < 1) return;

  final u = delta / length;
  final n = Offset(-u.dy, u.dx);
  Offset at(double back, double side) => tip - u * back + n * side;

  // 先端を目標に固定し、画面端で短くなったときも軸を残す。
  final scale = (length / 46).clamp(.42, 1.0);
  final head = math.min(22.0 * scale, length * .65);
  final wing = 11.5 * scale;
  final stem = 2.35 * scale;
  final neck = head * .74;
  final tail = math.max(head, length - 1);
  final shape = Path()
    ..addPolygon([
      tip,
      at(head, wing),
      at(neck, stem),
      at(tail, stem),
      at(tail, -stem),
      at(neck, -stem),
      at(head, -wing),
    ], true);

  canvas.save();
  if (tipOnly) {
    canvas.clipPath(Path()
      ..addPolygon([
        at(-8, -22),
        at(-8, 22),
        at(head + 4, 22),
        at(head + 4, -22),
      ], true));
  }

  // 濃紺と白の二重縁で、岸や水面の上でも細い軸を見分けられるようにする。
  final edge = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;
  canvas.drawPath(
      shape,
      edge
        ..strokeWidth = 4.2 * scale
        ..color = RiverPalette.courseRim);
  canvas.drawPath(
      shape,
      edge
        ..strokeWidth = 2.25 * scale
        ..color = Colors.white);
  canvas.drawPath(shape, Paint()..color = color);

  final shadow = Path()
    ..addPolygon([
      tip,
      at(head, -wing),
      at(neck, -stem),
      at(tail, -stem),
      at(tail, 0),
    ], true);
  canvas.drawPath(shadow, Paint()..color = const Color(0x2b0b1f36));
  final highlight = Path()
    ..addPolygon([
      tip,
      at(head, wing),
      at(head * .72, stem),
      at(head * .65, 0),
    ], true);
  canvas.drawPath(highlight, Paint()..color = const Color(0x28ffffff));

  // 目標が画面内にあるときだけ、矢尻の内側に白い点を置く。
  if (!clipped) {
    final dot = at(head * .46, 0);
    canvas.drawCircle(
        dot, 2.5 * scale, Paint()..color = const Color(0x66042438));
    canvas.drawCircle(dot, 1.75 * scale, Paint()..color = Colors.white);
  }
  canvas.restore();
}
