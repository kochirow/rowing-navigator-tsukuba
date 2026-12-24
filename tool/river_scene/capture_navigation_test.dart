import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/config/map_style_config.dart';
import 'package:rowing_navigator/config/risk_evaluator_config.dart';
import 'package:rowing_navigator/features/home_map/prediction_shapes.dart';
import 'package:rowing_navigator/features/home_map/river_3d/bridge_mesh.dart';
import 'package:rowing_navigator/features/home_map/river_3d/buildings.dart';
import 'package:rowing_navigator/features/home_map/river_3d/landscape.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_painter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/shell_mesh.dart';
import 'package:rowing_navigator/features/home_map/widgets/nav_widgets.dart';
import 'package:rowing_navigator/features/home_map/widgets/navigation_status_panel.dart';
import 'package:rowing_navigator/services/collision_risk_evaluator_service.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/services/warning_audio_volume_settings_service.dart';
import 'package:rowing_navigator/theme/app_theme.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/geo_math.dart' show distanceMeters;
import 'package:rowing_navigator/utils/rowing_navigation.dart';

import '../../test/support/river_pass_fixture.dart';

const out = String.fromEnvironment('RIVER_CAPTURE');
const series = bool.fromEnvironment('RIVER_SERIES');
const zoomSeries = bool.fromEnvironment('RIVER_ZOOM');
const shortSide = int.fromEnvironment('RIVER_SHORT', defaultValue: 390);
const longSide = int.fromEnvironment('RIVER_LONG', defaultValue: 844);
const japaneseFont = String.fromEnvironment('RIVER_JP_FONT',
    defaultValue: 'C:/Windows/Fonts/NotoSansJP-VF.ttf');

EdgeInsets _safeArea(Size size) {
  final portrait = size.height > size.width;
  if (size.longestSide <= 667) {
    return portrait ? const EdgeInsets.only(top: 20) : EdgeInsets.zero;
  }
  return portrait
      ? const EdgeInsets.fromLTRB(0, 47, 0, 34)
      : const EdgeInsets.fromLTRB(47, 0, 47, 21);
}

Future<void> fonts() async {
  expect((await BridgeMesh.load()).length, 7);
  expect((await ShellMesh.load()).keys,
      containsAll([BoatType.r_1x, BoatType.r_4p]));
  expect((await RiverBuildings.load()).count, greaterThan(0));
  expect((await RiverLandscape.load())?.landCount, greaterThan(0));
  final dir =
      "${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/";
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(
          Future.value(ByteData.sublistView(File(file).readAsBytesSync())));
    }
    await loader.load();
  }

  await load('MaterialIcons', ['${dir}materialicons-regular.otf']);
  await load('NotoJP', [japaneseFont]);
  await load('Roboto', [
    for (final f in ['regular', 'medium', 'bold', 'black'])
      '${dir}roboto-$f.ttf'
  ]);
}

