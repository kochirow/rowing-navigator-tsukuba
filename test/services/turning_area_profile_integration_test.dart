import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/services/preset_obstacle_service.dart';

/// 同梱データ(v13、2026-12-03 利用者決定)の転回エリアと、
/// 「鳴り始めを早める」区域が、実際のデータから読めることを確かめる。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  PresetObstacleService service() => PresetObstacleService(
        includeTestZones: false,
        useLocalDangerZoneSettings: false,
        useLocalFixedObstacleCalibrations: false,
      );

  test('南東の入り江の転回エリアを1つ読む', () async {
    final areas = await service().loadTurningAreas();
    expect(areas.map((area) => area.id), ['turningarea_se_bay']);
    expect(areas.single.points.length, greaterThanOrEqualTo(3));
  });

  test('転回エリアは危険区域として読み込まない', () async {
    final obstacles = await service().loadPresets();
    expect(
      obstacles.where((o) => (o.sourceId ?? o.id).startsWith('turningarea')),
      isEmpty,
    );
  });

  test('港の東の構造物と中州は20秒前から、それ以外は既定のまま', () async {
    final obstacles = await service().loadPresets();
    double? leadOf(String sourceId) {
      final matched = obstacles
          .where((o) => (o.sourceId ?? o.id) == sourceId)
          .map((o) => o.warningLeadSeconds)
          .toSet();
      expect(matched, hasLength(1), reason: '$sourceId の値が辺ごとに違う');
      return matched.single;
    }

    expect(leadOf('shore_harbor_east'), 20);
    expect(leadOf('island_sakuragawa_bridge'), 20);
    expect(leadOf('shore_north'), isNull);
    expect(leadOf('pile_kasumi_offshore'), isNull);
    expect(
      obstacles
          .where((o) => o.kind == StaticObstacleKind.shore)
          .any((o) => (o.sourceId ?? o.id) == 'shore_harbor_east'),
      isTrue,
    );
  });

  test('鳴り始めの値の読み方: 0より大きく25以下の数だけを使う', () {
    expect(StaticObstacle.parseWarningLeadSeconds(20), 20);
    expect(StaticObstacle.parseWarningLeadSeconds(25), 25);
    expect(StaticObstacle.parseWarningLeadSeconds(14.5), 14.5);
    for (final bad in <Object?>[null, 0, -3, 26, double.nan, '20']) {
      expect(StaticObstacle.parseWarningLeadSeconds(bad), isNull,
          reason: '$bad');
    }
  });
}
