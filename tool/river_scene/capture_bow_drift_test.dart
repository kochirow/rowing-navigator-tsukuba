import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/services/warning_audio_volume_settings_service.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/geo_math.dart';

import '../../test/support/river_pass_fixture.dart';
import 'capture_navigation_test.dart' as nav;

const _fps = int.fromEnvironment('RIVER_FPS', defaultValue: 24);

/// 銭亀橋下流の往路1×。2秒間直進し、バウサイド優勢を左旋回で模擬する。
/// 4 m/s で進み、11秒かけて対地進路を19.8度左へ振った後はその針路を保つ。
Iterable<RiverPassFrame> _drift(RiverPassFixture fixture) sync* {
  var position = const LatLng(36.076680923703066, 140.195444765838);
  double heading(double t) => 281.323806 - 1.8 * (t - 2).clamp(0, 11);
  const speed = 4.0;
  final start = DateTime.utc(2026, 12, 23);
  for (var i = 0; i < 16 * _fps; i++) {
    final t = i / _fps;
    final boat = Boat(
        boatId: 'self',
        boatType: BoatType.r_1x,
        lat: position.latitude,
        lng: position.longitude,
        heading: heading(t),
        speed: speed,
        timestamp: start.add(Duration(microseconds: (t * 1e6).round())),
        accuracy: 2);
    final frame = fixture.atFix(boat);
    if (frame == null) throw StateError('案内休止 ${t}s');
    yield frame;
    position = computeOffset(position, speed / _fps, heading(t + .5 / _fps));
  }
}

void main() {
  testWidgets('バウサイド優勢で往復境界へ寄る1×を連続撮影する', (tester) async {
    const size = Size(844, 390);
    const out = nav.out;
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * 3;
    addTearDown(tester.view.reset);
    final oldShadows = debugDisableShadows;
    debugDisableShadows = false;
    try {
      await tester.runAsync(nav.fonts);
      final fixture = (await tester.runAsync(RiverPassFixture.load))!;
      final volume = WarningAudioVolume()..value = .8;
      addTearDown(volume.dispose);
      final key = GlobalKey();
      final states = <CourseStatus>[];
      final log = <Map<String, Object>>[];
      for (final frame in _drift(fixture)) {
        final i = log.length;
        final boat = frame.boat, g = frame.guidance;
        final pos = LatLng(boat.lat, boat.lng);
        final distance = g.divider.project(pos).crossMeters;
        expect(distance, isPositive);
        if (states.lastOrNull != g.status) states.add(g.status);
        await tester.pumpWidget(
            RepaintBoundary(key: key, child: nav.preview(frame, volume, size)));
        await tester.pump(Duration(microseconds: (1e6 / _fps).round()));
        final name = 'frame-${i.toString().padLeft(4, '0')}';
        final painter = await nav.recordScene(tester, key, name, size, 1.35);
        expect(painter.guidance, same(g));
        expect(
            (Offset.zero & size).contains(painter.camera.arrow(g.target)!.tip),
            isTrue);
        log.add({
          'seconds': i / _fps,
          'lat': boat.lat,
          'lng': boat.lng,
          'speed': boat.speed,
          'heading': boat.heading,
          'dividerMeters': distance,
          'correction': g.correctionDegrees,
          'status': g.status.name,
        });
      }
      await tester.runAsync(() async {
        File('$out/frames.json').writeAsStringSync(jsonEncode(log));
      });
      expect(states,
          [CourseStatus.onCourse, CourseStatus.caution, CourseStatus.correct]);
      expect(log.last['dividerMeters'], inInclusiveRange(3, 5.5));
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      debugDisableShadows = oldShadows;
    }
  }, skip: nav.out.isEmpty, timeout: const Timeout(Duration(minutes: 8)));
}
