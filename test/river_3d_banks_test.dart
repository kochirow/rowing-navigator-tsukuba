import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/river_3d/banks.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/models/danger_zone_settings.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/services/legacy_danger_zone_generator.dart';

// 1m = 1px。右岸の陸を右に、奥を上に投影し、陸の塗りが水面に漏れたら検出する。
class _Camera extends Fake implements RiverCamera {
  int projections = 0;

  @override
  Size get size => const Size(120, 120);

  @override
  double get horizonY => 0;

  @override
  double get zoom => 1;

  @override
  Offset relative(LatLng p) => Offset(p.longitude * 111195, depth(p));

  @override
  bool inFrustum(Offset p, double radius) => p.dy + radius > 2;

  @override
  double depth(LatLng point) => point.latitude * 111195;

  @override
  Offset? project(LatLng point, [double height = 0]) {
    projections++;
    final z = depth(point);
    if (z <= 2) return null;
    return Offset(point.longitude * 111195, size.height - z - height * 3);
  }
}

LatLng _point(double x, double depth) => LatLng(depth / 111195, x / 111195);

StaticObstacle _shore(int index, LatLng a, LatLng b) => StaticObstacle(
      id: 'default_shore_$index',
      sourceId: 'shore',
      kind: StaticObstacleKind.shore,
      isDefault: true,
      shoreline: (a, b),
      points: LegacyDangerZoneGenerator().createDangerRectangle(
        start: a,
        end: b,
        waterSideMeters: 5,
        landSideMeters: 15,
      ),
    );

Future<bool Function(int x, int y)> _paint(List<StaticObstacle> areas) async {
  final recorder = PictureRecorder();
  drawRiverBanks(Canvas(recorder), _Camera(), areas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(120, 120);
  final bytes = (await image.toByteData())!;
  image.dispose();
  picture.dispose();
  return (x, y) => bytes.getUint8((y * 120 + x) * 4 + 3) > 0;
}

void main() {
  test('岸の基準線を描画用に維持し、警告の四隅は端末の余白に従う', () {
    final a = _point(50, 5);
    final b = _point(50, 90);
    final generator = LegacyDangerZoneGenerator();
    final areas = generator.generate(
      baselines: [
        for (final kind in [DangerZoneKind.shore, DangerZoneKind.bridge])
          DangerZoneBaseline(
              id: kind.name, name: kind.name, kind: kind, points: [a, b]),
      ],
      settings: DangerZoneSettings.defaults().withOffsets(
        DangerZoneKind.shore,
        const DangerZoneOffsets(waterSideMeters: 3, landSideMeters: 8),
      ),
    );
    expect(areas.first.shoreline, (a, b));
    expect(areas.last.shoreline, isNull);
    expect(
        areas.first.points,
        generator.createDangerRectangle(
            start: a, end: b, waterSideMeters: 3, landSideMeters: 8));
    expect(areas.first.toJson(), isNot(contains('shoreline')));
  });

  test('水側の危険区域を残し、視点をまたぐ岸の陸側に護岸を描く', () async {
    final painted = await _paint([_shore(0, _point(50, -5), _point(50, 95))]);
    expect(painted(56, 60), isTrue);
    expect(painted(103, 105), isTrue);
    expect(painted(45, 60), isFalse);
  });

  test('離れた岸の間の水面と橋脚は護岸で塗らない', () async {
    final painted = await _paint([
      _shore(0, _point(50, 5), _point(50, 30)),
      _shore(2, _point(50, 85), _point(50, 110)),
      StaticObstacle(
        id: 'pier',
        kind: StaticObstacleKind.bridgePier,
        points: _shore(1, _point(5, 5), _point(5, 110)).points,
      ),
    ]);
    expect(painted(75, 60), isFalse);
    expect(painted(23, 60), isFalse);
    expect(painted(75, 100), isTrue);
  });

  test('同じIDの護岸を校正すると、陸の始点も新しい座標へ移る', () async {
    final areas = [_shore(0, _point(50, 5), _point(50, 95))];
    expect((await _paint(areas))(55, 60), isTrue);
    areas[0] = _shore(0, _point(68, 5), _point(68, 95));
    final calibrated = await _paint(areas);
    expect(calibrated(55, 60), isFalse);
    expect(calibrated(72, 60), isTrue);
  });

  test('遠景では法面と壁にまとめて投影数を半分以下にし、視野外の護岸は除く', () {
    int projections(double depth) {
      final camera = _Camera();
      final recorder = PictureRecorder();
      drawRiverBanks(
          Canvas(recorder),
          camera,
          [
            _shore(0, _point(50, depth), _point(50, depth + 30)),
          ],
          landExtent: const Rect.fromLTRB(-1, -1, 1, 1));
      recorder.endRecording().dispose();
      return camera.projections;
    }

    final near = projections(50);
    expect(projections(300), inInclusiveRange(1, near ~/ 2));
    expect(projections(-150), 0);
  });
}
