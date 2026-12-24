import 'package:flutter/material.dart';

import '../../../models/boat_model.dart';
import '../../../services/ship_domain_service.dart';
import '../../../utils/rowing_navigation.dart';
import 'river_traffic.dart';

/// 地図と同じ表示名、航行計器と同じ500mペースを使う。
class RiverBoatLabel {
  const RiverBoatLabel._(this.name, this.badge, this.detail);
  final String name, badge, detail;

  static String _detail(Boat boat) {
    final pace = livePaceLabel(boat.speed);
    final h = boat.heading;
    if (!ShipDomainService.headingIsReliable(boat) ||
        !h.isFinite ||
        h < 0 ||
        h >= 360) {
      return pace;
    }
    return '$pace  ${h.round() % 360}°';
  }

  static RiverBoatLabel other(RiverContact c) => c.fresh
      ? RiverBoatLabel._(c.boat.label, '${c.meters.round()} m', _detail(c.boat))
      : RiverBoatLabel._(c.boat.label, '最終受信', '');

  /// 艇体と進路矢印を避け、艇に近い四隅から順に空きを探す。
  Rect? place(Rect hull, Rect free, List<Rect> occupied) {
    const width = 118.0;
    final height = detail.isEmpty ? 26.0 : 44.0;
    if (free.width < width || free.height < height) return null;
    final point = hull.center;
    final outward = point.dx > free.center.dx ? 1.0 : -1.0;
    for (final dy in [-1.0, 1.0, 0.0]) {
      for (final dx in [outward, -outward, if (dy != 0) 0.0]) {
        final left = point.dx -
            width / 2 +
            dx * (width / 2 + (dy == 0 ? hull.width / 2 + 10 : 14));
        final top =
            point.dy - height / 2 + dy * (height / 2 + hull.height / 2 + 12);
        final box = Rect.fromLTWH(left.clamp(free.left, free.right - width),
            top.clamp(free.top, free.bottom - height), width, height);
        final padded = box.inflate(4);
        if (padded.overlaps(hull) || occupied.any(padded.overlaps)) continue;
        if ((box.center - point).distance > hull.longestSide / 2 + 110) {
          continue;
        }
        return box;
      }
    }
    return null;
  }

  void paint(Canvas canvas, Rect box, Rect hull, TextStyle? base) {
    // 引き出し線は六角形の手前で止め、艇体を空ける。
    final above = box.bottom <= hull.top;
    final below = box.top >= hull.bottom;
    final end = above
        ? hull.topCenter
        : below
            ? hull.bottomCenter
            : box.center.dx > hull.center.dx
                ? hull.centerRight
                : hull.centerLeft;
    final joint = Offset(
        end.dx.clamp(box.left, box.right), end.dy.clamp(box.top, box.bottom));
    final elbow =
        above || below ? Offset(end.dx, joint.dy) : Offset(joint.dx, end.dy);
    final linePaint = Paint()
      ..color = const Color(0xd9000000)
      ..strokeWidth = 1.2;
    canvas.drawLine(joint, elbow, linePaint);
    canvas.drawLine(elbow, end, linePaint);
    canvas.drawCircle(end, 2.1, linePaint);
    canvas.drawRect(box, Paint()..color = const Color(0x99000000));

    TextPainter line(String value, double size, Color ink, double maxWidth) {
      return TextPainter(
        text: TextSpan(
            text: value,
            style: (base ?? const TextStyle()).copyWith(
                color: ink,
                fontSize: size,
                fontWeight: FontWeight.w700,
                letterSpacing: 0,
                height: 1,
                fontFeatures: const [FontFeature.tabularFigures()])),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: maxWidth);
    }

    final tag = line(badge, 11.5, Colors.white, 52);
    final nameText = line(name, 13, Colors.white, box.width - 22 - tag.width);
    tag.paint(canvas, Offset(box.right - 8 - tag.width, box.top + 7));
    nameText.paint(canvas, box.topLeft + const Offset(8, 6));
    tag.dispose();
    nameText.dispose();
    if (detail.isNotEmpty) {
      final text = line(detail, 11.5, Colors.white, box.width - 14);
      text.paint(canvas, box.topLeft + const Offset(8, 25));
      text.dispose();
    }
  }
}

void drawRiverBoatLabels(Canvas canvas, List<RiverContact> contacts, Rect free,
    List<Rect> occupied, TextStyle? style) {
  if (free.isEmpty) return;
  final visible = contacts
      .where((c) =>
          c.center != null &&
          (Offset.zero & c.camera.size).contains(c.center!) &&
          c.outline != null)
      .toList()
    ..sort((a, b) => a.meters.compareTo(b.meters));
  for (final c in visible) {
    final hull = c.outline!.getBounds();
    final label = RiverBoatLabel.other(c);
    final box = label.place(hull, free, occupied);
    if (box == null) continue;
    label.paint(canvas, box, hull, style);
    occupied.add(box);
  }
}
