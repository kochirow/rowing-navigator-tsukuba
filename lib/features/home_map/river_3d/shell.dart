import 'dart:math' as math;
import 'dart:ui';

import '../../../config/boat_config.dart';
import '../../../types/boat_type.dart';

typedef ShellProjector = Offset Function(
    double right, double forward, double height);

/// 画面に投影する自艇マーカー。艇央を測位点に固定し、艇種別に全長・幅・高さを強調する。
class RiverShellProjection {
  RiverShellProjection(BoatType type, double height, this.center,
      {double distance = 44})
      : _distance = distance,
        scale = (height / 390).clamp(.8, 1.4) *
            switch (type) {
              BoatType.r_8p => 1.0,
              BoatType.r_2p || BoatType.r_2m => 1.08,
              _ => 1.16,
            },
        length = boatConfigs.byBoatType(type).shipDomainParams.shipBodyParam.h,
        _dimensions = switch (type.sizeClass) {
          BoatType.r_1x => (102.0, 24.0),
          BoatType.r_2x => (89.0, 22.0),
          BoatType.r_4x => (105.0, 18.0),
          _ => (124.0, 17.0)
        };

  final Offset center;
  final double scale, length, _distance;
  final (double, double) _dimensions;

  // 自艇は測位点を基準に拡大表示し、視点が動くたびに頂点ごとの奥行きを更新する。
  late final double _sin = _dimensions.$1 / (length * _dimensions.$2);
  late final double _cos = math.sqrt(1 - _sin * _sin);
  // 艇首端の拡大を抑え、長い艇でも矢尻のための余白を取る。
  late final double _eye = _distance + length * 2;
  double depth(double x, double y, double z) => _eye - y * _cos - z * _sin;
  Offset project(double x, double y, double z) {
    final zoom = scale * _dimensions.$2 * _eye / depth(x, y, z);
    return center + Offset(x, y * _sin - z * _cos) * zoom;
  }
}

/// 艇際の引き波。停止中は水面の装飾を消す。
void drawShellWake(Canvas canvas, RiverShellProjection shell, double speed) {
  if (!speed.isFinite || speed < .5) return;
  final p = shell.project;
  final l = shell.length;
  final power = (speed / 4).clamp(0.0, 1.0);
  final pen = Paint()
    ..shader = Gradient.linear(p(0, l * .32, 0), p(0, -l * .76, 0), [
      _pearl.withValues(alpha: .08 * power),
      _pearl.withValues(alpha: .60 * power),
      const Color(0x00ffffff)
    ], [
      0,
      .42,
      1
    ]);
  for (final side in [-1.0, 1.0]) {
    for (final stripe in [0, 1]) {
      final outer = side * (1.26 + stripe * .35);
      final start = p(side * .21, l * (.33 - .12 * stripe), 0);
      final mid = p(side * (.54 + stripe * .18), -l * .14, 0);
      final end = p(outer, -l * (.56 + .24 * power), 0);
      final inner = p(side * (.37 + stripe * .08), -l * .14, 0);
      canvas.drawPath(
          Path()
            ..moveTo(start.dx, start.dy)
            ..quadraticBezierTo(mid.dx, mid.dy, end.dx, end.dy)
            ..quadraticBezierTo(inner.dx, inner.dy, start.dx, start.dy)
            ..close(),
          pen);
    }
  }
}

// 白い表面に同じ方向から光を当て、部品の重なりは無彩色の陰影で表す。
const _occlusion = Color(0xff848484);
const _pearl = Color(0xffffffff);
const _shade = Color(0x49000000);

