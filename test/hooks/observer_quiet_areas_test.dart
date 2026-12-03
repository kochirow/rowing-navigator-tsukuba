import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/hooks/use_observer_background_alerts.dart';
import 'package:rowing_navigator/services/preset_obstacle_service.dart';
import 'package:rowing_navigator/utils/winding_algorithm.dart';

/// 背面の通知で途絶・長時間停止を出さない場所に、転回エリアも入ることを
/// 同梱データで確かめる(2026-12-03 利用者決定)。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  PresetObstacleService service() => PresetObstacleService(
        includeTestZones: false,
        useLocalDangerZoneSettings: false,
        useLocalFixedObstacleCalibrations: false,
      );

  LatLng centroid(List<LatLng> points) => LatLng(
        points.map((p) => p.latitude).reduce((a, b) => a + b) / points.length,
        points.map((p) => p.longitude).reduce((a, b) => a + b) / points.length,
      );

  test('係留区域・港の中・転回エリアをすべて含む', () async {
    final preset = service();
    final quiet = await loadObserverQuietAreas(preset);
    final mooring = await preset.loadMooringAreas();
    final harbor = await preset.loadHarborAreas();
    final turning = await preset.loadTurningAreas();
    expect(turning, isNotEmpty);
    expect(quiet, hasLength(mooring.length + harbor.length + turning.length));
    String key(List<LatLng> points) => points.join(';');
    final quietKeys = quiet.map(key).toSet();
    for (final area in turning) {
      expect(quietKeys, contains(key(area.points)));
    }
  });

  test('入り江の中の点は静かな場所になる', () async {
    final preset = service();
    final quiet = await loadObserverQuietAreas(preset);
    final turning = (await preset.loadTurningAreas()).single;
    final inside = centroid(turning.points);
    // 重心が多角形の外に出る形なら、このテストの前提が崩れている。
    expect(isPointInPolygon(inside, turning.points), isTrue);
    expect(quiet.any((area) => isPointInPolygon(inside, area)), isTrue);
  });
}
