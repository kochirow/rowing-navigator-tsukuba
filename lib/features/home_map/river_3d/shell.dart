import 'dart:ui';

import '../../../config/boat_config.dart';
import '../../../types/boat_type.dart';
import 'camera.dart';

typedef ShellProjector = Offset Function(
    double right, double forward, double height);

/// 表示用の全長と水線幅（m）。1×・4+ は実寸メッシュに合わせ、
/// ほかの艇種はメーカーの代表艇を採用。出典は FIRST_PERSON_NAVIGATION.md。
({double length, double waterline}) shellDimensions(BoatType type) =>
    switch (type) {
      BoatType.r_1x => (length: 8.20, waterline: .27),
      BoatType.r_2m || BoatType.r_2x => (length: 9.91, waterline: .33),
      BoatType.r_2p => (length: 10.10, waterline: .40),
      BoatType.r_4m || BoatType.r_4x => (length: 12.45, waterline: .41),
      BoatType.r_4p => (length: 13.40, waterline: .414),
      BoatType.r_8p => (length: 17.63, waterline: .56),
    };

/// 自艇の原点と軸は川の局所座標に一致する。
class RiverShellProjection {
  RiverShellProjection(BoatType type, this.camera)
      : length = shellDimensions(type).length,
        _reach = type.displayLabel.endsWith('x') ? 2.75 : 3.42;

  final RiverCamera camera;
  final double length, _reach;
  ShellProjector get project => camera.local;
  double depth(double x, double y, double z) => camera.depthAt(y, z);

  // 艇首・艇尾と漕手（高さ1.3 m）を含む範囲は、標識の配置に使う。
  late final Rect bounds = Rect.fromLTRB(
      project(-_reach, length / 2, 1.3).dx,
      project(0, -length / 2, 1.3).dy,
      project(_reach, length / 2, 1.3).dx,
      project(0, length / 2, 0).dy);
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
  final dimensions = shellDimensions(type);
  final length = dimensions.length;
  // 水面の輪郭は左右それぞれの三次ベジェ曲線で描く。
  // 中央 t=.5 の曲線幅は 2 × 3/8 × (1.31 + 1.34) × 1.08 × beam。
  final beam = dimensions.waterline / (.75 * (1.31 + 1.34) * 1.08);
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
