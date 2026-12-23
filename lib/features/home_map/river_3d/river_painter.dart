import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../models/boat_model.dart';
import '../../../models/static_obstacle_model.dart';
import '../../../services/rowing_course_guidance.dart';
import '../../../theme/hazard_palette.dart';
import 'banks.dart';
import 'buildings.dart';
import 'camera.dart';
import 'river_traffic.dart';
import 'river_lanes.dart';
import 'scull_marker.dart';
import 'shell.dart';
import 'structures.dart';
import 'townscape.dart';

class RiverPainter extends CustomPainter {
  const RiverPainter(
      {required this.boat,
      required this.camera,
      required this.contacts,
      required this.trafficBounds,
      required this.laneBounds,
      required this.trafficStyle,
      required this.guidance,
      required this.divider,
      required this.nearby,
      required this.shores,
      required this.buildings,
      this.marker,
      required this.structures,
      required this.predictions,
      required this.domains});
  final Boat boat;
  final RiverCamera camera;
  final List<RiverContact> contacts;
  final RowingCourseGuidance guidance;
  final Rect trafficBounds, laneBounds;
  final TextStyle? trafficStyle;
  final List<LatLng> divider;
  final List<StaticObstacle> nearby;
  final List<StaticObstacle> shores;
  final RiverBuildings? buildings;
  final ui.Image? marker;
  final List<NearbyStructure> structures;
  final Set<Polyline> predictions;
  final Set<Polygon> domains;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    _surface(canvas, camera);
    final lanes = RiverLane.visible(camera, guidance);
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, camera.horizonY, size.width, size.height));
    for (final lane in lanes) {
      lane.paintWater(canvas);
    }
    canvas.restore();
    drawRiverBanks(canvas, camera, shores);
    if (buildings case final town?) drawTownscape(canvas, camera, town);
    final path = _line(camera, guidance.route);
    _stroke(canvas, path, const Color(0x4303cbed), 14);
    _stroke(canvas, path, const Color(0xad45efff), 3.0);
    canvas.save();
    canvas.clipRect(
        Rect.fromLTRB(0, camera.local(0, -210, 0).dy, size.width, size.height));
    _stroke(canvas, _line(camera, divider), const Color(0xeaffffff), 2.4,
        dashed: true);
    canvas.restore();
    for (final area in nearby) {
      if (area.points.length < 3) continue;
      final shore = area.kind == StaticObstacleKind.shore;
      final points = shore ? area.points.take(2).toList() : area.points;
      final outline = _line(camera, points, closed: !shore);
      final category = area.kind.name;
      if (!shore) {
        canvas.drawPath(
            outline,
            Paint()
              ..color = HazardPalette.nightFillColorOf(category,
                  isTemporary: area.isTemporary));
      }
      _stroke(canvas, outline, HazardPalette.nightStrokeColorOf(category),
          shore ? 1.25 : 2);
    }
    drawStructures(canvas, camera, structures);
    for (final area in domains) {
      _stroke(canvas, _line(camera, area.points, closed: true),
          area.strokeColor, 1);
    }
    for (final line in predictions) {
      _stroke(canvas, _line(camera, line.points), line.color, 1.5,
          dashed: line.patterns.isNotEmpty);
    }
    final arrow = camera.arrow(guidance.target);
    final shell =
        RiverShellProjection(boat.boatType, size.height, camera.center);
    drawShellWake(canvas, shell, boat.speed);
    // 矢印の起点は測位点。艇体を手前に重ねて甲板と漕手を見せる。
    if (arrow != null) _arrow(canvas, arrow.start, arrow.tip, guidance.status);
    ScullMarker.draw(canvas, shell, boat.boatType, marker);
    // 横ずれが大きく、オールと目標が重なる構図でも矢尻と白い輪を前面に出す。
    if (arrow != null &&
        (arrow.tip - arrow.start).distance < 104 * shell.scale) {
      _arrow(canvas, arrow.start, arrow.tip, guidance.status, tipOnly: true);
    }
    final occupied = drawRiverTraffic(
        canvas, camera, contacts, trafficBounds, arrow?.tip, trafficStyle);
    if (arrow != null) {
      occupied.add(Rect.fromPoints(arrow.start, arrow.tip).inflate(15));
    }
    if (laneBounds.height >= 26) {
      for (final lane in lanes) {
        final box = lane.labelBox(laneBounds, occupied);
        if (box != null) {
          lane.paintLabel(canvas, box, trafficStyle);
          occupied.add(box);
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(RiverPainter oldDelegate) =>
      oldDelegate.boat != boat ||
      oldDelegate.contacts != contacts ||
      oldDelegate.trafficStyle != trafficStyle ||
      oldDelegate.guidance != guidance ||
      oldDelegate.divider != divider ||
      oldDelegate.nearby != nearby ||
      oldDelegate.shores != shores ||
      oldDelegate.buildings != buildings ||
      oldDelegate.marker != marker ||
      oldDelegate.structures != structures ||
      oldDelegate.trafficBounds != trafficBounds ||
      oldDelegate.laneBounds != laneBounds ||
      oldDelegate.predictions != predictions ||
      oldDelegate.domains != domains;
}

void _surface(Canvas canvas, RiverCamera camera) {
  final size = camera.size;
  final horizon = camera.horizonY;
  final top = Offset(0, horizon);
  final bottom = Offset(0, size.height);
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xffe8f3f6));
  // 水平線近くの明度だけを上げ、航路線と警告色の背景を静かに保つ。
  canvas.drawRect(
      Rect.fromLTRB(0, horizon, size.width, size.height),
      Paint()
        ..shader = ui.Gradient.linear(top, bottom, const [
          Color(0xffb6d5de),
          Color(0xff316c86),
          Color(0xff1f516e),
        ], const [
          0,
          .40,
          1
        ]));
}