/// 俯瞰した競漕艇。船尾側から手前へシートを重ねる。
void drawRiverShell(Canvas canvas, ShellProjector project, BoatType type) {
  final config = boatConfigs.byBoatType(type);
  final scull =
      type == BoatType.r_1x || type == BoatType.r_2x || type == BoatType.r_4x;
  final length = config.shipDomainParams.shipBodyParam.h;
  final beam = config.displayHullWidthMeters * .68;
  final hull = _ShellArt(canvas, project);
  hull.deck(length, beam);
  final seats = config.seatPosList;
  var side = 1.0;
  for (final seat in seats) {
    final y = ((seats.length + 1) / 2 - seat.position) * seatSpan;
    final cox = seat.label == 'cox';
    final station =
        _ShellArt(canvas, (x, along, h) => project(x, y + along, h));
    station.cockpit(beam);
    if (!cox) {
      for (final sign in scull ? const [-1.0, 1.0] : [side]) {
        station.oar(sign, scull ? 2.75 : 3.42);
      }
      side = -side;
    }
    station.rower(cox);
  }
}

class _ShellArt {
  _ShellArt(this.canvas, this.p);
  final Canvas canvas;
  final ShellProjector p;
  late final double unit = (p(1, 0, 0) - p(0, 0, 0)).distance;
  final paint = Paint()
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void fill(Path path, Color color) {
    canvas.drawPath(
        path,
        paint
          ..shader = null
          ..style = PaintingStyle.fill
          ..color = color);
  }

  void shine(Path path, List<Color> colors) {
    final bounds = path.getBounds();
    canvas.drawPath(
        path,
        paint
          ..style = PaintingStyle.fill
          ..color = _pearl
          ..shader = Gradient.linear(
              bounds.centerLeft,
              bounds.centerRight,
              colors,
              switch (colors.length) {
                3 => const [0, .4, 1],
                4 => const [0, .35, .6, 1],
                _ => null
              }));
  }

  void rod(Offset a, Offset b, Color color, double w) {
    canvas.drawLine(
        a,
        b,
        paint
          ..shader = null
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * unit
          ..color = color);
  }

  void dot(Offset center, double r, Color color) {
    canvas.drawCircle(
        center,
        unit * r,
        paint
          ..shader = null
          ..style = PaintingStyle.fill
          ..color = color);
  }

  void deck(double length, double beam) {
    // ベジェ曲線の両端を船首・船尾に固定する。等高線ごとに幅を変えて舷側を出す。
    Path outline(double width, double z) {
      final stern = p(0, -length * .5, z), bow = p(0, length * .5, z);
      final path = Path()..moveTo(stern.dx, stern.dy);
      for (final side in [-1.0, 1.0]) {
        final a = p(side * width * 1.31, side * length * .235, z);
        final b = p(side * width * 1.34, -side * length * .17, z);
        final tip = side < 0 ? bow : stern;
        path.cubicTo(a.dx, a.dy, b.dx, b.dy, tip.dx, tip.dy);
      }
      return path..close();
    }

    final surface = outline(beam, .22);
    canvas.drawShadow(surface, const Color(0x94000000), 4, false);
    fill(outline(beam * 1.16, 0).shift(Offset(unit * .10, unit * .08)), _shade);
    fill(outline(beam * 1.08, 0), _occlusion);
    shine(outline(beam * 1.04, .115),
        const [Color(0xfffafafa), Color(0xffd7d7d7), Color(0xffababab)]);
    shine(
        surface, const [_pearl, _pearl, Color(0xfff8f8f8), Color(0xffd6d6d6)]);
    dot(p(0, length * .5, .07), .068, _pearl);
  }

  void cockpit(double beam) {
    final aft = p(0, -.61, .265), fore = p(0, .57, .265);
    rod(aft, fore, const Color(0xffc4c4c4), beam * 1.59);
    rod(aft, fore, _occlusion, beam * 1.26);
    for (final sign in [-1, 1]) {
      rod(p(sign * .12, -.53, .27), p(sign * .12, .25, .27),
          const Color(0xffededed), .031);
    }
  }

