import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../config/boat_config.dart';
import '../../../models/boat_model.dart';
import '../../../services/ship_domain_service.dart';
import '../../../types/boat_type.dart';
import '../../../utils/geo_math.dart' show distanceMeters;
import 'camera.dart';
import 'river_palette.dart';
import 'shell.dart';
import 'shell_mesh.dart';

/// 測位点と針路を基準に、漕手の右・艇首・水面からの高さをカメラへ渡す。
class RiverContact {
  RiverContact._(
      this.boat, this.camera, this.origin, this.center, this.meters, this.axis);
  final Boat boat;
  final RiverCamera camera;
  final Offset origin, center, axis;
  final double meters;
  bool get detailed => meters <= 110 && axis != Offset.zero;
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
  List<Offset> _scope() {
    if (axis == Offset.zero) {
      return [
        for (var i = 0; i < 6; i++)
          center + Offset.fromDirection(math.pi / 3 * i, 7)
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
      RiverCamera camera, Boat self, List<Boat> others) {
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
      final angle = other.heading * math.pi / 180;
      final axis = other.heading >= 0 && other.heading < 360
          ? camera.orient(math.sin(angle), math.cos(angle))
          : Offset.zero;
      contacts.add(RiverContact._(other, camera, camera.relative(position), p,
          distanceMeters(camera.origin, position), axis));
    }
    // 同じ画面に複数艇が入るときはカメラの奥から描く。
    return contacts
      ..sort((a, b) => b.depth(0, 0, 0).compareTo(a.depth(0, 0, 0)));
  }
}

List<Rect> drawRiverTraffic(Canvas canvas, RiverCamera camera,
    List<RiverContact> contacts, Offset? tip, Map<BoatType, ShellMesh> meshes) {
  final occupied = <Rect>[
    Rect.fromCenter(center: camera.center, width: 142, height: 148),
    if (tip != null) Rect.fromCircle(center: tip, radius: 20),
  ];
  final outline = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..strokeJoin = StrokeJoin.round
    ..color = RiverPalette.otherLight;
  for (final c in contacts) {
    if (c.scope.length != 6) continue;
    final ring = Path()..addPolygon(c.scope, true);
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