Widget preview(RiverPassFrame frame, WarningAudioVolume volume, Size size) {
  final safe = _safeArea(size);
  final landscape = size.width > size.height;
  final boat = frame.boat,
      others = frame.others,
      guidance = frame.guidance,
      obstacles = frame.obstacles;
  final now = frame.now.add(const Duration(hours: 9));
  final elapsed = const Duration(minutes: 20, seconds: 5) +
      frame.now.difference(DateTime.utc(2026, 12, 23));
  final predictions = buildPredictionShapes(
    boats: [boat, ...others],
    myBoatId: boat.boatId,
    evalService: CollisionRiskEvaluatorService(),
    warningTimeSeconds: defaultWarningTimeSeconds,
    night: true,
  );
  final theme = buildAppTheme();

  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme.copyWith(
        platform: TargetPlatform.iOS,
        textTheme: theme.textTheme
            .apply(fontFamily: 'Roboto', fontFamilyFallback: const ['NotoJP'])),
    home: MediaQuery(
      data: MediaQueryData(
          size: size, devicePixelRatio: 3, padding: safe, viewPadding: safe),
      child: Scaffold(
          body: Stack(fit: StackFit.expand, children: [
        RiverView(
          predictionClock: () => frame.now,
          onExpand: () {},
          clock: () => now,
          boat: boat,
          others: others,
          guidance: guidance,
          obstacles: obstacles,
          divider: guidance.divider.vertices,
          predictions: predictions.polylines,
          domains: predictions.polygons,
          map: const SizedBox.shrink(),
        ),
        EdgeAlertOverlay(
            selfX: landscape ? firstPersonLandscapeX : .5,
            selfY: firstPersonSelfY,
            alert: null),
        SafeArea(
            child: LayoutBuilder(
                builder: (context, box) =>
                    Stack(alignment: Alignment.center, children: [
                      Align(
                          alignment: Alignment.topLeft,
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (!landscape) const SizedBox(height: 56),
                                ConstrainedBox(
                                    constraints: BoxConstraints(
                                        maxWidth: landscape
                                            ? box.maxWidth * .305
                                            : double.infinity,
                                        maxHeight: box.maxHeight *
                                            (landscape ? .72 : .4)),
                                    child: SingleChildScrollView(
                                      child: NavigationStatusPanel(
                                          paceSeconds:
                                              livePaceSeconds(boat.speed),
                                          distanceMeters:
                                              (elapsed.inMilliseconds *
                                                      boat.speed /
                                                      1000)
                                                  .round(),
                                          spm: 20,
                                          spmMeasurementEnabled: true,
                                          sessionStartedAt:
                                              now.subtract(elapsed),
                                          clock: () => now,
                                          compact: landscape,
                                          portraitCompact: !landscape,
                                          spatial: true,
                                          onLowerLeftChanged: (_) {},
                                          onLowerRightChanged: (_) {},
                                          onLowerReset: () {},
                                          onLowerUndo: () {}),
                                    )),
                              ])),
                      MapActionControls(
                          spatial: true,
                          navigating: true,
                          split: true,
                          watching: false,
                          following: true,
                          showingBoats: false,
                          workoutRunning: false,
                          volume: WarningAudioVolumeMapButton(
                              spatial: true,
                              volume: volume,
                              onChanged: (v) async => volume.value = v,
                              bottomAligned: true),
                          end: EndNavigationButton(
                              spatial: true, onStop: () async {}),
                          toggleBoatList: () {},
                          fitAll: null,
                          toggleTracking: () {},
                          locate: () {},
                          openWorkout: () {},
                          openMenu: () {}),
                      const VoiceMapControl(right: true),
                    ]))),
      ])),
    ),
  );
}

