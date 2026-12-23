import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../config/boat_config.dart';
import '../../../models/boat_model.dart';
import '../../../theme/boat_palette.dart';
import '../../../utils/geo_math.dart' show distanceMeters;
import 'camera.dart';
import 'shell.dart';

/// 受信した測位点を中心に、他艇の針路に沿って艇種別のシルエットを描く。
class RiverContact {
  RiverContact._(this.boat, this.center, this.meters, this.axis, this.unit);
  final Boat boat;
  final Offset center;
  final double meters;
  final Offset axis;
  final double unit;

  bool get detailed => meters <= 110 && axis != Offset.zero;
  double get halfLength =>
      boatConfigs.byBoatType(boat.boatType).shipDomainParams.shipBodyParam.h /
      2;

  // 船首方向と舷方向を別々に回転し、漕手の高さは常に画面上側へ取る。
  Offset project(double side, double forward, double height) =>
      center +
      Offset(axis.dy * side + axis.dx * forward,
              (-axis.dx * side + axis.dy * forward) * .58 - height * .84) *
          unit;

  Offset get bow => project(0, halfLength, 0);
  double get radius =>
      detailed ? math.max((bow - center).distance, unit * 3.5) : 8;

  static List<RiverContact> visible(
      RiverCamera camera, Boat self, List<Boat> others) {
    if (others.isEmpty) return const [];
    final contacts = <RiverContact>[];
    for (final other in others) {
      if (other.boatId == self.boatId ||
          !other.lat.isFinite ||
          !other.lng.isFinite) {
        continue;
      }
      final position = LatLng(other.lat, other.lng);
      final p = camera.project(position);
      if (p == null ||
          !p.isFinite ||
          !(Offset.zero & camera.size).inflate(8).contains(p)) {
        continue;
      }
      final meters = distanceMeters(camera.origin, position);
      final angle = other.heading * math.pi / 180;
      final axis = angle.isFinite
          ? camera.orient(math.sin(angle), math.cos(angle))
          : Offset.zero;
      final unit =
          (camera.size.height * 1.36 / camera.depth(position)).clamp(4.0, 13.0);
      contacts.add(RiverContact._(other, p, meters, axis, unit));
    }
    return contacts..sort((a, b) => a.meters.compareTo(b.meters));
  }
}

List<Rect> drawRiverTraffic(Canvas canvas, RiverCamera camera,
    List<RiverContact> contacts, Rect free, Offset? tip, TextStyle? style) {
  final ink = Paint()..color = BoatPalette.otherBoat;
  final halo = Paint()..color = Colors.white;
  final occupied = <Rect>[
    Rect.fromCenter(center: camera.center, width: 116, height: 112),
    if (tip != null) Rect.fromCircle(center: tip, radius: 20),
    for (final c in contacts) Rect.fromCircle(center: c.center, radius: 10),
  ];
  for (final c in contacts.reversed) {
    // 接近して艇の表示が重なる場合は自艇と矢尻を残し、相手の測位点を示す。
    final clear = (c.center - camera.center).distance > c.radius + 50 &&
        (tip == null || (c.center - tip).distance > c.radius + 18);
    if (c.detailed && clear) {
      drawRiverShell(canvas, c.project, c.boat.boatType);
      final d = c.bow - c.center;
      final u = d / d.distance;
      final right = Offset(u.dy, -u.dx);
      final apex = c.bow + u * 10;
      final marker = Path()
        ..addPolygon(
            [apex, c.bow + right * 5, c.bow + u * 2, c.bow - right * 5], true);
      canvas.drawPath(
          marker,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 2.5
            ..color = Colors.white);
      canvas.drawPath(marker, ink);
    }
  }
  for (final c in contacts) {
    TextPainter line(String value, Color color, double maxWidth) => TextPainter(
        text: TextSpan(style: style, children: [
          TextSpan(
              text: value,
              style: TextStyle(
                  color: color, fontWeight: FontWeight.w700, fontSize: 13))
        ]),
        maxLines: 1,
        ellipsis: '…',
        textDirection: TextDirection.ltr)
      ..layout(maxWidth: maxWidth);
    // 長い登録名でも距離を表示できるよう、先に距離の幅を取る。
    final distance = line('${c.meters.round()} m', const Color(0xffffb6b6), 80);
    final width = math.max(90.0, math.min(165.0, free.width - 22));
    final name = line(c.boat.label, Colors.white, width - distance.width - 8);
    final w = name.width + distance.width + 26;
    final h = math.max(name.height, distance.height) + 10;
    final l = math.max(5.0, math.min(free.left, free.right - w));
    final r = math.max(l, free.right - w);
    final x = (c.center.dx - w / 2).clamp(l, r);
    final y = c.center.dy;
    // 読みやすい位置から順に試し、同じ座標の2艇にも別々のラベルを置く。
    final dy = c.radius + 13;
    final candidates = [
      for (final delta in [0.0, h + 4, 2 * (h + 4), 3 * (h + 4)]) ...[
        Rect.fromLTWH(x, y - dy - h - delta, w, h),
        Rect.fromLTWH(x, y + dy + delta, w, h),
      ],
      Rect.fromLTWH(
          x,
          (y - h - 14).clamp(free.top, math.max(free.top, free.bottom - h)),
          w,
          h)
    ];
    final box = candidates.firstWhere(
        (b) =>
            b.top >= free.top &&
            b.bottom <= free.bottom &&
            !occupied.any((o) => o.overlaps(b.inflate(2))),
        orElse: () => candidates.last);
    occupied.add(box);
    final endpoint = Offset(c.center.dx.clamp(box.left + 7, box.right - 7),
        box.center.dy < y ? box.bottom : box.top);
    canvas.drawLine(
        c.center,
        endpoint,
        Paint()
          ..color = const Color(0xdeffd0ce)
          ..strokeWidth = 1.3);
    final shape = RRect.fromRectAndRadius(box, const Radius.circular(9));
    canvas.drawRRect(shape, Paint()..color = const Color(0xf51c2432));
    canvas.drawRRect(
        shape,
        Paint()
          ..color = BoatPalette.otherBoat
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25);
    name.paint(canvas, Offset(box.left + 9, box.center.dy - name.height / 2));
    distance.paint(
        canvas,
        Offset(box.right - 9 - distance.width,
            box.center.dy - distance.height / 2));
    name.dispose();
    distance.dispose();
  }
  for (final c in contacts) {
    occupied.add(Rect.fromCircle(center: c.center, radius: c.radius));
    canvas.drawCircle(c.center, 6, halo);
    canvas.drawCircle(c.center, 4.25, ink);
  }
  return occupied;
}