/// 水面の線分をカメラ手前の平面で切る。視点の後ろへ回った端点を反転させない。
Path _line(RiverCamera camera, List<LatLng> points, {bool closed = false}) {
  final path = Path();
  if (points.length < 2) return path;
  const near = 3.0;
  var a = closed ? points.last : points.first;
  var da = camera.depth(a);
  final bounds = (Offset.zero & camera.size).inflate(10);
  Offset? pen;
  for (final b in points.skip(closed ? 0 : 1)) {
    final db = camera.depth(b);
    if (da >= near || db >= near) {
      var start = a, end = b;
      if ((da < near) != (db < near)) {
        final ratio = (near - da) / (db - da);
        final edge = LatLng(a.latitude + (b.latitude - a.latitude) * ratio,
            a.longitude + (b.longitude - a.longitude) * ratio);
        if (da < near) {
          start = edge;
        } else {
          end = edge;
        }
      }
      final p = camera.project(start);
      final q = camera.project(end);
      if (p != null && q != null && p.isFinite && q.isFinite) {
        final segment = closed ? (p, q) : _clip(p, q, bounds);
        if (segment != null) {
          final (from, to) = segment;
          if (pen == null || (pen - from).distanceSquared > .01) {
            path.moveTo(from.dx, from.dy);
          }
          path.lineTo(to.dx, to.dy);
          pen = to;
        }
      }
    }
    if (db < near && !closed) pen = null;
    a = b;
    da = db;
  }
  return path;
}

/// 画面に入る線分だけを破線に分割する。
(Offset, Offset)? _clip(Offset a, Offset b, Rect bounds) {
  var low = 0.0, high = 1.0;
  final d = b - a;
  for (final (start, delta, min, max) in [
    (a.dx, d.dx, bounds.left, bounds.right),
    (a.dy, d.dy, bounds.top, bounds.bottom),
  ]) {
    if (delta.abs() < 1e-9) {
      if (start < min || start > max) return null;
      continue;
    }
    final u = (min - start) / delta, v = (max - start) / delta;
    low = math.max(low, math.min(u, v));
    high = math.min(high, math.max(u, v));
    if (low > high) return null;
  }
  return (a + d * low, a + d * high);
}

void _stroke(Canvas canvas, Path path, Color color, double width,
    {bool dashed = false}) {
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..color = color;
  if (!dashed) {
    canvas.drawPath(path, paint);
    return;
  }
  final dashes = Path();
  if (!canvas.getLocalClipBounds().overlaps(path.getBounds().inflate(1))) {
    return;
  }
  for (final metric in path.computeMetrics()) {
    for (double i = 0; i < metric.length; i += 18) {
      dashes.addPath(metric.extractPath(i, i + 9), Offset.zero);
    }
  }
  canvas.drawPath(dashes, paint);
}

void _arrow(Canvas canvas, Offset start, Offset tip, CourseStatus status,
    {bool tipOnly = false}) {
  final color = switch (status) {
    CourseStatus.onCourse => const Color(0xff207aff),
    CourseStatus.caution => const Color(0xffffb822),
    CourseStatus.correct => const Color(0xffef2739),
  };
  final d = tip - start;
  final length = d.distance;
  final head = math.min(21.0, length * .5);
  final shaft = head * .16;
  canvas.save();
  canvas.translate(start.dx, start.dy);
  canvas.rotate(d.direction - math.pi / 2);
  if (tipOnly) {
    canvas.clipRect(Rect.fromLTRB(-18, length - head - 3, 18, length + 10));
  }
  canvas.drawCircle(
      Offset(0, length), 7, Paint()..color = const Color(0xdd12364b));
  canvas.drawCircle(
      Offset(0, length),
      7,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white);
  final shape = Path()
    ..moveTo(-shaft, 0)
    ..lineTo(-shaft, length - head * .82)
    ..lineTo(-head * .56, length - head)
    ..lineTo(0, length)
    ..lineTo(head * .56, length - head)
    ..lineTo(shaft, length - head * .82)
    ..lineTo(shaft, 0)
    ..close();
  if (!tipOnly) canvas.drawShadow(shape, const Color(0xff051628), 4, false);
  _stroke(canvas, shape, const Color(0x88052839), 6);
  _stroke(canvas, shape, Colors.white, 4);
  canvas.drawPath(shape, Paint()..color = color);
  canvas.restore();
}