void main() {
  testWidgets('桜川の模擬測位を本体の一人称画面に出力する', (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final oldShadows = debugDisableShadows;
    debugDisableShadows = false;
    try {
      await tester.runAsync(fonts);
      final fixture = (await tester.runAsync(RiverPassFixture.load))!;
      final volume = WarningAudioVolume()..value = .8;
      addTearDown(volume.dispose);
      final log = <String, Object>{};

      Future<void> capture(String name, RiverPassFrame frame,
          {Size size = const Size(844, 390), double zoom = 1}) async {
        expect(showRiverScene(size, normalMap: true, guidance: frame.guidance),
            isTrue,
            reason: '$name: $size');
        tester.view.physicalSize = size * 3;
        final key = GlobalKey();
        await tester.pumpWidget(
            RepaintBoundary(key: key, child: preview(frame, volume, size)));
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);
        final scene = find.byKey(const ValueKey('riverScene'));
        expect(scene, findsOneWidget);
        final paint =
            find.descendant(of: scene, matching: find.byType(CustomPaint));
        RiverPainter current() =>
            tester.widget<CustomPaint>(paint).painter! as RiverPainter;
        // 艇央から短くスワイプし、カメラの実測倍率に合わせて残りの移動量を調整する。
        if (zoom != 1) {
          final center = tester.getTopLeft(scene) + current().camera.center;
          final swipes = ((zoom - 1).abs() / .75).ceil();
          for (var i = 1; i <= swipes; i++) {
            final step = 1 + (zoom - 1) * i / swipes;
            final gesture = await tester.startGesture(center);
            var point = center;
            for (var j = 0; j < 7; j++) {
              final delta = (current().camera.zoom - step) * 100;
              if (delta.abs() < .01) break;
              point += Offset(0, delta.clamp(-22.0, 22.0));
              expect((Offset.zero & size).contains(point), isTrue,
                  reason: name);
              await gesture.moveTo(point);
              await tester.pump(const Duration(milliseconds: 16));
            }
            await gesture.up();
            await tester.pump(const Duration(milliseconds: 16));
            expect(current().camera.zoom, closeTo(step, .001), reason: name);
          }
          await tester.pump(const Duration(seconds: 2));
          await tester.pump(const Duration(milliseconds: 250));
        }
        final painter = current();
        expect(painter.landscape, isNotNull);
        expect(painter.camera.zoom, closeTo(zoom, .001), reason: name);
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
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
        final g = frame.guidance, b = frame.boat, other = frame.others.single;
        final arrow = painter.camera.arrow(g.target);
        final target = painter.camera.project(g.target);
        if (zoomSeries) {
          expect(arrow, isNotNull, reason: name);
          expect(target, isNotNull, reason: name);
          expect((Offset.zero & size).contains(arrow!.tip), isTrue,
              reason: name);
          if (!arrow.clipped) expect(arrow.tip, target, reason: name);
        }
        final contact = painter.contacts.singleOrNull;
        final arrival = contact?.arrival;
        if (!zoomSeries || contact != null) expect(arrival, isNotNull);
        final reach = arrival == null
            ? null
            : distanceMeters(LatLng(other.lat, other.lng), arrival.center);
        if (arrival != null) {
          expect(reach, closeTo(other.speed * advanceWarningLeadSeconds, .05));
          expect(arrival.scope, hasLength(6));
        }
        log[name] = {
          if (zoomSeries) ...{
            'size': [size.width, size.height],
            'cameraZoom': painter.camera.zoom,
            'clipped': arrow!.clipped,
            'arrowTip': [arrow.tip.dx, arrow.tip.dy],
            'projectedTarget': [target!.dx, target.dy],
            'contactVisible': contact?.center != null &&
                (Offset.zero & size).contains(contact!.center!),
          },
          'time': frame.now.toIso8601String(),
          'own': b.boatType.displayLabel,
          'leg': g.laneLabel,
          'opposite': g.oppositeLaneLabel,
          'lat': b.lat,
          'lng': b.lng,
          'heading': b.heading,
          'speed': b.speed,
          'contact': other.boatType.displayLabel,
          'contactLat': other.lat,
          'contactLng': other.lng,
          'contactHeading': other.heading,
          'contactSpeed': other.speed,
          'predictionSeconds': advanceWarningLeadSeconds,
          'arrivalLat': arrival?.center.latitude,
          'arrivalLng': arrival?.center.longitude,
          'arrivalMeters': reach,
          'distance': distanceMeters(
              LatLng(b.lat, b.lng), LatLng(other.lat, other.lng)),
          'targetLat': g.target.latitude,
          'targetLng': g.target.longitude,
          'correction': g.correctionDegrees,
          'status': g.status.name,
        };
        await tester.pumpWidget(const SizedBox.shrink());
      }

      for (final returning in [false, true]) {
        final id = returning ? 'return' : 'outbound';
        final passing = fixture.frame(aft: 0, returning: returning);
        final alert = fixture.frame(
            aft: 8, returning: returning, headingOffset: returning ? -55 : 55);
        if (zoomSeries) {
          final caution = fixture.frame(
              aft: 0,
              returning: returning,
              headingOffset: returning ? -30 : 30);
          expect(passing.guidance.status, CourseStatus.onCourse);
          expect(caution.guidance.status, CourseStatus.caution);
          expect(alert.guidance.status, CourseStatus.correct);
          final wide = Size(longSide.toDouble(), shortSide.toDouble());
          for (final size in [wide, wide.flipped]) {
            final view = size == wide ? 'landscape' : 'portrait';
            for (final (suffix, zoom) in const [
              ('', 1.0),
              ('-min', .75),
              ('-135', 1.35),
              ('-200', 2.0),
              ('-275', 2.75),
              ('-max', 3.5),
            ]) {
              await capture('$view-$id$suffix', passing,
                  size: size, zoom: zoom);
              await capture('$view-$id-caution$suffix', caution,
                  size: size, zoom: zoom);
              await capture('$view-$id-alert$suffix', alert,
                  size: size, zoom: zoom);
            }
          }
        }
        if (!zoomSeries || series) {
          await capture(id, passing);
          await capture('$id-alert', alert);
        }
        if (series) {
          for (var aft = -8; aft <= 18; aft++) {
            await capture('$id-${aft + 8}',
                fixture.frame(aft: aft, returning: returning));
          }
        }
      }
      await tester.runAsync(() async {
        File('$out/frames.json')
            .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(log));
      });
    } finally {
      debugDisableShadows = oldShadows;
    }
  }, skip: out.isEmpty, timeout: const Timeout(Duration(minutes: 3)));
}
