import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/buildings.dart';
import 'package:rowing_navigator/features/home_map/river_3d/landscape.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_painter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_view.dart';
import 'package:rowing_navigator/features/home_map/river_3d/shell_mesh.dart';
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
  testWidgets('縦横の回転、拡大・縮小、地図復帰で測位と進路、他艇の予測を保つ', (tester) async {
    expect(
        showRiverScene(const Size(844, 390),
            normalMap: true, guidance: null, neutral: true),
        isTrue);
    expect(
        showRiverScene(const Size(844, 390),
            normalMap: false, guidance: null, neutral: true),
        isFalse);
    await tester.runAsync(RiverBuildings.load);
    await tester.runAsync(RiverLandscape.load);
    await tester.runAsync(ShellMesh.load);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final right = at(100, -11);
    final peer = Boat(
        boatId: 'peer',
        boatType: BoatType.r_4p,
        lat: right.latitude,
        lng: right.longitude,
        heading: 180,
        speed: 4.4,
        timestamp: boat.timestamp);
    var opened = false;
    Future<void> show(bool active, {bool neutral = false}) =>
        tester.pumpWidget(MaterialApp(
          home: RiverView(
            boat: boat,
            others: [peer],
            predictionClock: () => boat.timestamp,
            guidance: active ? guidance : null,
            neutral: neutral,
            paused: neutral ? 'レーン確認中' : null,
            obstacles: const [],
            divider: axis.vertices,
            predictions: const {},
            domains: const {},
            map: map,
            onExpand: () => opened = true,
          ),
        ));
    final scene = find.descendant(
        of: find.byKey(const ValueKey('riverScene')),
        matching: find.byType(CustomPaint));
    RiverPainter current() =>
        tester.widget<CustomPaint>(scene).painter! as RiverPainter;
    await show(true);
    final before = current();
    final target = before.camera.arrow(guidance.target)!;
    expect(before.camera.zoom, 1);
    expect(
        before.contacts.single.scope
            .every((Offset.zero & before.camera.size).contains),
        isTrue);
    final touch = find.byKey(const ValueKey('shellZoom'));
    expect(tester.getCenter(touch), before.camera.center);
    // tester.dragの最初の20pxでジェスチャーが確定し、続く35pxで135%になる。
    await tester.drag(touch, const Offset(0, -55));
    await tester.pump();
    final enlarged = current();
    expect(enlarged.camera.zoom, closeTo(1.35, .001));
    expect(find.text('表示倍率 135%'), findsOneWidget);
    final arrow = enlarged.camera.arrow(guidance.target)!;
    expect(arrow.start, target.start);
    expect((arrow.tip - arrow.start).distance,
        closeTo((target.tip - target.start).distance * 1.35, .001));
    final contact = enlarged.contacts.single;
    final original = before.contacts.single;
    expect(contact.scope.length, 6);
    for (var i = 0; i < contact.scope.length; i++) {
      final expected = target.start + (original.scope[i] - target.start) * 1.35;
      expect((contact.scope[i] - expected).distance, lessThan(.001));
    }
    void expectSameNavigation(RiverPainter view) {
      expect(view.camera.origin, fix);
      expect(view.boat.heading, boat.heading);
      expect(view.guidance?.target, guidance.target);
      expect(view.guidance?.correctionDegrees, guidance.correctionDegrees);
      expect(view.camera.relative(guidance.target),
          before.camera.relative(guidance.target));
      expect(view.divider, axis.vertices);
      expect(view.divider.map(view.camera.relative),
          before.divider.map(before.camera.relative));
      final other = view.contacts.single;
      expect(other.meters, original.meters);
      expect(other.origin, original.origin);
      expect(other.axis, original.axis);
      expect(other.arrival!.center, original.arrival!.center);
      expect(other.arrival!.scope, original.arrival!.scope);
    }

    expectSameNavigation(enlarged);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text('表示倍率 135%'), findsNothing);
    await tester.drag(touch, const Offset(0, -270));
    await tester.pump();
    expect(current().camera.zoom, 3.5);
    expect(find.text('表示倍率 350%'), findsOneWidget);
    final closeup = current().camera.arrow(guidance.target)!;
    expect(closeup.clipped, isTrue);
    expect(closeup.tip.dy, closeTo(844 - 84, .001));
    expect(current().guidance?.target, guidance.target);
    expect(current().camera.project(guidance.target)!.dy, greaterThan(844));
    tester.view.physicalSize = const Size(844, 390);
    await tester.pump();
    expect(current().camera.zoom, 3.5);
    expect(current().camera.arrow(guidance.target)!.tip.dy,
        closeTo(390 - 22, .001));
    expect(current().camera.size, const Size(844, 390));
    expect(tester.getCenter(touch), current().camera.center);
    for (var i = 0; i < 2; i++) {
      await tester.drag(touch, const Offset(0, 160));
      await tester.pump();
    }
    expect(current().camera.zoom, .75);
    expectSameNavigation(current());
    await tester.tap(touch);
    await tester.pump(const Duration(milliseconds: 80));
    expect(current().camera.zoom, .75);
    await tester.tap(touch);
    await tester.pump();
    expect(current().camera.zoom, 1);
    final center = current().camera.center;
    // 両指を20pxずつ動かしてピンチ開始の閾値を超え、間隔を120→160→80pxにする。
    final left =
        await tester.startGesture(center - const Offset(60, 0), pointer: 31);
    final rightFinger =
        await tester.startGesture(center + const Offset(60, 0), pointer: 32);
    await left.moveBy(const Offset(-20, 0));
    await rightFinger.moveBy(const Offset(20, 0));
    await tester.pump();
    expect(current().camera.zoom, closeTo(160 / 120, .001));
    await left.moveBy(const Offset(40, 0));
    await rightFinger.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(current().camera.zoom, .75);
    expectSameNavigation(current());
    await left.up();
    await rightFinger.up();
    await tester.pump(const Duration(milliseconds: 80));
    expect(current().camera.zoom, .75);
    await show(false, neutral: true);
    expect(current().guidance, isNull);
    expect(find.text('レーン確認中'), findsOneWidget);
    expect(current().contacts.single.boat.boatId, peer.boatId);
    expect(current().camera.zoom, .75);
    await show(true);
    expect(current().guidance, isNotNull);
    await tester.tap(find.byTooltip('地図'));
    expect(opened, isTrue);
    await show(false);
    expect(touch, findsNothing);
    expect(find.byKey(map.key!), findsOneWidget);
    await show(true);
    expect(current().camera.zoom, .75);
    await show(false);
  });
  testWidgets('案内が消えると同じ地図を全面に戻し、矢印を消す', (tester) async {
    final assets = await tester.runAsync(RiverBuildings.load);
    await tester.runAsync(RiverLandscape.load);
    await tester.runAsync(ShellMesh.load);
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
  test('通常配色で案内中はスマホを縦横どちらに持っても3Dを表示する', () {
    bool active(Size size, {bool normal = true}) =>
        showRiverScene(size, normalMap: normal, guidance: guidance);
    for (final size in const [Size(390, 844), Size(320, 568), Size(412, 915)]) {
      expect(active(size), isTrue);
      expect(active(size.flipped), isTrue);
      expect(active(size, normal: false), isFalse);
    }
    expect(active(const Size(280, 640)), isFalse);
    expect(active(const Size(360, 480)), isFalse);
    expect(active(const Size(844, 390), normal: false), isFalse);
    expect(
        showRiverScene(const Size(844, 390), normalMap: true, guidance: null),
        isFalse);
  });
}
