import 'dart:ui';

import '../../../config/boat_config.dart';
import '../../../types/boat_type.dart';

/// 水面の艇央を原点に、画面右・艇首側・高さをメートルで投影する。
/// 遠目でも艇の向きが分かるよう、船幅とブレードの幅を強調する。
void drawRiverShell(
  Canvas canvas,
  Offset Function(double right, double forward, double height) project,
  BoatType type,
) {
  final config = boatConfigs.byBoatType(type);
  final length = config.shipDomainParams.shipBodyParam.h;
  final beam = config.displayHullWidthMeters * .86;
  final sculling =
      type == BoatType.r_1x || type == BoatType.r_2x || type == BoatType.r_4x;
  const navy = Color(0xff09283d);
  const white = Color(0xfff8fdff);
  const aqua = Color(0xff079caa);
  const amber = Color(0xffffb73e);
  const shadow = Color(0x55001931);
  final paint = Paint()..strokeCap = StrokeCap.round;
  void face(Path path, Color color) {
    canvas.drawPath(
        path,
        paint
          ..style = PaintingStyle.fill
          ..color = color);
  }

  void rod(Offset a, Offset b, Color color, double width) {
    canvas.drawLine(
        a,
        b,
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color);
  }

  // 同じ船型を喫水線とデッキの高さに置き、舷側を濃くする。
  final scale = (project(1, 0, 0) - project(0, 0, 0)).distance;
  Path hull(double width, double z, {double shift = 0}) {
    const stations = [
      (-.5, .1),
      (-.30, .77),
      (-.14, .99),
      (.10, 1.0),
      (.27, .84),
      (.43, .32),
      (.5, 0.0)
    ];
    return Path()
      ..addPolygon([
        for (final (along, radius) in stations)
          project((shift - width) * radius, along * length, z),
        for (final (along, radius) in stations.reversed)
          project((shift + width) * radius, along * length, z),
      ], true);
  }

  face(hull(beam * 1.3, 0, shift: .15), shadow);
  face(hull(beam, 0), navy);
  face(hull(beam, .25), const Color(0xffacd2df));
  face(hull(beam * .8, .30, shift: -beam * .13), white);
  rod(project(0, .25 * length, .30), project(0, .45 * length, .30), aqua,
      .14 * scale);

  final seats = config.seatPosList;
  final reach = sculling ? 2.75 : 3.42;
  var side = 1.0;
  // 船尾から手前へ重ねる。舵手の位置は2+・4+と8+で異なる。
  for (final seat in seats) {
    final y = ((seats.length + 1) / 2 - seat.position) * seatSpan;
    final cox = seat.label == 'cox';
    Offset p(double x, double along, double h) => project(x, y + along, h);
    final s = (p(1, 0, 0) - p(0, 0, 0)).distance;
    rod(p(0, -.56, .31), p(0, .40, .31), navy, s * .6);
    if (!cox) {
      for (final dir in sculling ? const [-1.0, 1.0] : [side]) {
        final lock = p(dir * .89, -.17, .58);
        final grip = p(-dir * .09, -.39, .68);
        final neck = p(dir * (reach - .49), .27, .16);
        final tip = p(dir * reach, .39, .08);
        rod(p(dir * .46, -.19, 0), p(dir * reach, .42, 0), shadow, .17 * s);
        rod(p(dir * .31, -.55, .35), lock, white, .10 * s);
        rod(p(dir * .31, .33, .35), lock, white, .10 * s);
        rod(grip, neck, navy, .18 * s);
        rod(lock, neck, white, .067 * s);
        rod(p(dir * .83, -.19, .55), lock, amber, .24 * s);
        final blade = Path()
          ..addPolygon([
            neck,
            p(dir * (reach - .35), .14, .3),
            p(dir * reach, .24, .34),
            tip,
            p(dir * (reach - .08), .53, .02),
            p(dir * (reach - .41), .46, .04)
          ], true);
        face(blade, white);
        rod(p(dir * reach, .23, .31), p(dir * reach, .46, .04), amber, .18 * s);
        rod(p(dir * (reach + .03), .38, 0), p(dir * (reach + .06), .06, 0),
            const Color(0x99d9ffff), .084 * s);
      }
      side = -side;
    }
    // 漕手は艇尾を向き、背を手前に見せる。
    final shoulder = p(0, .09, .91);
    rod(p(0, 0, .47), shoulder, navy, .62 * s);
    rod(p(-.21, .09, .89), p(.21, .09, .89), cox ? amber : aqua, .31 * s);
    if (!cox) {
      for (final dir in [-1, 1]) {
        rod(p(dir * .27, .09, .87), p(dir * .13, -.39, .68), white, .124 * s);
      }
    }
    final head = p(0, .07, 1.22);
    canvas.drawCircle(
        head,
        .226 * s,
        paint
          ..style = PaintingStyle.fill
          ..color = navy);
    rod(p(-.10, .06, 1.31), p(.10, .06, 1.31), white, .14 * s);
  }
}
