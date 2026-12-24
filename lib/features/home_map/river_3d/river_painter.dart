import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../models/boat_model.dart';
import '../../../models/static_obstacle_model.dart';
import '../../../services/rowing_course_guidance.dart';
import '../../../theme/hazard_palette.dart';
import '../../../types/boat_type.dart';
import 'banks.dart';
import 'bridge_mesh.dart';
import 'buildings.dart';
import 'camera.dart';
import 'course_arrow.dart';
import 'heading_dots.dart';
import 'landscape.dart';
import 'river_palette.dart';
import 'river_path.dart';
import 'river_traffic.dart';
import 'river_lanes.dart';
import 'shell_mesh.dart';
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
      required this.landscape,
      required this.meshes,
      this.bridges = const {},
      required this.structures,
      required this.predictions,
      required this.domains});
  final Boat boat;
  final RiverCamera camera;
  final List<RiverContact> contacts;
  // 案内区間外の外観プレビューでは航路・レーン・矢印を描かない。
  final RowingCourseGuidance? guidance;
  final Map<String, BridgeMesh> bridges;
  final Rect trafficBounds, laneBounds;
  final TextStyle? trafficStyle;
  final List<LatLng> divider;
  final List<StaticObstacle> nearby;
  final List<StaticObstacle> shores;
  final RiverBuildings? buildings;
  final RiverLandscape? landscape;
  final Map<BoatType, ShellMesh> meshes;
  final List<NearbyStructure> structures;
  final Set<Polyline> predictions;
  final Set<Polygon> domains;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    _surface(canvas, camera);
    final course = guidance;
    final palette = RiverPalette(course?.status ?? CourseStatus.onCourse);
    final lanes = divider.isEmpty || course == null
        ? const <RiverLane>[]
        : RiverLane.visible(camera, course);
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, camera.horizonY, size.width, size.height));
    for (final lane in lanes) {
      lane.paintWater(canvas);
    }
    canvas.restore();
    // 先に水面を描き、進路が岸に向いたときも陸地や橋の上に点線を重ねない。
    final shell = RiverShellProjection(boat.boatType, camera);
    final heading = drawHeadingDots(canvas, shell);
    landscape?.paintLand(canvas, camera);
    drawRiverBanks(canvas, camera, shores, landExtent: landscape?.extent);
    if (buildings case final town?) drawTownscape(canvas, camera, town);
    landscape?.paintStructures(canvas, camera);
    if (course != null) {
      final path = riverPath(camera, course.route);
      // 濃紺の縁でマゼンタの航路線と緑の水面を分ける。
      _stroke(canvas, path, RiverPalette.courseRim.withValues(alpha: .84), 5.5);
      _stroke(canvas, path, palette.route, 2.8);
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(
          0, camera.local(0, -210, 0).dy, size.width, size.height));
      _stroke(canvas, riverPath(camera, divider), const Color(0xeaffffff), 2.4,
          dashed: true);
      canvas.restore();
    }
    for (final area in nearby) {
      if (area.points.length < 3) continue;
      final shore = area.kind == StaticObstacleKind.shore;
      final points = shore ? area.points.take(2).toList() : area.points;
      final outline = riverPath(camera, points, closed: !shore);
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
    drawStructures(canvas, camera, structures, bridges: bridges);
    for (final area in domains) {
      final color = palette.selfPrediction(
          area.polygonId.value, boat.boatId, area.strokeColor);
      if (color != null) {
        _stroke(
            canvas, riverPath(camera, area.points, closed: true), color, 1.4);
      }
    }
    for (final line in predictions) {
      final color = palette.selfPrediction(
          line.polylineId.value, boat.boatId, line.color);
      if (color != null) {
        _stroke(canvas, riverPath(camera, line.points), color, 1.5,
            dashed: line.patterns.isNotEmpty);
      }
    }
    final arrow = course == null ? null : camera.arrow(course.target);
    final occupied =
        drawRiverTraffic(canvas, camera, contacts, arrow?.tip, meshes);
    occupied.add(heading);
    occupied.add(shell.bounds.inflate(6));
    drawShellWake(canvas, shell, boat.speed);
    // 測位点と目標点を結ぶ線のうち艇首までの区間を空け、艇体を見せる。
    Offset? shaft;
    if (arrow != null) {
      final delta = arrow.tip - arrow.start;
      final room = shell.bounds.bottom - camera.center.dy + 4;
      shaft = arrow.start + delta * (room / delta.distance).clamp(0.0, .55);
      if (!arrow.clipped) {
        drawCourseArrow(canvas, shaft, arrow.tip, palette.arrow);
      }
    }
    final mesh = meshes[boat.boatType];
    if (mesh == null) {
      drawRiverShell(canvas, shell.project, boat.boatType);
    } else {
      mesh.draw(canvas, shell.project, shell.depth, const Offset(0, 1));
    }
    // 拡大時は短くした矢印を前面に出し、艇首やオールに隠れるのを防ぐ。
    if (arrow != null &&
        shaft != null &&
        (arrow.clipped || shell.bounds.inflate(24).contains(arrow.tip))) {
      drawCourseArrow(canvas, shaft, arrow.tip, palette.arrow,
          tipOnly: !arrow.clipped, clipped: arrow.clipped);
    }
    if (arrow != null) {
      occupied.add(Rect.fromPoints(arrow.start, arrow.tip).inflate(15));
    }
    if (laneBounds.height >= 26) {
      for (final lane in lanes) {
        // 斜めに横切るレーンでは艇尾側にも標識用の余白を探す。
        final box = lane.labelBox(laneBounds, occupied) ??
            lane.labelBox(
                Rect.fromLTRB(trafficBounds.left, trafficBounds.top + 12,
                    trafficBounds.right, laneBounds.top),
                occupied);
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
      oldDelegate.camera.zoom != camera.zoom ||
      oldDelegate.boat != boat ||
      oldDelegate.contacts != contacts ||
      oldDelegate.trafficStyle != trafficStyle ||
      oldDelegate.guidance != guidance ||
      oldDelegate.divider != divider ||
      oldDelegate.nearby != nearby ||
      oldDelegate.shores != shores ||
      oldDelegate.buildings != buildings ||
      oldDelegate.landscape != landscape ||
      oldDelegate.meshes != meshes ||
      oldDelegate.bridges != bridges ||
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
          Color(0xffb6d5e1),
          Color(0xff285c78),
          Color(0xff193d5a),
        ], const [
          0,
          .40,
          1
        ]));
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
