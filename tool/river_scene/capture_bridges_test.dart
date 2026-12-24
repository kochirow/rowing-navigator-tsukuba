// flutter test --dart-define=RIVER_CAPTURE=build/bridge-shots tool/river_scene/capture_bridges_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/river_3d/bridge_mesh.dart';
import 'package:rowing_navigator/features/home_map/river_3d/buildings.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/landscape.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_painter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_view.dart';
import 'package:rowing_navigator/features/home_map/river_3d/shell_mesh.dart';
import 'package:rowing_navigator/features/home_map/river_3d/structures.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/services/static_obstacle_index.dart';
import 'package:rowing_navigator/services/warning_audio_volume_settings_service.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/geo_math.dart'
    show computeOffset, distanceMeters;

import '../../test/support/river_pass_fixture.dart';
import 'capture_navigation_test.dart' show fonts, out, preview;

const _size = Size(844, 390);
const _zoom = 1.35;
// 本体のレーン中央で採った測位と艇首方位。漕手から橋が見える位置を選ぶ。
const _fixes = {
  'suigo': (LatLng(36.07403445369425, 140.2063351697981), 99.191),
  'nioi': (LatLng(36.07665288952092, 140.19832593837296), 265.625),
  'zenigame': (LatLng(36.07758813346918, 140.19164236148143), 129.933),
  'tsuchiura': (LatLng(36.07837810070616, 140.1904562751617), 126.633),
  'gakuen': (LatLng(36.08687373516795, 140.18038727627547), 153.139),
};

// 案内が成立しない区間の外観は登録橋面の中央を基準にする。
const _outside = {'railway': 108.0, 'sakuragawa': 110.0};

LatLng _center(RiverStructure deck) {
  final corners = deck.points.take(4);
  return LatLng(corners.fold<double>(0, (s, p) => s + p.latitude) / 4,
      corners.fold<double>(0, (s, p) => s + p.longitude) / 4);
}

RiverPainter _scenery(Boat boat, RiverPassFixture fixture,
    List<RiverStructure> objects, Map<String, BridgeMesh> bridges) {
  final origin = LatLng(boat.lat, boat.lng);
  final index = StaticObstacleIndex(
      fixture.obstacles.where((o) => o.isVisibleOnNavigationMap).toList());
  final shores = index.obstacles.where((o) {
    final segment = o.shoreline;
    return segment != null &&
        (distanceMeters(origin, segment.$1) <= structureRadiusKm * 1000 ||
            distanceMeters(origin, segment.$2) <= structureRadiusKm * 1000);
  }).toList();
  return RiverPainter(
      boat: boat,
      camera: RiverCamera(
          origin: origin, heading: boat.heading, size: _size, zoom: _zoom),
      contacts: const [],
      trafficStyle: null,
      trafficBounds: Rect.zero,
      laneBounds: Rect.zero,
      guidance: null,
      divider: const [],
      nearby: index.query(origin, 250),
      shores: shores,
      buildings: RiverBuildings.cached,
      landscape: RiverLandscape.cached,
      meshes: ShellMesh.cached,
      bridges: bridges,
      structures: structuresInRange(origin, objects),
      predictions: const {},
      domains: const {});
}

Widget _outsideView(RiverPainter painter, String label) => Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(fit: StackFit.expand, children: [
      CustomPaint(painter: painter),
      Positioned(
          left: 16,
          top: 16,
          child: DecoratedBox(
              decoration: const BoxDecoration(
                  color: Color(0xe6152938),
                  borderRadius: BorderRadius.all(Radius.circular(18))),
              child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Text(label,
                      style: const TextStyle(
                          fontFamily: 'NotoJP',
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: Colors.white)))))
    ]));

Future<RiverPainter> _zoomIn(WidgetTester tester) async {
  final scene = find.byKey(const ValueKey('riverScene'));
  expect(scene, findsOneWidget);
  final paint = find.descendant(of: scene, matching: find.byType(CustomPaint));
  RiverPainter current() =>
      tester.widget<CustomPaint>(paint).painter! as RiverPainter;
  final center = tester.getTopLeft(scene) + current().camera.center;
  final gesture = await tester.startGesture(center);
  var at = center;
  for (int i = 0; i < 5; i++) {
    final delta = (current().camera.zoom - _zoom) * 100;
    if (delta.abs() < .01) break;
    at += Offset(0, delta.clamp(-22.0, 22.0));
    await gesture.moveTo(at);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(milliseconds: 250));
  expect(current().camera.zoom, closeTo(_zoom, .001));
  return current();
}

