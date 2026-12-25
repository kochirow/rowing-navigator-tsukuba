import 'dart:math' as math;
import 'package:flutter/material.dart';

/// 土浦橋の西側。+Xは画面右、+Zは自艇の艇首。値はメートル。
const otherX = 21.0, otherZ = -8.0, dividerX = 12.0;
// 両艇のGLBは艇首が+Z。復路の4+とその六角形をY軸の周りに半回転する。
const otherYaw = math.pi;
// 本体の4人艇の船体領域。全長13.4 m、幅6 m、平行部8.5 m。
const _bow = 6.7, _beam = 3.0, _side = 4.25;
const _ownBow = 4.18, _ownStern = -4.15, _laneEnd = 14.0;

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
    4 => (8.05, -1.65, -2.45, 16.0, 4.35, 30.0, -.72),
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
  const Passage(this.shot, this.index);
  final int index;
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
    const guidance = Color(0xffe346dc);
    const own = Color(0xff32e38b);
    const route = Color(0xfffa80ee);
    const opposite = Color(0xffd3e1ea);
    const otherBoat = Color(0xff8bffbc);
    final pair = index != 1 && index != 2;
    final water = index == 4;
    // 自艇側だけを緑で塗り、往復境界は白の破線で示す。
    if (pair) {
      final paint = Paint()..color = const Color(0x76299754);
      for (var i = -34.0; i < _laneEnd; i += 1) {
        final corners = [
          project(-2.8, i),
          project(2.8, i),
          project(2.8, i + 1),
          project(-2.8, i + 1),
        ];
        if (!corners.contains(null)) {
          canvas.drawPath(
            Path()..addPolygon(corners.cast<Offset>(), true),
            paint,
          );
        }
      }
      final divider = Paint()
        ..strokeWidth = 2
        ..color = const Color(0xa7ffffff)
        ..strokeCap = StrokeCap.round;
      for (int i = -18; i < 14; i++) {
        final p = project(dividerX, 2.2 * i);
        final q = project(dividerX, 2.2 * i + 1.06);
        if (p != null && q != null) canvas.drawLine(p, q, divider);
      }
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
          ..strokeWidth = 5.5
          ..color = const Color(0xd612263d),
      );
      canvas.drawLine(
        a,
        b,
        stem
          ..strokeWidth = 2.8
          ..color = color,
      );
    }

    if (pair) path(0, _ownStern, -35, route);

    // 艇首が画面外に出ても、艇尾側の3点で艇軸を示す。
    void headingDots() {
      final center = project(0, 0);
      if (center == null) return;
      const gap = 9.0;
      final rim = Paint()..color = const Color(0xd2113043);
      final ink = Paint()..color = const Color(0xff88efff);
      void row(Offset start, double length, double radius) {
        final axis = start - center;
        if (axis.distance < .1) return;
        final direction = axis / axis.distance;
        for (var step = 7.0; step <= length; step += gap) {
          final p = start + direction * step;
          canvas.drawCircle(p, radius + 1.1, rim);
          canvas.drawCircle(p, radius, ink);
        }
      }

      final bow = project(0, _ownBow), end = project(0, _laneEnd);
      if (bow != null) {
        final maxLength = size.longestSide * 2;
        row(
          bow,
          end == null ? maxLength : math.min((end - bow).distance, maxLength),
          2.1,
        );
      }
      final stern = project(0, _ownStern);
      if (stern != null) row(stern, 3 * gap, 1.7);
    }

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

    if (index != 2) {
      headingDots();
      arrow(
        0,
        _ownBow,
        water
            ? 1.33
            : index == 1
            ? .78
            : 1.92,
        guidance,
      );
    }
    Rect? scopeBounds;
    if (index != 1) {
      final c = math.cos(otherYaw), s = math.sin(otherYaw);
      final corners = [
        for (final (x, z) in const [
          (0.0, _bow),
          (_beam, _side),
          (_beam, -_side),
          (0.0, -_bow),
          (-_beam, -_side),
          (-_beam, _side),
        ])
          project(otherX + x * c + z * s, otherZ - x * s + z * c),
      ];
      if (!corners.contains(null)) {
        final scope = Path()..addPolygon(corners.cast<Offset>(), true);
        scopeBounds = scope.getBounds().inflate(5);
        canvas.drawPath(
          scope,
          Paint()
            ..color = otherBoat
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 1.6
            ..style = PaintingStyle.stroke,
        );
      }
    }
    void label(double x, double z, String text, Color color, double sign) {
      final p = project(x, z), next = project(x, z + sign);
      if (p == null || next == null || (next - p).distance < .1) return;
      final dir = (next - p) / (next - p).distance;
      final side = Offset(-dir.dy, dir.dx);
      final name = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: size.height < 420 ? 12 : 14,
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final w = name.width + 42, h = name.height + 10;
      final center = pair ? p : Offset(size.width * .5, size.height - 92);
      final candidates = [
        center,
        if (pair) ...[
          project(x, z + 4),
          project(x, z - 4),
          project(x, z + 8),
        ] else ...[
          Offset(size.width * .17, size.height - 92),
          Offset(size.width * .83, size.height - 92),
        ],
      ];
      for (final location in candidates.whereType<Offset>()) {
        final box = Rect.fromCenter(center: location, width: w, height: h);
        if (box.left > 4 &&
            box.right < size.width - 4 &&
            box.top > 60 &&
            box.bottom < size.height - 60 &&
            !(scopeBounds?.overlaps(box) ?? false)) {
          final pill = RRect.fromRectAndRadius(box, const Radius.circular(16));
          canvas.drawRRect(pill, Paint()..color = const Color(0xf0153044));
          canvas.drawRRect(
            pill,
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4,
          );
          final a = Offset(box.left + 16, location.dy);
          canvas.drawPath(
            Path()..addPolygon([
              a + dir * 8,
              a - dir * 6 + side * 6,
              a - dir * 3,
              a - dir * 6 - side * 6,
            ], true),
            Paint()..color = color,
          );
          name.paint(
            canvas,
            Offset(box.left + 29, location.dy - name.height / 2),
          );
          break;
        }
      }
      name.dispose();
    }

    if (index != 2) label(5.5, water ? 2 : -2, '往路', own, 1);
    if (index != 1) {
      label(water ? 21 : 16, water ? 3 : -2, '復路', opposite, -1);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(Passage oldDelegate) =>
      oldDelegate.index != index || oldDelegate.shot != shot;
}
