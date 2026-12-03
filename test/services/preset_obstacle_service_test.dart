import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/models/fixed_obstacle_calibration.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/services/collision_risk_evaluator_service.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/models/managed_hazard_model.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/services/fixed_obstacle_calibration_service.dart';
import 'package:rowing_navigator/services/managed_hazard_service.dart';
import 'package:rowing_navigator/services/preset_obstacle_service.dart';
import 'package:rowing_navigator/services/shared_safety_calibration_service.dart';
import 'package:rowing_navigator/models/shared_safety_calibration.dart';
import 'package:rowing_navigator/utils/metric_polygon_buffer.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 電波の弱い艇庫を模す: サーバー取得が返ってこない。
class _HangingManagedHazardService extends ManagedHazardService {
  var fetchCalls = 0;

  @override
  Future<ManagedHazardState?> fetchLatest() {
    fetchCalls += 1;
    return Completer<ManagedHazardState?>().future;
  }

  @override
  Future<ManagedHazardState?> loadCached() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('固定流木のサーバー取得が返らなくても、上限時間で同梱形状に縮退して読み込む', () async {
    // 不変条件5: 通信が欠けても航行開始を止めない(待たせ続けない)。
    final managed = _HangingManagedHazardService();
    final service = PresetObstacleService(
      managedHazardService: managed,
      managedHazardRefreshTimeout: const Duration(milliseconds: 50),
    );
    final obstacles = await service
        .loadPresets(refreshManagedHazards: true)
        .timeout(const Duration(seconds: 10));
    expect(managed.fetchCalls, 1);
    expect(
      obstacles.where((o) => o.kind == StaticObstacleKind.driftwood),
      isNotEmpty,
    );
  });

