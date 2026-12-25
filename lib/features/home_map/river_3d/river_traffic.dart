import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../config/boat_config.dart';
import '../../../config/risk_evaluator_config.dart';
import '../../../models/boat_model.dart';
import '../../../services/collision_risk_evaluator_service.dart';
import '../../../services/ship_domain_service.dart';
import '../../../types/boat_type.dart';
import '../../../utils/geo_math.dart' show distanceMeters;
import 'camera.dart';
import 'river_palette.dart';
import 'river_path.dart';
import 'shell.dart';
import 'shell_mesh.dart';

/// 測位点と針路を基準に、漕手の右・艇首・水面からの高さをカメラへ渡す。
class RiverContact {
  RiverContact._(this.boat, this.camera, this.origin, this.center, this.meters,
      this.axis, this.arrival, this.fresh);
  final Boat boat;
  final bool fresh;
  final RiverCamera camera;
  final Offset origin, axis;
  // 画角外から進入する予測だけが見える艇には現在位置の印を描かない。
  final Offset? center;
  final double meters;
  final RiverArrival? arrival;
  bool get detailed => center != null && meters <= 110 && axis != Offset.zero;
  late final _body =
      boatConfigs.byBoatType(boat.boatType).shipDomainParams.shipBodyParam;
  double get halfLength => _body.h / 2;
  Offset get bow => project(0, halfLength, 0);
  double _forward(double side, double forward) =>
      origin.dy - axis.dx * side + axis.dy * forward;
  double depth(double side, double forward, double height) =>
      camera.depthAt(_forward(side, forward), height);
  Offset project(double side, double forward, double height) => camera.local(
      origin.dx + axis.dy * side + axis.dx * forward,
      _forward(side, forward),
      height);

  // 船体と同じ時点の位置から、本体の船体領域6頂点を再投影する。
  late final List<Offset> scope = _scope();
  late final Path? outline =
      scope.length == 6 ? (Path()..addPolygon(scope, true)) : null;

  List<Offset> _scope() {
    final point = center;
    if (point == null) return const [];
    if (axis == Offset.zero) {
      return [
        for (var i = 0; i < 6; i++)
          point + Offset.fromDirection(math.pi / 3 * i, 7)
      ];
    }
    final points = ShipDomainService().getShipDomainPoints(
        LatLng(boat.lat, boat.lng), boat.heading, _body.h, _body.w, _body.s);
    return [
      for (final point in points)
        if (camera.project(point) case final p?) p
    ];
  }

  static List<RiverContact> visible(
      RiverCamera camera, Boat self, List<Boat> others,
      {double warningTimeSeconds = advanceWarningLeadSeconds, DateTime? now}) {
    final contacts = <RiverContact>[];
    final at = now ?? self.timestamp;
    for (final fix in others) {
      final age = at.difference(fix.serverUpdatedAt ?? fix.timestamp);
      if (fix.boatId == self.boatId ||
          age > const Duration(seconds: boatStaleTimeoutSeconds) ||
          !fix.lat.isFinite ||
          !fix.lng.isFinite ||
          fix.lat.abs() > 90 ||
          fix.lng.abs() > 180) {
        continue;
      }
      final fresh = age < const Duration(seconds: boatPredictionTimeoutSeconds);
      // 受信時刻は MessageService が補正済み。安全判定と同じ時点まで進めてから両方の六角形を投影する。
      final moving = fresh &&
          fix.heading >= 0 &&
          fix.heading < 360 &&
          fix.speed.isFinite &&
          ShipDomainService.headingIsReliable(fix);
      final other = moving && age > Duration.zero
          ? RiverArrival._evaluator.extrapolateToNow(fix, now: at)
          : fix;
      final position = LatLng(other.lat, other.lng);
      final origin = camera.relative(position);
      final p = camera.project(position);
      final center = p != null &&
              p.isFinite &&
              (Offset.zero & camera.size).inflate(8).contains(p)
          ? p
          : null;
      final angle = other.heading * math.pi / 180;
      final axis = other.heading >= 0 && other.heading < 360
          ? camera.orient(math.sin(angle), math.cos(angle))
          : Offset.zero;
      // 画面外では、最大移動量と排他領域の外接円が視野に届く艇だけを精査する。
      if (center == null &&
          (!moving ||
              !camera.inFrustum(
                  origin,
                  other.speed * maxWarningTimeSeconds +
                      ShipDomainService.effectiveExclusiveRadius(other,
                          headingReliable: true)))) {
        continue;
      }
      final arrival =
          moving ? RiverArrival.predict(other, warningTimeSeconds) : null;
      if (center == null && !(arrival?.intersects(camera) ?? false)) continue;
      contacts.add(RiverContact._(other, camera, origin, center,
          distanceMeters(camera.origin, position), axis, arrival, fresh));
    }
    // 同じ画面に複数艇が入るときはカメラの奥から描く。
    return contacts
      ..sort((a, b) => b.depth(0, 0, 0).compareTo(a.depth(0, 0, 0)));
  }
}

