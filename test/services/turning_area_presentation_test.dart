import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/models/safety_snapshot.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/services/collision_risk_evaluator_service.dart';
import 'package:rowing_navigator/services/continuous_collision_service.dart';
import 'package:rowing_navigator/services/safety_orchestrator.dart';
import 'package:rowing_navigator/types/collision_risk_level.dart';

/// 転回エリア(2026-12-03 利用者決定)と、区域ごとの「鳴り始めを早める」を固定する。
///
/// 転回エリアの中だけ:
/// - 休憩(分速100m未満)は、3秒の確定を待たずに全部止める
/// - 徐行(分速150m未満)の間は、岸などの危険区域に鳴らさない(他艇は別の規則)
/// - 岸は停止時間＋1秒以内で1回だけ
/// - 他艇は、誤差の帯を除いても当たり、5秒以内のときだけ鳴らす
/// - 逆走注意は読み上げない
void main() {
  final t0 = DateTime.utc(2026, 12, 3, 7);
  const capabilities = CapabilitySnapshot(
    gpsUsable: true,
    staticProfileUsable: true,
    audioUsable: true,
  );

  // 南東の入り江を模した四角形。
  const turning = <LatLng>[
    LatLng(36.0798, 140.2143),
    LatLng(36.0798, 140.2152),
    LatLng(36.0806, 140.2152),
    LatLng(36.0806, 140.2143),
  ];
  const inside = LatLng(36.0802, 140.2147);
  const outside = LatLng(36.0900, 140.2147);

  SafetyOrchestrator orchestrator(String id, {bool withTurning = true}) =>
      SafetyOrchestrator(
        sessionId: 'session-turning-$id',
        sessionGeneration: 1,
        turningAreas: withTurning ? const [turning] : const [],
        // 8+ の停止時間 8.15秒 + 1秒。
        harborShoreAudioStartDeadline: const Duration(milliseconds: 9150),
      );

  RiskAssessment assessment(Iterable<RiskThreat> threats) => RiskAssessment(
        level:
            threats.isEmpty ? CollisionRiskLevel.lv0 : CollisionRiskLevel.lv2,
        primaryThreat: threats.isEmpty ? null : threats.first.threat,
        threats: threats,
      );

  RiskThreat staticThreat({
    StaticObstacleKind kind = StaticObstacleKind.shore,
    String sourceId = 'shore_north',
    double? entrySeconds,
    bool overlap = false,
    List<String> reasonCodes = const ['continuous_domain_entry'],
    ThreatConfidence confidence = ThreatConfidence.definite,
    double? warningLeadSeconds,
  }) =>
      RiskThreat(
        level: CollisionRiskLevel.lv2,
        threat: ThreatInfo(
          kind: ThreatKind.obstacle,
          position: const LatLng(36.0, 140.0),
          confidence: confidence,
          obstacleKind: kind,
          obstacleId: '${sourceId}_3',
          obstacleSourceId: sourceId,
          warningLeadSeconds: warningLeadSeconds,
          distanceMeters: 8,
          continuousIntersection: ContinuousIntersection(
            intersects: true,
            currentOverlap: overlap,
            firstEntryTimeSeconds: overlap ? 0 : entrySeconds,
            firstExitTimeSeconds: (entrySeconds ?? 0) + 2,
            minimumSeparationMeters: 0,
            reasonCodes: reasonCodes,
          ),
        ),
      );

  RiskThreat boatThreat({
    double entrySeconds = 3,
    bool overlap = false,
    List<String> reasonCodes = const ['continuous_domain_entry'],
    ThreatConfidence confidence = ThreatConfidence.definite,
  }) =>
      RiskThreat(
        level: CollisionRiskLevel.lv3,
        threat: ThreatInfo(
          kind: ThreatKind.boat,
          position: const LatLng(36.0, 140.0),
          confidence: confidence,
          boatId: 'other-1',
          distanceMeters: 10,
          continuousIntersection: ContinuousIntersection(
            intersects: true,
            currentOverlap: overlap,
            firstEntryTimeSeconds: overlap ? 0 : entrySeconds,
            firstExitTimeSeconds: entrySeconds + 2,
            minimumSeparationMeters: 0,
            reasonCodes: reasonCodes,
          ),
        ),
      );

  // 到達まで数秒ある候補は最初の評価では確定しない。1秒おきに3回評価する。
  SafetyOrchestratorResult run(
    SafetyOrchestrator o, {
    required RiskThreat threat,
    required LatLng? position,
    required double? ownSpeed,
    int evaluations = 3,
    int startSecond = 0,
  }) {
    late SafetyOrchestratorResult result;
    for (var second = startSecond;
        second < startSecond + evaluations;
        second++) {
      result = o.processAssessment(
        assessment: assessment([threat]),
        evaluatedAt: t0.add(Duration(seconds: second)),
        capabilities: capabilities,
        ownSpeedMetersPerSecond: ownSpeed,
        ownPosition: position,
        otherBoatSpeedById: const {'other-1': 2.5},
        healthyBoatIds: const {'other-1'},
      );
    }
    return result;
  }

  List<String> reasons(SafetyOrchestratorResult result) =>
      result.snapshot.activeAlerts.single.candidate.reasonCodes;

  group('転回エリアの岸', () {
    test('停止時間＋1秒より先なら表示だけにする(表示・記録は残す)', () {
      final result = run(orchestrator('far'),
          threat: staticThreat(entrySeconds: 12),
          position: inside,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective, isNull);
      expect(reasons(result), contains('PRESENTATION_TURNING_SHORE_LEAD'));
      expect(result.state.activeAlerts, hasLength(1));
    });

    test('停止時間＋1秒以内なら1回だけ読み上げる', () {
      final result = run(orchestrator('near'),
          threat: staticThreat(entrySeconds: 8),
          position: inside,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective?.asset, 'audio/shore_warning.mp3');
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.playOnce);
      expect(reasons(result), contains('PRESENTATION_TURNING_SINGLE'));
    });

    test('転回エリアの外は今までどおり13秒前から繰り返す', () {
      final result = run(orchestrator('outside'),
          threat: staticThreat(entrySeconds: 12),
          position: outside,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.playOnce);
    });

    test('転回エリアを描いていなければ今までどおり', () {
      final result = run(orchestrator('none', withTurning: false),
          threat: staticThreat(entrySeconds: 12),
          position: inside,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.playOnce);
    });

    test('座標が無ければ転回エリアとみなさない', () {
      final result = run(orchestrator('no-position'),
          threat: staticThreat(entrySeconds: 12),
          position: null,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.playOnce);
    });

    test('測位の誤差だけで岸に重なる候補は表示だけにする', () {
      final result = run(orchestrator('uncertain'),
          threat: staticThreat(
            overlap: true,
            reasonCodes: const ['own_position_set_entry'],
          ),
          position: inside,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective, isNull);
      expect(
          reasons(result), contains('PRESENTATION_TURNING_UNCERTAINTY_VISUAL'));
    });
  });

  group('転回エリアの徐行(分速150m未満)', () {
    test('岸には、停止時間以内でも鳴らさない', () {
      final result = run(orchestrator('slow-shore'),
          threat: staticThreat(entrySeconds: 4),
          position: inside,
          ownSpeed: 2.0);
      expect(result.snapshot.audioDirective, isNull);
      expect(reasons(result), contains('PRESENTATION_TURNING_SLOW_SILENT'));
    });

    test('岸以外の危険区域(杭)にも鳴らさない', () {
      final result = run(orchestrator('slow-pile'),
          threat: staticThreat(
            kind: StaticObstacleKind.pile,
            sourceId: 'pile_x',
            entrySeconds: 4,
          ),
          position: inside,
          ownSpeed: 2.4);
      expect(result.snapshot.audioDirective, isNull);
    });

    test('分速150m以上なら徐行とみなさない', () {
      final result = run(orchestrator('not-slow'),
          threat: staticThreat(entrySeconds: 4),
          position: inside,
          ownSpeed: 2.6);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.playOnce);
    });

    test('速さが取れなければ徐行とみなさず鳴らす', () {
      final result = run(orchestrator('unknown-speed'),
          threat: staticThreat(entrySeconds: 4),
          position: inside,
          ownSpeed: null);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.playOnce);
    });

    test('他艇は徐行の規則では止めない(5秒以内なら鳴る)', () {
      final result = run(orchestrator('slow-boat'),
          threat: boatThreat(entrySeconds: 3), position: inside, ownSpeed: 2.0);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });

    test('転回エリアの外では、分速150m未満でも岸に鳴らす', () {
      final result = run(orchestrator('slow-outside'),
          threat: staticThreat(entrySeconds: 4),
          position: outside,
          ownSpeed: 2.0);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.playOnce);
    });
  });

  group('転回エリアの休憩(分速100m未満)', () {
    test('3秒を待たず、最初の評価から他艇も含めて止める', () {
      final result = run(orchestrator('rest'),
          threat: boatThreat(overlap: true),
          position: inside,
          ownSpeed: 1.0,
          evaluations: 1);
      expect(result.snapshot.audioDirective, isNull);
      expect(reasons(result), contains('PRESENTATION_TURNING_REST_SILENT'));
    });

    test('転回エリアの外では、低速になった直後はまだ鳴る(3秒の確定待ち)', () {
      final result = run(orchestrator('rest-outside'),
          threat: boatThreat(overlap: true),
          position: outside,
          ownSpeed: 1.0,
          evaluations: 1);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });
  });

  group('転回エリアの他艇', () {
    test('当たるまで5秒より先なら表示だけにする', () {
      final result = run(orchestrator('boat-far'),
          threat: boatThreat(entrySeconds: 8), position: inside, ownSpeed: 3.0);
      expect(result.snapshot.audioDirective, isNull);
      expect(
          reasons(result), contains('PRESENTATION_TURNING_OTHER_BOAT_VISUAL'));
    });

    test('当たるまで5秒以内なら今までどおり繰り返す', () {
      final result = run(orchestrator('boat-near'),
          threat: boatThreat(entrySeconds: 4), position: inside, ownSpeed: 3.0);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });

    test('重なっていれば鳴らす', () {
      final result = run(orchestrator('boat-overlap'),
          threat: boatThreat(overlap: true), position: inside, ownSpeed: 3.0);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });

    test('誤差の帯だけで当たる候補は、5秒以内でも鳴らさない', () {
      final result = run(orchestrator('boat-guard'),
          threat: boatThreat(
            entrySeconds: 3,
            reasonCodes: const ['gps_guard_entry'],
            confidence: ThreatConfidence.uncertain,
          ),
          position: inside,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective, isNull);
    });

    test('転回エリアの外では、8秒先の他艇にも鳴らす', () {
      final result = run(orchestrator('boat-outside'),
          threat: boatThreat(entrySeconds: 8),
          position: outside,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });
  });

  test('転回エリアでは逆走注意を読み上げない(表示は残す)', () {
    final result = orchestrator('reverse').processAssessment(
      assessment: assessment([
        RiskThreat(
          level: CollisionRiskLevel.lv1,
          threat: ThreatInfo(
            kind: ThreatKind.obstacle,
            position: const LatLng(36.0, 140.0),
            obstacleKind: StaticObstacleKind.reverse,
            obstacleId: 'reverse',
          ),
        ),
      ]),
      evaluatedAt: t0,
      capabilities: capabilities,
      ownSpeedMetersPerSecond: 3.0,
      ownPosition: inside,
    );
    expect(result.snapshot.audioDirective, isNull);
    expect(reasons(result), contains('PRESENTATION_TURNING_GUIDANCE_SILENT'));
  });

  test('記録用の値: 転回エリアを描いていなければ null、描いていれば内外', () {
    final none = orchestrator('diag-none', withTurning: false);
    expect(none.inTurningAreaForDiagnostics, isNull);
    final o = orchestrator('diag');
    run(o,
        threat: staticThreat(entrySeconds: 12),
        position: inside,
        ownSpeed: 3.0);
    expect(o.inTurningAreaForDiagnostics, isTrue);
    run(o,
        threat: staticThreat(entrySeconds: 12),
        position: outside,
        ownSpeed: 3.0,
        startSecond: 10);
    expect(o.inTurningAreaForDiagnostics, isFalse);
  });

  group('区域ごとの鳴り始めを早める(2026-12-03)', () {
    test('20秒の区域は、18秒先の当たりで鳴り始める', () {
      final result = run(orchestrator('lead-20', withTurning: false),
          threat: staticThreat(entrySeconds: 18, warningLeadSeconds: 20),
          position: outside,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.playOnce);
    });

    test('早めない区域は、18秒先ではまだ鳴らさない(13秒)', () {
      final result = run(orchestrator('lead-none', withTurning: false),
          threat: staticThreat(entrySeconds: 18),
          position: outside,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective, isNull);
    });

    test('20秒の区域でも、20秒より先では鳴らさない', () {
      final result = run(orchestrator('lead-beyond', withTurning: false),
          threat: staticThreat(entrySeconds: 21, warningLeadSeconds: 20),
          position: outside,
          ownSpeed: 3.0);
      expect(result.snapshot.audioDirective, isNull);
    });

    test('確度の低い当たりは、既定と同じ差(3秒)だけ遅らせる(20秒なら17秒)', () {
      RiskThreat guarded(double entry) => staticThreat(
            entrySeconds: entry,
            warningLeadSeconds: 20,
            reasonCodes: const ['gps_guard_entry'],
            confidence: ThreatConfidence.uncertain,
          );
      final near = run(orchestrator('lead-guard-near', withTurning: false),
          threat: guarded(16), position: outside, ownSpeed: 3.0);
      expect(near.snapshot.audioDirective?.mode, AudioDirectiveMode.playOnce);
      final far = run(orchestrator('lead-guard-far', withTurning: false),
          threat: guarded(18), position: outside, ownSpeed: 3.0);
      expect(far.snapshot.audioDirective, isNull);
    });
  });
}