  test('旧アプリの固定区域と案内・テスト区域を読み込む', () async {
    final service = PresetObstacleService();
    final obstacles = await service.loadPresets();
    // 閉じた固定流木は5本の辺リボンではなく、1枚の塗りつぶしにする。
    // v13(2026-12-03): 北岸の辺 153→141、港の東の構造物 +8、杭2区域→1区域 で 371→366。
    expect(obstacles, hasLength(366));
    expect(obstacles.every((obstacle) => obstacle.isDefault), isTrue);
    // 近接注意距離はkind別の既定値を使う。プロファイルの
    // defaultObstacleProximityCautionMeters が0のときは「指定なし」として
    // 上書きせず、0で機能を止めることはしない。
    expect(
      obstacles.where((obstacle) => !obstacle.kind.isEntryGuidance).every(
            (obstacle) => obstacle.proximityCautionDistanceMeters == null,
          ),
      isTrue,
    );
    expect(
      obstacles
          .where((obstacle) => obstacle.kind == StaticObstacleKind.shore)
          .every((obstacle) => obstacle.effectiveProximityCautionMeters == 3.0),
      isTrue,
    );
    expect(
      obstacles
          .where((obstacle) => obstacle.kind == StaticObstacleKind.driftwood)
          .every((obstacle) => obstacle.effectiveProximityCautionMeters == 6.0),
      isTrue,
    );
    expect(
      obstacles
          .any((obstacle) => obstacle.id.startsWith('default_shore_north')),
      isTrue,
    );
    expect(
      obstacles
          .any((obstacle) => obstacle.id.startsWith('default_bridge_gakuen')),
      isTrue,
    );
    // 橋脚が未入力の橋は、桁の既存警告を消さず縮退運転を続ける。
    expect(service.lastUnplottedBridgeIds, contains('bridge_gakuen'));
    expect(service.lastOrphanedBridgePiers, isEmpty);
    expect(
      obstacles
          .where((obstacle) => obstacle.sourceId == 'island_upstream')
          .every((obstacle) => !obstacle.isWarningEnabled),
      isTrue,
    );
    expect(
      obstacles
          .where((obstacle) => obstacle.sourceId == 'reverse_main_channel')
          .every((obstacle) => !obstacle.isWarningEnabled),
      isTrue,
    );
    expect(
      obstacles
          .where((obstacle) =>
              obstacle.sourceId == 'island_upstream' ||
              obstacle.sourceId == 'reverse_main_channel')
          .every((obstacle) => !obstacle.isVisibleOnNavigationMap),
      isTrue,
    );
    expect(
      obstacles
          .where(
            (obstacle) => obstacle.sourceId == 'island_sakuragawa_bridge',
          )
          .every((obstacle) => obstacle.isWarningEnabled),
      isTrue,
    );
    expect(
      obstacles.where((obstacle) => obstacle.kind == StaticObstacleKind.curve),
      hasLength(7),
    );
    final driftwood = obstacles
        .where((obstacle) => obstacle.kind == StaticObstacleKind.driftwood)
        .toList();
    expect(driftwood, hasLength(7));
    expect(driftwood.where((obstacle) => obstacle.isManaged), hasLength(1));
    expect(
      driftwood.singleWhere((obstacle) => obstacle.isManaged).points,
      hasLength(5),
    );
    expect(driftwood.where((obstacle) => !obstacle.isManaged), hasLength(6));
    final piles = obstacles
        .where((obstacle) => obstacle.kind == StaticObstacleKind.pile)
        .toList();
    // 霞ヶ浦沖杭1・杭2は 2026-12-03 に1つの杭群へまとめた(profile v13)。
    expect(piles, hasLength(3));
    expect(
      piles.any((obstacle) => obstacle.sourceId == 'pile_71ec1621'),
      isTrue,
    );
    expect(
      piles.any((obstacle) =>
          obstacle.sourceId == 'pile_3eacc519' ||
          obstacle.sourceId == 'pile_2729efb2'),
      isFalse,
    );
    final newPile = piles.singleWhere(
      (obstacle) => obstacle.sourceId == 'pile_kasumi_offshore',
    );
    expect(newPile.name, '霞ヶ浦沖の杭群');
    expect(newPile.isWarningEnabled, isTrue);
    expect(newPile.isVisibleOnNavigationMap, isTrue);
    expect(newPile.points, hasLength(8));
    expect(piles.every((obstacle) => !obstacle.isManaged), isTrue);
    expect(
      piles
          .every((obstacle) => obstacle.effectiveProximityCautionMeters == 6.0),
      isTrue,
    );
    expect(
      obstacles
          .where((obstacle) => obstacle.kind == StaticObstacleKind.reverse),
      hasLength(1),
    );
    expect(
      obstacles
          .where((obstacle) => obstacle.kind == StaticObstacleKind.testZone),
      hasLength(4),
    );
  });

  test('まとめた沖の杭群に入る艇を実データの衝突判定で検知する', () async {
    final service = PresetObstacleService(
      useLocalFixedObstacleCalibrations: false,
      useLocalDangerZoneSettings: false,
    );
    final obstacles = await service.loadPresets();
    for (final id in ['pile_kasumi_offshore']) {
      final pile = obstacles.singleWhere((obstacle) => obstacle.sourceId == id);
      final lat = pile.points.map((p) => p.latitude).reduce((a, b) => a + b) /
          pile.points.length;
      final lng = pile.points.map((p) => p.longitude).reduce((a, b) => a + b) /
          pile.points.length;
      final boat = Boat(
        boatId: 'pile-regression',
        boatType: BoatType.r_1x,
        lat: lat,
        lng: lng,
        heading: 90,
        speed: 4,
        timestamp: DateTime.utc(2026, 10, 30),
        accuracy: 5,
      );
      final assessment = CollisionRiskEvaluatorService().assessRisk(
        boat,
        const [],
        [pile],
        warningTimeSeconds: 13,
      );
      expect(assessment.currentOverlap, isTrue, reason: id);
      expect(assessment.threats, isNotEmpty, reason: id);
    }
  });