/// 自艇の掃引外形と同じ予測時間・艇種別の排他領域を使う。
class RiverArrival {
  RiverArrival._(this.center, this.scope, this.rails);
  final LatLng center;
  final List<LatLng> scope;
  final List<(LatLng, LatLng)> rails;
  static final _evaluator = CollisionRiskEvaluatorService();

  static RiverArrival? predict(Boat boat, double warningTimeSeconds) {
    final speed = boat.speed;
    if (!speed.isFinite || speed <= 0) return null;
    final horizon = warningTimeSeconds.isFinite
        ? warningTimeSeconds.clamp(minWarningTimeSeconds, maxWarningTimeSeconds)
        : advanceWarningLeadSeconds;
    final distance =
        math.max(_evaluator.getStoppingDistance(boat), speed * horizon);
    if (!distance.isFinite) return null;
    final predicted = _evaluator.predictPosition(boat, distance / speed);
    final service = ShipDomainService();
    List<LatLng> boundary(Boat b) =>
        service.getShipDomains(b, headingReliable: true).exclusiveDomain.points;
    final start = boundary(boat), end = boundary(predicted);
    // 直進する六角形の掃引外形は平行な2辺。到達域と重なる部分は実線に任せる。
    return RiverArrival._(LatLng(predicted.lat, predicted.lng), end,
        [(start[2], end[2]), (start[4], end[4])]);
  }

  bool intersects(RiverCamera camera) {
    bool crosses(List<LatLng> line) =>
        riverPath(camera, line, clipMargin: 0).computeMetrics().isNotEmpty;
    return crosses([...scope, scope.first]) ||
        rails.any((rail) => crosses([rail.$1, rail.$2]));
  }

  Rect? paint(Canvas canvas, RiverCamera camera) {
    final dashed = Path();
    for (final (a, b) in rails) {
      for (final metric in riverPath(camera, [a, b]).computeMetrics()) {
        for (var d = 0.0; d < metric.length; d += 11) {
          dashed.addPath(metric.extractPath(d, d + 5.5), Offset.zero);
        }
      }
    }
    final outline =
        riverPath(camera, [...scope, scope.first], gapAtMidpoint: true);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // 橋桁や水際の明るい部分と重なっても輪郭を残す。
    canvas.drawPath(
        dashed,
        pen
          ..strokeWidth = 2.1
          ..color = const Color(0x66203946));
    canvas.drawPath(
        dashed,
        pen
          ..strokeWidth = 1.05
          ..color = RiverPalette.otherLight.withValues(alpha: .79));
    canvas.drawPath(
        outline,
        pen
          ..strokeWidth = 3.6
          ..color = const Color(0x99203946));
    canvas.drawPath(
        outline,
        pen
          ..strokeWidth = 1.8
          ..color = const Color(0xffb6ffda));
    final bounds = outline.getBounds();
    return bounds.isEmpty ? null : bounds.inflate(4);
  }
}

List<Rect> drawRiverTraffic(Canvas canvas, RiverCamera camera,
    List<RiverContact> contacts, Offset? tip, Map<BoatType, ShellMesh> meshes) {
  final occupied = <Rect>[
    if (tip != null) Rect.fromCircle(center: tip, radius: 20),
  ];
  final outline = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..strokeJoin = StrokeJoin.round
    ..color = RiverPalette.otherLight;
  for (final c in contacts) {
    final target = c.arrival?.paint(canvas, camera);
    if (target != null) occupied.add(target);
  }
  for (final c in contacts) {
    final ring = c.outline;
    if (ring == null) continue;
    canvas.drawPath(ring, outline);
    occupied.add(ring.getBounds().inflate(5));
    if (!c.detailed) continue;
    final mesh = meshes[c.boat.boatType];
    if (mesh == null) {
      drawRiverShell(canvas, c.project, c.boat.boatType);
    } else {
      mesh.draw(canvas, c.project, c.depth, c.axis);
    }
  }
  return occupied;
}
