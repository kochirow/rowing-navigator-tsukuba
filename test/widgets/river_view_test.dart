import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/buildings.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_painter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_view.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/models/channel_lane.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/services/channel_centerline.dart';
import 'package:rowing_navigator/services/channel_lane_resolver.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/geo_math.dart' show distanceMeters;

void main() {
  final axis = ChannelCenterline.fromPolyline(
      const [LatLng(36, 140), LatLng(36.003, 140)])!;
  LatLng at(double along, double cross) =>
      axis.toLatLng(alongMeters: along, crossMeters: cross);
  final resolver = ChannelLaneResolver([
    ChannelLane(
        id: 'up',
        name: 'up',
        direction: LaneDirection.along,
        centerlineId: 'axis',
        points: [at(0, 0), at(300, 0), at(300, 20), at(0, 20)])
  ], centerlines: {
    'axis': axis
  });
  final fix = at(100, 10);
  final boat = Boat(
      boatId: 'self',
      boatType: BoatType.r_1x,
      lat: fix.latitude,
      lng: fix.longitude,
      heading: 0,
      speed: 4,
      accuracy: 3,
      timestamp: DateTime.now());
  final guidance = RowingCourseGuidance.resolve(
      boat: boat,
      laneResolver: resolver,
      now: boat.timestamp,
      available: true,
      excludedAreas: const [])!;
  const map = ColoredBox(key: ValueKey('map'), color: Colors.blue);
  testWidgets('案内が消えると同じ地図を全面に戻し、矢印を消す', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(844, 390);
    addTearDown(tester.view.reset);
    var tapped = false;
    var now = boat.timestamp;
    var horizon = 13.0;
    StaticObstacle bridge(String name, double south) {
      final corners = [
        for (final (x, y) in [(-20, 0), (20, 0), (20, 5), (-20, 5)])
          LatLng(fix.latitude - south + y * .00001, fix.longitude + x * .00001)
      ];
      return StaticObstacle(
          id: name,
          kind: StaticObstacleKind.bridge,
          points: corners,
          bridgeDeck: (name: name, points: corners));
    }

    Future<void> show(bool active, [List<Boat> traffic = const []]) =>
        tester.pumpWidget(MaterialApp(
            home: Stack(fit: StackFit.expand, children: [
          RiverView(
              boat: boat,
              others: traffic,
              predictionClock: () => now,
              warningTimeSeconds: horizon,
              guidance: active ? guidance : null,
              obstacles: [
                bridge('遠い橋', .022),
                bridge('近い橋', .0006),
                bridge('中間の橋', .012),
              ],
              divider: axis.vertices,
              predictions: const {},
              domains: const {},
              map: map,
              onExpand: () => tapped = true),
        ])));
    final finder = find.byKey(map.key!);
    await show(false);
    final assets = await tester.runAsync(RiverBuildings.load);
    expect(assets!.count, greaterThan(0));
    final previous = tester.element(finder);
    await show(true);
    final scene = find.descendant(
        of: find.byKey(const ValueKey('riverScene')),
        matching: find.byType(CustomPaint));
    expect(
        (tester.widget<CustomPaint>(scene).painter as RiverPainter).buildings,
        same(assets));
    expect(finder, findsNothing);
    expect(tester.element(find.byKey(map.key!, skipOffstage: false)),
        same(previous));
    expect(find.byKey(const ValueKey('riverScene')), findsOneWidget);
    expect(find.byKey(const ValueKey('courseArrow')), findsNothing);
    expect(find.text('針路良好'), findsOneWidget);
    expect(find.text('3 km圏の橋   ·   直線距離'), findsOneWidget);
    expect(find.text('近い橋'), findsOneWidget);
    expect(find.text('中間の橋'), findsOneWidget);
    expect(find.text('遠い橋'), findsNothing);
    await tester.tap(find.text('地図'));
    expect(tapped, isTrue);
    final right = at(100, -11);
    final other = Boat(
        boatId: 'four',
        boatType: BoatType.r_4p,
        lat: right.latitude,
        lng: right.longitude,
        heading: 180,
        speed: 4,
        timestamp: boat.timestamp);
    RiverPainter current() =>
        tester.widget<CustomPaint>(scene).painter as RiverPainter;
    await show(true, [other]);
    expect(current().contacts.single.boat.boatType, BoatType.r_4p);
    expect(find.text('近い橋'), findsNothing);
    expect(find.byTooltip('地図'), findsOneWidget);
    final original = current().contacts.single.center!;
    final expected = current().contacts.single.arrival!.center;
    horizon = 18;
    await show(true, [other]);
    expect(current().contacts.single.arrival!.center.latitude,
        lessThan(expected.latitude));
    final moved = at(91, -11);
    await show(true,
        [other.copyWithPosition(lat: moved.latitude, lng: moved.longitude)]);
    expect(current().contacts.single.center!.dy, lessThan(original.dy));
    for (final ms in [3000, 5900]) {
      now = boat.timestamp.add(Duration(milliseconds: ms));
      await show(true, [other]);
      final contact = current().contacts.single;
      final currentPosition = LatLng(contact.boat.lat, contact.boat.lng);
      expect(distanceMeters(right, currentPosition),
          closeTo(other.speed * ms / 1000, .02));
      expect(distanceMeters(currentPosition, contact.arrival!.center),
          closeTo(other.speed * horizon, .02));
      expect(contact.boat.timestamp, other.timestamp);
    }
    now = boat.timestamp.add(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 6));
    expect(current().contacts.single.arrival, isNull);
    expect(current().contacts.single.boat.lat, other.lat);
    now = boat.timestamp.add(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 25));
    expect(current().contacts, isEmpty);
    expect(find.text('近い橋'), findsOneWidget);
    await show(false);
    expect(tester.element(finder), same(previous));
    expect(tester.getSize(finder), const Size(844, 390));
    expect(find.byKey(const ValueKey('riverScene')), findsNothing);
    expect(find.text('針路良好'), findsNothing);
  });
  test('3D表示は横画面、通常配色、案内中に限定する', () {
    bool active(Size size, {bool normal = true}) =>
        showRiverScene(size, normalMap: normal, guidance: guidance);
    expect(active(const Size(390, 844)), isFalse);
    expect(active(const Size(844, 390)), isTrue);
    expect(active(const Size(844, 390), normal: false), isFalse);
    expect(
        showRiverScene(const Size(844, 390), normalMap: true, guidance: null),
        isFalse);
  });
}