  test('production設定ではtestZoneを同梱判定から除外する', () async {
    final obstacles = await PresetObstacleService(
      includeTestZones: false,
      useLocalDangerZoneSettings: false,
    ).loadPresets();
    expect(
      obstacles.any(
        (obstacle) => obstacle.kind == StaticObstacleKind.testZone,
      ),
      isFalse,
    );
    expect(obstacles, isNotEmpty);
  });

  test('端末の警告対象設定を固定対象物へ反映する', () async {
    SharedPreferences.setMockInitialValues({
      'fixed_obstacle_warning_settings_v1': '["bridge_suigo"]',
    });

    final obstacles = await PresetObstacleService().loadPresets();

    expect(
      obstacles
          .where((obstacle) => obstacle.sourceId == 'bridge_suigo')
          .every((obstacle) => !obstacle.isWarningEnabled),
      isTrue,
    );
    expect(
      obstacles
          .where((obstacle) => obstacle.sourceId == 'bridge_suigo')
          .every((obstacle) => obstacle.isVisibleOnNavigationMap),
      isTrue,
    );
    // 明示保存後は、ユーザーが島2をオンにした状態もそのまま保持する。
    expect(
      obstacles
          .where((obstacle) => obstacle.sourceId == 'island_upstream')
          .every((obstacle) => obstacle.isWarningEnabled),
      isTrue,
    );
    expect(
      obstacles
          .where((obstacle) => obstacle.sourceId == 'reverse_main_channel')
          .every((obstacle) => obstacle.isWarningEnabled),
      isTrue,
    );
    expect(
      obstacles
          .where((obstacle) =>
              obstacle.sourceId == 'island_upstream' ||
              obstacle.sourceId == 'reverse_main_channel')
          .every((obstacle) => obstacle.isVisibleOnNavigationMap),
      isTrue,
    );
  });

  test('共有済みの警告対象設定は端末内設定より優先する', () async {
    SharedPreferences.setMockInitialValues({
      'fixed_obstacle_warning_settings_v1': '["bridge_suigo"]',
    });
    final sharedService = SharedSafetyCalibrationService(teamId: 'team-a');
    await sharedService.cache(
      SharedSafetyCalibrationState(
        disabledWarningSourceIds: const {'island_upstream'},
        revision: 1,
      ),
    );

    final obstacles = await PresetObstacleService(
      sharedSafetyCalibrationService: sharedService,
    ).loadPresets();

    expect(
      obstacles
          .where((obstacle) => obstacle.sourceId == 'bridge_suigo')
          .every((obstacle) => obstacle.isWarningEnabled),
      isTrue,
    );
    expect(
      obstacles
          .where((obstacle) => obstacle.sourceId == 'island_upstream')
          .every((obstacle) => !obstacle.isWarningEnabled),
      isTrue,
    );
  });

  test('危険区域幅の出所は共有設定あり・端末設定ありでは共有になる', () async {
    SharedPreferences.setMockInitialValues({
      'danger_zone_offset_v1_shore_water': 10.0,
      'danger_zone_offset_v1_shore_land': 15.0,
    });
    final sharedService = SharedSafetyCalibrationService(teamId: 'team-a');
    await sharedService.cache(SharedSafetyCalibrationState(revision: 12));
    final service = PresetObstacleService(
      sharedSafetyCalibrationService: sharedService,
    );

    await service.loadPresets();

    expect(
      service.lastDangerZoneSettingsResolution?.source,
      DangerZoneSettingsSource.shared,
    );
    expect(
      service.lastDangerZoneSettingsResolution?.sharedSafetyRevision,
      12,
    );
  });

  test('危険区域幅の出所は共有設定なし・端末設定ありでは端末のみになる', () async {
    SharedPreferences.setMockInitialValues({
      'danger_zone_offset_v1_shore_water': 10.0,
      'danger_zone_offset_v1_shore_land': 15.0,
    });
    final service = PresetObstacleService(
      sharedSafetyCalibrationService:
          SharedSafetyCalibrationService(teamId: 'team-a'),
    );

    await service.loadPresets();

    expect(
      service.lastDangerZoneSettingsResolution?.source,
      DangerZoneSettingsSource.local,
    );
  });

