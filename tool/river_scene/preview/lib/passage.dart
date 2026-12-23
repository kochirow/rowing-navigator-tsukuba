import 'dart:math' as math;
import 'package:flutter/material.dart';

/// 土浦橋の西側。+Xは画面右、+Zは自艇の艇首。値はメートル。
const otherX = 21.0, otherZ = -8.0, dividerX = 12.0;

typedef CameraShot = ({
  double x,
  double y,
  double z,
  double range,
  double up,
  double lens,
  double angle,
});

CameraShot frame(int index, double scale, double angle) {
  final (x, y, z, range, up, lens, a) = switch (index) {
    0 => (9.0, 0.0, -2.3, 18.4, 12.0, 31.0, .0),
    1 => (.0, .34, .0, 6.3, 4.2, 32.0, 1.32),
    2 => (otherX, .34, otherZ, 9.6, 7.7, 31.0, 1.22),
    3 => (10.5, .0, -5.5, 1.0, 41.0, 29.0, .0),
    4 => (8.05, -.75, -4.03, 16.0, 3.45, 30.0, -.72),
    _ => (1.0, 3.3, -58.0, 28.0, 3.0, 30.0, .20),
  };
  return (
    x: x,
    y: y,
    z: z,
    range: range / scale,
    up: up / scale,
    lens: lens,
    angle: angle + a,
  );
}

/// 舟艇と同じ透視投影で、水面の線と艇首位置を求める。
class Passage extends CustomPainter {
  const Passage(this.shot);
  final CameraShot shot;

  @override
  void paint(Canvas canvas, Size size) {
    final sin = math.sin(shot.angle), cos = math.cos(shot.angle);
    final d = math.sqrt(shot.range * shot.range + shot.up * shot.up);
    final pitch = shot.up / d, forward = shot.range / d;
    final f = size.height * shot.lens / 24;
    Offset? project(double x, double z) {
      final dx = x - shot.x, dz = z - shot.z;
      final toward = dx * sin + dz * cos;
      final depth = d - forward * toward + pitch * shot.y;
      if (depth <= .3) return null;
      return size.center(Offset.zero) +
          Offset(dx * cos - dz * sin, toward * pitch + shot.y * forward) *
              (f / depth);
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final divider = Paint()
      ..strokeWidth = 2
      ..color = const Color(0xa7ffffff)
      ..strokeCap = StrokeCap.round;
    for (int i = -18; i < 14; i++) {
      final p = project(dividerX, 2.2 * i);
      final q = project(dividerX, 2.2 * i + 1.06);
      if (p != null && q != null) canvas.drawLine(p, q, divider);
    }
    void path(double x, double start, double end, Color color) {
      final a = project(x, start), b = project(x, end);
      if (a == null || b == null) return;
      final stem = Paint()
        ..strokeCap = StrokeCap.round
        ..color = color;
      canvas.drawLine(
        a,
        b,
        stem
          ..strokeWidth = math.max(3, size.height * .014)
          ..color = color.withValues(alpha: .19),
      );
      canvas.drawLine(
        a,
        b,
        stem
          ..strokeWidth = 2
          ..color = color.withValues(alpha: .64),
      );
    }

    path(0, -4.15, -35, const Color(0xff80eff9));
    path(otherX, otherZ + 6.8, otherZ + 15, const Color(0xffffada8));
    void arrow(double x, double z, double length, Color color) {
      final a = project(x, z), b = project(x, z + length);
      if (a == null || b == null || (a - b).distance < 10) return;
      final u = (b - a) / (b - a).distance;
      final side = Offset(-u.dy, u.dx);
      final r = math.min((b - a).distance * .43, size.height * .025);
      final head = b - u * (1.55 * r);
      final mark = Path()
        ..addPolygon([
          a - side * r * .39,
          head - side * r * .39,
          head - side * r,
          b,
          head + side * r,
          head + side * r * .39,
          a + side * r * .39,
        ], true);
      canvas.drawPath(
        mark,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 3.4
          ..color = Colors.white,
      );
      canvas.drawPath(mark, Paint()..color = color);
    }

    arrow(0, 4.18, 1.92, const Color(0xff247bff));
    arrow(otherX, otherZ - 6.79, -2.65, const Color(0xffff5759));
    canvas.restore();
  }

  @override
  bool shouldRepaint(Passage oldDelegate) => oldDelegate.shot != shot;
}
