import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';

void main() {
  const size = Size(844, 390);
  const origin = LatLng(36, 140);
  test('画面端の目標も切り詰めず、計器・小窓・ボタンの間に収める', () {
    for (final viewport in [size, const Size(667, 375), const Size(932, 430)]) {
      final margins = viewport.width > 700 ? 47.0 : 0.0;
      final bounds = Rect.fromLTRB(margins + 200, 50,
          viewport.width - margins - 190, viewport.height - 40);
      for (final goal in const [
        LatLng(36.00065, 140.00015),
        LatLng(36.00012, 139.99971),
        LatLng(36.00016, 140.00022)
      ]) {
        final c = RiverCamera(
            origin: origin,
            heading: 0,
            size: viewport,
            target: goal,
            targetBounds: bounds);
        final tip = c.arrow(goal)!.tip;
        expect(tip, c.project(goal));
        expect(bounds.inflate(.001).contains(tip), isTrue);
      }
    }
  });
  final camera = RiverCamera(origin: origin, heading: 0, size: size);
  test('12m先の目標までエイトの艇首と矢尻を収める。目標の世界座標は保つ', () {
    for (final viewport in const [Size(640, 320), size, Size(932, 430)]) {
      const goal = LatLng(36.000108, 140);
      final zoom =
          RiverCamera(origin: origin, heading: 0, size: viewport, target: goal);
      final arrow = zoom.arrow(goal)!;
      expect(arrow.tip, zoom.project(goal));
      expect(arrow.start, zoom.center);
      expect(
          arrow.tip.dy - arrow.start.dy, greaterThan(viewport.height * .247));
      expect(arrow.tip.dy, lessThan(viewport.height - 24));
    }
  });
  test('艇首は下、右舷は左、艇尾方向は水平線へ収束する', () {
    final self = camera.project(origin)!;
    expect(self, camera.local(0, 0, 0));
    expect(
        camera.project(const LatLng(36.0001, 140))!.dy, greaterThan(self.dy));
    expect(camera.project(const LatLng(36, 140.0001))!.dx, lessThan(self.dx));
    expect(camera.local(1, -50, 0).dx, lessThan(camera.local(1, 0, 0).dx));
    expect(camera.local(0, -300, 0).dy, greaterThan(camera.horizonY));
    expect(camera.project(origin, 2)!.dy, lessThan(self.dy));
    expect(camera.project(const LatLng(36.001, 140)), isNull);
  });
  test('航路上の目標を共有したまま自艇だけ横にずらすと復帰方向が逆になる', () {
    const goal = LatLng(36.0002, 140);
    final east = RiverCamera(
        origin: const LatLng(36, 140.00006), heading: 0, size: size);
    final west = RiverCamera(
        origin: const LatLng(36, 139.99994), heading: 0, size: size);
    expect(east.arrow(goal)!.tip.dx, greaterThan(east.center.dx));
    expect(west.arrow(goal)!.tip.dx, lessThan(west.center.dx));
    expect(east.arrow(goal)!.tip, east.project(goal));
    expect(east.arrow(goal)!.start, east.center);
  });
  test('先読み距離で矢印が伸び、画角外の目標でも向きを保つ', () {
    final near = camera.arrow(const LatLng(36.00012, 140))!;
    final far = camera.arrow(const LatLng(36.00021, 140))!;
    expect(far.tip.dy, greaterThan(near.tip.dy));
    const goal = LatLng(36.00065, 140.00015);
    final outside =
        RiverCamera(origin: origin, heading: 0, size: size, target: goal)
            .arrow(goal)!;
    expect((Offset.zero & size).contains(outside.tip), isTrue);
    expect(outside.tip.dx, lessThan(camera.center.dx));
    expect(outside.tip.dy, greaterThan(camera.center.dy));
    expect(camera.arrow(origin), isNull);
    expect(camera.arrow(const LatLng(35.9999, 140)), isNull);
  });
}