  test('危険区域幅の出所は共有設定なし・端末設定なしではコード既定値になる', () async {
    final service = PresetObstacleService(
      sharedSafetyCalibrationService:
          SharedSafetyCalibrationService(teamId: 'team-a'),
    );

    await service.loadPresets();

    expect(
      service.lastDangerZoneSettingsResolution?.source,
      DangerZoneSettingsSource.codeDefault,
    );
  });

  test('端末設定があってもローカル読み込み無効時はコード既定値になる', () async {
    SharedPreferences.setMockInitialValues({
      'danger_zone_offset_v1_shore_water': 10.0,
      'danger_zone_offset_v1_shore_land': 15.0,
    });
    final service = PresetObstacleService(
      useLocalDangerZoneSettings: false,
      sharedSafetyCalibrationService:
          SharedSafetyCalibrationService(teamId: 'team-a'),
    );

    await service.loadPresets();

    expect(
      service.lastDangerZoneSettingsResolution?.source,
      DangerZoneSettingsSource.codeDefault,
    );
  });

  test('端末内の固定障害物校正を同じsourceIdの全ポリゴンへ反映する', () async {
    SharedPreferences.setMockInitialValues({
      'fixed_obstacle_calibrations_v1':
          '{"bridge_suigo":{"northMeters":10.0,"eastMeters":0.0}}',
    });
    final calibrated = await PresetObstacleService().loadPresets();
    SharedPreferences.setMockInitialValues({});
    final original = await PresetObstacleService().loadPresets();

    final calibratedBridge = calibrated.firstWhere(
      (obstacle) => obstacle.sourceId == 'bridge_suigo',
    );
    final originalBridge = original.firstWhere(
      (obstacle) => obstacle.sourceId == 'bridge_suigo',
    );

    expect(
      calibratedBridge.points.first.latitude -
          originalBridge.points.first.latitude,
      closeTo(0.0000899, 0.000002),
    );
    expect(
      calibratedBridge.points.first.longitude,
      closeTo(originalBridge.points.first.longitude, 0.000002),
    );
  });

  test('端末内の流木危険範囲を管理形状の外側余裕へ反映する', () async {
    SharedPreferences.setMockInitialValues({
      'danger_zone_offset_v1_driftwood_water': 0.0,
      'danger_zone_offset_v1_driftwood_land': 0.0,
    });
    final base = (await PresetObstacleService().loadPresets())
        .firstWhere((obstacle) => obstacle.isManaged);
    SharedPreferences.setMockInitialValues({
      'danger_zone_offset_v1_driftwood_water': 10.0,
      'danger_zone_offset_v1_driftwood_land': 10.0,
    });
    final expanded = (await PresetObstacleService().loadPresets())
        .firstWhere((obstacle) => obstacle.isManaged);

    final baseLatitudeSpan = base.points
            .map((point) => point.latitude)
            .reduce((a, b) => a > b ? a : b) -
        base.points
            .map((point) => point.latitude)
            .reduce((a, b) => a < b ? a : b);
    final expandedLatitudeSpan = expanded.points
            .map((point) => point.latitude)
            .reduce((a, b) => a > b ? a : b) -
        expanded.points
            .map((point) => point.latitude)
            .reduce((a, b) => a < b ? a : b);

    expect(expandedLatitudeSpan, greaterThan(baseLatitudeSpan));
  });