  void oar(double side, double reach) {
    Offset at(double x, double y, double z) => p(side * x, y, z);
    final pin = at(.88, -.13, .56);
    final grip = at(-.10, -.46, .74);
    final neck = at(reach - .68, .31, .22);
    final tip = at(reach, .49, .075);
    final pivot = at(.19, .31, .32);
    // 水面に落ちる影と、ブレードの接水部。
    rod(at(.43, -.19, 0), at(reach, .59, 0), _shade, .135);
    rod(at(reach - .58, .52, .01), tip, const Color(0x97ffffff), .18);
    rod(at(reach - .45, .63, 0), at(reach - .12, .68, 0),
        const Color(0x80ffffff), .045);
    // ウイングリガーのピンと軸の接点に影を置く。
    rod(pivot, pin, _occlusion, .16);
    rod(pivot, pin, _pearl, .109);
    rod(at(.21, -.62, .34), pin, _pearl, .062);
    dot(pin, .105, _occlusion);
    dot(pin, .078, _pearl);
    rod(grip, neck, _occlusion, .118);
    rod(grip, neck, _pearl, .084);

    rod(at(.85, -.15, .58), at(.98, -.10, .55), _pearl, .115);
    // 非対称ブレードの先端を斜めに切り、濃い縁と白い面で水面から浮かせる。
    final heel = at(reach - .54, .20, .37);
    final outer = at(reach, .20, .36);
    final inner = at(reach - .48, .59, .055);
    final blade = Path()
      ..moveTo(neck.dx, neck.dy)
      ..quadraticBezierTo(heel.dx, heel.dy, outer.dx, outer.dy)
      ..lineTo(tip.dx, tip.dy)
      ..quadraticBezierTo(inner.dx, inner.dy, neck.dx, neck.dy)
      ..close();
    canvas.drawPath(
        blade,
        paint
          ..shader = null
          ..style = PaintingStyle.stroke
          ..strokeWidth = .046 * unit
          ..color = _occlusion);
    shine(blade, const [Color(0xffdfdfdf), _pearl, _pearl, Color(0xffc7c7c7)]);
  }

  void rower(bool cox) {
    final base = p(0, 0, .37);
    final shoulders = p(0, -.04, .92);
    final head = p(0, -.15, 1.16);
    final size = unit * (cox ? .86 : 1.0);
    Offset relative(Offset origin, double x, double y) =>
        origin + Offset(x * size, y * size);
    final waist = relative(base, 0, .025);
    final kit = Path()
      ..moveTo(waist.dx - size * .16, waist.dy)
      ..quadraticBezierTo(waist.dx - size * .16, shoulders.dy + .21 * size,
          shoulders.dx - .29 * size, shoulders.dy + .035 * size)
      ..quadraticBezierTo(shoulders.dx, shoulders.dy - .20 * size,
          shoulders.dx + .29 * size, shoulders.dy + .035 * size)
      ..quadraticBezierTo(waist.dx + size * .16, shoulders.dy + .21 * size,
          waist.dx + .16 * size, waist.dy)
      ..quadraticBezierTo(
          waist.dx, waist.dy + size * .09, waist.dx - .16 * size, waist.dy)
      ..close();
    if (!cox) {
      for (final dir in [-1, 1]) {
        final shoulder = relative(shoulders, .245 * dir, .07);
        final elbow = relative(shoulders, .37 * dir, .22);
        final hand = p(dir * .085, -.46, .73);
        rod(shoulder, elbow, _occlusion, .195);
        rod(elbow, hand, _occlusion, .155);
        rod(shoulder, elbow, _pearl, .123);
        rod(elbow, hand, const Color(0xffeeeeee), .092);
      }
    }
    fill(kit.shift(Offset(size * .045, size * .06)), _shade);
    shine(kit, const [Color(0xffdbdbdb), _pearl, _pearl, Color(0xffb1b1b1)]);
    dot(head, cox ? .146 : .175, _occlusion);
    final cap = Rect.fromCenter(
        center: relative(head, 0, -.042),
        width: .32 * size,
        height: .25 * size);
    shine(Path()..addOval(cap), const [_pearl, _pearl, Color(0xffbfbfbf)]);
  }
}
