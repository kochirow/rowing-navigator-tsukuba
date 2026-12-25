import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../models/channel_lane.dart';
import '../../../services/rowing_course_guidance.dart';
import '../../../theme/river_hud.dart';
import 'camera.dart';
import 'river_palette.dart';

/// レーンの水面をカメラ手前で切り、同じ多角形の内側に進行方向を添える。
class RiverLane {
  RiverLane._(this.title, this.direction, this.color, this.points, this._water);
  final String? title;
  final Offset direction;
  final Color color;
  final Color? _water;
  final List<Offset> points;

  static List<RiverLane> visible(
      RiverCamera camera, RowingCourseGuidance course) {
    final alongMeters = course.divider.project(camera.origin).alongMeters;
    final heading =
        course.divider.tangentBearingAt(alongMeters) * math.pi / 180;
    if (!heading.isFinite) return const [];
    final axis = camera.orient(math.sin(heading), math.cos(heading));
    final along = Offset(axis.dx, axis.dy * .58);
    final marks = <RiverLane>[];
    void add(ChannelLane? lane, String? title, Color color,
        {Color? waterTint}) {
      if (lane == null || lane.points.length < 3) return;
      final water = <Offset>[];
      void append(LatLng p) {
        final q = camera.project(p);
        if (q != null && q.isFinite) water.add(q);
      }

      const near = 3.0;
      var a = lane.points.last;
      var da = camera.depth(a);
      for (final b in lane.points) {
        final db = camera.depth(b);
        if ((da < near) != (db < near)) {
          final t = (near - da) / (db - da);
          append(LatLng(a.latitude + (b.latitude - a.latitude) * t,
              a.longitude + (b.longitude - a.longitude) * t));
        }
        if (db >= near) append(b);
        a = b;
        da = db;
      }
      if (water.length < 3) return;
      final u = lane.direction == LaneDirection.along ? along : -along;
      marks.add(RiverLane._(title, u / u.distance, color, water, waterTint));
    }

    final palette = RiverPalette(course.status);
    add(course.lane, course.laneLabel, palette.lane, waterTint: palette.water);
    add(course.oppositeLane, course.oppositeLaneLabel,
        RiverPalette.oppositeLabel);
    return marks;
  }

  void paintWater(Canvas canvas) {
    final tint = _water;
    if (tint == null) return;
    final shape = Path()..addPolygon(points, true);
    canvas.drawPath(shape, Paint()..color = tint);
    canvas.drawPath(
        shape,
        Paint()
          ..color = color.withValues(alpha: .62)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4);
  }

  // 画面上の水平線とレーンの交点を対にし、艇名と矢印を避けて標識を置く。
  Rect? labelBox(Rect free, List<Rect> occupied) {
    if (title == null) return null;
    const w = 60.0, h = 26.0;
    for (final y in [free.center.dy, free.bottom - h / 2, free.top + h / 2]) {
      final xs = <double>[];
      var a = points.last;
      for (final b in points) {
        if ((a.dy > y) != (b.dy > y)) {
          xs.add(a.dx + (b.dx - a.dx) * (y - a.dy) / (b.dy - a.dy));
        }
        a = b;
      }
      xs.sort();
      for (int i = 1; i < xs.length; i += 2) {
        final low = math.max(free.left, xs[i - 1] + 8) + w / 2;
        final high = math.min(free.right, xs[i] - 8) - w / 2;
        if (low > high) continue;
        for (final x in [(low + high) / 2, low, high]) {
          final box =
              Rect.fromCenter(center: Offset(x, y), width: w, height: h);
          if (!occupied.any((b) => b.overlaps(box.inflate(4)))) return box;
        }
      }
    }
    return null;
  }

  void paintLabel(Canvas canvas, Rect box, TextStyle? style) {
    final badge = RRect.fromRectAndRadius(box, const Radius.circular(14));
    canvas.drawRRect(badge, Paint()..color = RiverHud.surface);
    canvas.drawRRect(
        badge,
        Paint()
          ..color = color.withValues(alpha: .72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = .95);
    final p = Offset(box.left + 13, box.center.dy);
    final side = Offset(-direction.dy, direction.dx);
    final arrow = Path()
      ..addPolygon([
        p + direction * 7,
        p - direction * 5 + side * 5,
        p - direction * 2,
        p - direction * 5 - side * 5
      ], true);
    canvas.drawPath(arrow, Paint()..color = color);
    final text = TextPainter(
        text: TextSpan(style: style, children: [
          TextSpan(
              text: title,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold))
        ]),
        textDirection: TextDirection.ltr,
        maxLines: 1)
      ..layout();
    text.paint(canvas, Offset(box.left + 24, box.center.dy - text.height / 2));
    text.dispose();
  }
}