  test('共有流木を端末校正してから端末余白を各辺の外周バッファとして適用する', () async {
    const calibration = FixedObstacleCalibration(
      northMeters: 12,
      eastMeters: -4,
    );
    const localMarginMeters = 8.0;
    SharedPreferences.setMockInitialValues({
      'fixed_obstacle_calibrations_v1':
          '{"driftwood_estuary":{"northMeters":12.0,"eastMeters":-4.0}}',
      'danger_zone_offset_v1_driftwood_water': localMarginMeters,
      'danger_zone_offset_v1_driftwood_land': localMarginMeters,
    });
    final recordingBuffer = _RecordingPolygonBuffer();
    final service = PresetObstacleService(polygonBuffer: recordingBuffer);
    final sharedShape = (await service.loadCalibrationTargets())
        .singleWhere((target) => target.sourceId == 'driftwood_estuary')
        .sourcePoints;

    final obstacles = await service.loadPresets();

    expect(recordingBuffer.calls, hasLength(1));
    final call = recordingBuffer.calls.single;
    expect(call.distanceMeters, localMarginMeters);
    final expectedCalibrated = FixedObstacleCalibrationService()
        .translatePoints(sharedShape, calibration);
    expect(call.points, hasLength(expectedCalibrated.length));
    for (var index = 0; index < call.points.length; index++) {
      expect(
        call.points[index].latitude,
        closeTo(expectedCalibrated[index].latitude, 1e-10),
      );
      expect(
        call.points[index].longitude,
        closeTo(expectedCalibrated[index].longitude, 1e-10),
      );
    }

    final driftwood =
        obstacles.singleWhere((obstacle) => obstacle.isManaged).points;
    for (var index = 0; index < call.points.length; index++) {
      final start = call.points[index];
      final end = call.points[(index + 1) % call.points.length];
      final edgeMidpoint = LatLng(
        (start.latitude + end.latitude) / 2,
        (start.longitude + end.longitude) / 2,
      );
      expect(
        _minimumBoundaryDistanceMeters(edgeMidpoint, driftwood),
        closeTo(localMarginMeters, 0.25),
        reason: 'edge $index must retain the configured local margin',
      );
    }
  });

  test('校正対象一覧は基準線と案内区域を元IDで返す', () async {
    final targets = await PresetObstacleService().loadCalibrationTargets();

    expect(
      targets.any((target) => target.sourceId == 'bridge_suigo'),
      isTrue,
    );
    expect(
      targets.any((target) => target.sourceId == 'reverse_main_channel'),
      isTrue,
    );
  });
}

class _PolygonBufferCall {
  final List<LatLng> points;
  final double distanceMeters;

  const _PolygonBufferCall({
    required this.points,
    required this.distanceMeters,
  });
}

class _RecordingPolygonBuffer extends MetricPolygonBuffer {
  final List<_PolygonBufferCall> calls = [];

  @override
  List<LatLng> expand(List<LatLng> rawPoints, double distanceMeters) {
    calls.add(_PolygonBufferCall(
      points: List<LatLng>.unmodifiable(rawPoints),
      distanceMeters: distanceMeters,
    ));
    return super.expand(rawPoints, distanceMeters);
  }
}

double _minimumBoundaryDistanceMeters(
  LatLng point,
  List<LatLng> polygon,
) {
  var minimum = double.infinity;
  for (var index = 0; index < polygon.length; index++) {
    minimum = min(
      minimum,
      _pointToSegmentDistanceMeters(
        point,
        polygon[index],
        polygon[(index + 1) % polygon.length],
      ),
    );
  }
  return minimum;
}

double _pointToSegmentDistanceMeters(
  LatLng point,
  LatLng start,
  LatLng end,
) {
  const earthRadiusMeters = 6378137.0;
  final latitudeRadians = point.latitude * pi / 180;

  ({double x, double y}) toLocal(LatLng value) => (
        x: (value.longitude - point.longitude) *
            pi /
            180 *
            cos(latitudeRadians) *
            earthRadiusMeters,
        y: (value.latitude - point.latitude) * pi / 180 * earthRadiusMeters,
      );

  final a = toLocal(start);
  final b = toLocal(end);
  final dx = b.x - a.x;
  final dy = b.y - a.y;
  final lengthSquared = dx * dx + dy * dy;
  if (lengthSquared == 0) return sqrt(a.x * a.x + a.y * a.y);
  final projection = ((-a.x * dx - a.y * dy) / lengthSquared).clamp(0.0, 1.0);
  final nearestX = a.x + dx * projection;
  final nearestY = a.y + dy * projection;
  return sqrt(nearestX * nearestX + nearestY * nearestY);
}
