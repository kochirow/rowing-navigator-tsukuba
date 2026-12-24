import 'dart:math' as math;
import 'dart:ui';

import 'river_palette.dart';
import 'shell.dart';

/// 艇首を下に固定したカメラ上で、現在の対地進路を艇の前後に延長する。
/// 手前ほど点を大きくし、艇尾側の短い列は矢印が艇軸と重なるときの目印にする。
Rect drawHeadingDots(Canvas canvas, RiverShellProjection shell) {
  final camera = shell.camera;
  final frame = camera.guideBounds;
  final x = camera.center.dx;
  final bow = shell.bounds.bottom;
  final stern = shell.project(0, -shell.length / 2, .15).dy;
  const gap = 9.0;
  final front = camera.size.height;
  final back = math.max(frame.top, stern - 3 * gap);
  final edge = Paint()..color = const Color(0xd2113043);
  final core = Paint()..color = RiverPalette.heading;
  void dot(double y, double radius) {
    final p = Offset(x, y);
    canvas.drawCircle(p, radius + 1.1, edge);
    canvas.drawCircle(p, radius, core);
  }

  for (var y = bow + 7; y <= front;) {
    final scale = ((y - camera.horizonY) / (bow + 7 + gap - camera.horizonY))
        .clamp(1.0, 1.65);
    dot(y, 2.1 * math.sqrt(scale));
    y += gap * scale;
  }
  for (var y = stern - 7; y >= back; y -= gap) {
    dot(y, 1.7);
  }
  return Rect.fromLTRB(x - 5, back, x + 5, front);
}
