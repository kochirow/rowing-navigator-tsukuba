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
import 'package:rowing_navigator/features/home_map/river_3d/buildings.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_painter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/shell_mesh.dart';
import 'package:rowing_navigator/features/home_map/widgets/nav_widgets.dart';
import 'package:rowing_navigator/features/home_map/widgets/navigation_status_panel.dart';
import 'package:rowing_navigator/services/collision_risk_evaluator_service.dart';
import 'package:rowing_navigator/services/warning_audio_volume_settings_service.dart';
import 'package:rowing_navigator/theme/app_theme.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/geo_math.dart' show distanceMeters;
import 'package:rowing_navigator/utils/rowing_navigation.dart';

import '../../test/support/river_pass_fixture.dart';

const out = String.fromEnvironment('RIVER_CAPTURE');
const series = bool.fromEnvironment('RIVER_SERIES');
const japaneseFont = String.fromEnvironment('RIVER_JP_FONT',
    defaultValue: 'C:/Windows/Fonts/NotoSansJP-VF.ttf');
const size = Size(844, 390);
const safe = EdgeInsets.fromLTRB(47, 0, 47, 21);

Future<void> fonts() async {
  expect((await ShellMesh.load()).keys,
      containsAll([BoatType.r_1x, BoatType.r_4p]));
  expect((await RiverBuildings.load()).count, greaterThan(0));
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

Widget preview(RiverPassFrame frame, WarningAudioVolume volume) {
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
      data: const MediaQueryData(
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
        const EdgeAlertOverlay(
            selfX: firstPersonLandscapeX, selfY: firstPersonSelfY, alert: null),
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
                                ConstrainedBox(
                                    constraints: BoxConstraints(
                                        maxWidth: box.maxWidth * .305,
                                        maxHeight: box.maxHeight * .72),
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
                                          compact: true,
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
    tester.view.physicalSize = size * 3;
    addTearDown(tester.view.reset);
    final oldShadows = debugDisableShadows;
    debugDisableShadows = false;
    try {
      await tester.runAsync(fonts);
      final fixture = (await tester.runAsync(RiverPassFixture.load))!;
      final volume = WarningAudioVolume()..value = .8;
      addTearDown(volume.dispose);
      final log = <String, Object>{};

      Future<void> capture(String name, RiverPassFrame frame) async {
        final key = GlobalKey();
        await tester.pumpWidget(
            RepaintBoundary(key: key, child: preview(frame, volume)));
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('riverScene')), findsOneWidget);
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
        final paint = find.descendant(
            of: find.byKey(const ValueKey('riverScene')),
            matching: find.byType(CustomPaint));
        final painter =
            tester.widget<CustomPaint>(paint).painter! as RiverPainter;
        final arrival = painter.contacts.single.arrival!;
        final reach =
            distanceMeters(LatLng(other.lat, other.lng), arrival.center);
        expect(reach, closeTo(other.speed * advanceWarningLeadSeconds, .05));
        expect(arrival.scope, hasLength(6));
        log[name] = {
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
          'arrivalLat': arrival.center.latitude,
          'arrivalLng': arrival.center.longitude,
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
        await capture(id, fixture.frame(aft: 0, returning: returning));
        await capture(
            '$id-alert',
            fixture.frame(
                aft: 8,
                returning: returning,
                headingOffset: returning ? -55 : 55));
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