void main() {
  testWidgets('桜川の7橋を本体の描画で保存する', (tester) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = _size * 3;
    addTearDown(tester.view.reset);
    final shadows = debugDisableShadows;
    debugDisableShadows = false;
    try {
      await tester.runAsync(fonts);
      final fixture = (await tester.runAsync(RiverPassFixture.load))!;
      final volume = WarningAudioVolume()..value = .8;
      addTearDown(volume.dispose);
      final objects = riverStructures(fixture.obstacles);
      final bridges = (await tester.runAsync(BridgeMesh.load))!;
      final samples = {
        for (final entry in _outside.entries)
          entry.key: (
            computeOffset(
                _center(
                    objects.singleWhere((o) => o.id == 'bridge_${entry.key}')),
                35,
                entry.value),
            entry.value
          ),
        ..._fixes,
        // 復路中心線と地理院の陸域が重なる地点では、水面からの外観も別に撮影する。
        'gakuen-water': (const LatLng(36.086875, 140.180604), 145.0),
      };
      for (final entry in samples.entries) {
        final name = entry.key;
        final (origin, heading) = entry.value;
        final boat = Boat(
            boatId: 'self',
            boatType: BoatType.r_1x,
            lat: origin.latitude,
            lng: origin.longitude,
            heading: heading,
            speed: 4,
            accuracy: 2,
            timestamp: DateTime.utc(2026, 12, 23));
        final sceneryOnly = name == 'gakuen-water';
        final frame = sceneryOnly ? null : fixture.atFix(boat);
        final key = GlobalKey();
        expect(
            showRiverScene(_size, normalMap: true, guidance: frame?.guidance),
            _fixes.containsKey(name),
            reason: name);
        final RiverPainter painter;
        if (frame == null) {
          painter = _scenery(boat, fixture, objects, bridges);
          await tester.pumpWidget(RepaintBoundary(
              key: key,
              child: _outsideView(
                  painter, sceneryOnly ? '外観プレビュー｜学園大橋' : '外観プレビュー｜案内区間外')));
        } else {
          expect(frame.guidance.status, CourseStatus.onCourse, reason: name);
          await tester.pumpWidget(
              RepaintBoundary(key: key, child: preview(frame, volume, _size)));
          await tester.pump(const Duration(milliseconds: 250));
          painter = await _zoomIn(tester);
          expect(painter.camera.arrow(frame.guidance.target), isNotNull);
        }
        expect(painter.landscape, isNotNull);
        expect(painter.buildings?.footprintCount, greaterThan(0));
        final bridgeId = sceneryOnly ? 'bridge_gakuen' : 'bridge_$name';
        final deck =
            painter.structures.singleWhere((s) => s.object.id == bridgeId);
        final model = painter.bridges[deck.object.id];
        expect(model, isNotNull, reason: name);
        final center = painter.camera.project(_center(deck.object), 5);
        expect(center, isNotNull, reason: name);
        expect((Offset.zero & _size).contains(center!), isTrue, reason: name);
        final probe = ui.PictureRecorder();
        final matched = model!.draw(
            Canvas(probe), painter.camera, deck.object.points, deck.meters);
        probe.endRecording().dispose();
        expect(matched, isTrue, reason: name);
        expect(model.vertexCountAt(deck.meters), model.vertexCount);
        debugPrint(
            '$name ${deck.object.name}: ${deck.meters.toStringAsFixed(1)} m / ${frame?.guidance.status.name ?? '外観プレビュー'}');
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 3);
          try {
            final png =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$out/$name.png')
              ..createSync(recursive: true)
              ..writeAsBytesSync(png.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
        await tester.pumpWidget(const SizedBox.shrink());
      }
    } finally {
      debugDisableShadows = shadows;
    }
  }, skip: out.isEmpty, timeout: const Timeout(Duration(minutes: 3)));
}
