import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/structures.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/services/preset_obstacle_service.dart';
import 'package:rowing_navigator/utils/geo_math.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const here = LatLng(36.0795164, 140.1874838);
  test('桜川の登録図形から橋7本、橋脚14基、杭3区域を抽出し、橋の各辺を重複させない', () async {
    SharedPreferences.setMockInitialValues({});
    final service = PresetObstacleService(
        includeTestZones: false,
        useLocalDangerZoneSettings: false,
        useLocalFixedObstacleCalibrations: false);
    final obstacles = await service.loadPresets();
    final objects = riverStructures(obstacles);
    expect(objects.where((o) => o.kind == StaticObstacleKind.bridge),
        hasLength(7));
    expect(objects.where((o) => o.kind == StaticObstacleKind.bridgePier),
        hasLength(14));
    expect(
        objects.where((o) => o.kind == StaticObstacleKind.pile), hasLength(3));
    final hits = structuresInRange(here, objects);
    expect(hits, hasLength(22));
    expect(hits.where((e) => e.object.kind == StaticObstacleKind.pile),
        hasLength(1));
    final bridges =
        hits.where((e) => e.object.kind == StaticObstacleKind.bridge).toList();
    expect(bridges, hasLength(7));
    expect(bridges.first.object.name, '土浦橋');
    expect(bridges.first.meters, inInclusiveRange(230, 270));
    expect(bridges.map((e) => e.object.name), contains('銭亀橋'));
    final suigo = bridges.singleWhere((e) => e.object.name == '水郷橋');
    expect(suigo.meters, inInclusiveRange(1650, 1850));
    expect(
        bridges.first.object.points.first, const LatLng(36.07882, 140.19027));
  });
  test('輪郭が3km外にある工作物を除外し、境界を横切る工作物は残す', () {
    StaticObstacle pile(String name, double d) =>
        StaticObstacle(id: name, kind: StaticObstacleKind.pile, points: [
          for (final b in [0, 120, 240])
            computeOffset(computeOffset(here, d, 0), 4, b.toDouble())
        ]);
    final objects = riverStructures([
      pile('far', 3010),
      pile('edge', 3001),
      pile('middle', 2400),
      pile('near', 500)
    ]);
    expect(structuresInRange(here, objects).map((e) => e.object.id),
        ['near', 'middle', 'edge']);
    final moved = computeOffset(here, 2900, 0);
    expect(structuresInRange(moved, objects).map((e) => e.object.id),
        ['edge', 'far', 'middle', 'near']);
  });
}
