import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/models/alert_candidate.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/models/safety_snapshot.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/services/collision_risk_evaluator_service.dart';
import 'package:rowing_navigator/services/continuous_collision_service.dart';
import 'package:rowing_navigator/services/safety_orchestrator.dart';
import 'package:rowing_navigator/services/same_direction_detector.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/types/collision_risk_level.dart';
import 'package:rowing_navigator/utils/geo_math.dart';

/// 実機ログ(2026-07-26)で判明した過剰警告・無発報への対策を固定する。
///
/// 対象は3つ。
/// 1. 重なりの切迫度を接近速度で判定する(原則5)
/// 2. 静的警告を生成元の基準線(sourceId)へ集約する
/// 3. 音声チャンネルを表示primaryから分離する(原則1・原則4)
void main() {
  final t0 = DateTime.utc(2026, 7, 26, 9);
  const capabilities = CapabilitySnapshot(
    gpsUsable: true,
    staticProfileUsable: true,
    audioUsable: true,
  );

  RiskAssessment assessment(Iterable<RiskThreat> threats) => RiskAssessment(
        level:
            threats.isEmpty ? CollisionRiskLevel.lv0 : CollisionRiskLevel.lv2,
        primaryThreat: threats.isEmpty ? null : threats.first.threat,
        threats: threats,
      );

  /// 静的危険区域の脅威。[sourceId] を渡すと集約の対象になる。
  RiskThreat staticThreat({
    required String obstacleId,
    String? sourceId,
    String? bridgeId,
    StaticObstacleKind kind = StaticObstacleKind.shore,
    bool overlap = false,
    double? distanceMeters,
    double? aggregatedDistanceMeters,
    double? entrySeconds,
    List<String> reasonCodes = const [],
  }) =>
      RiskThreat(
        level: CollisionRiskLevel.lv2,
        threat: ThreatInfo(
          kind: ThreatKind.obstacle,
          position: const LatLng(36.0, 140.0),
          obstacleKind: kind,
          obstacleId: obstacleId,
          obstacleSourceId: sourceId,
          obstacleBridgeId: bridgeId,
          distanceMeters: distanceMeters,
          aggregatedDistanceMeters: aggregatedDistanceMeters,
          continuousIntersection: ContinuousIntersection(
            intersects: true,
            currentOverlap: overlap,
            firstEntryTimeSeconds: overlap ? 0 : entrySeconds,
            firstExitTimeSeconds: (entrySeconds ?? 0) + 2,
            // distanceMeters を null にしたい場合はここも埋めない。
            firstEntryDistanceMeters: null,
            minimumSeparationMeters: 0,
            reasonCodes: reasonCodes,
          ),
        ),
      );

  RiskThreat boatThreat({
    required String boatId,
    bool overlap = true,
    double? distanceMeters,
    double entrySeconds = 0,
  }) =>
      RiskThreat(
        level: CollisionRiskLevel.lv3,
        threat: ThreatInfo(
          kind: ThreatKind.boat,
          position: const LatLng(36.0, 140.0),
          boatId: boatId,
          distanceMeters: distanceMeters,
          continuousIntersection: ContinuousIntersection(
            intersects: true,
            currentOverlap: overlap,
            firstEntryTimeSeconds: entrySeconds,
            firstExitTimeSeconds: entrySeconds + 2,
            minimumSeparationMeters: 0,
          ),
        ),
      );

  AlertCandidate systemFault({
    required String detectorId,
    required String category,
    required DateTime at,
    String? audioAsset,
  }) =>
      AlertCandidate.stable(
        detectorId: detectorId,
        category: category,
        behavior: AlertBehavior.persistentSystemFault,
        evaluatedAt: at,
        observationId: '$detectorId:${at.microsecondsSinceEpoch}',
        actionDeadline: Duration.zero,
        audioAsset: audioAsset,
      );

  RiskThreat guidanceThreat(
    StaticObstacleKind kind, {
    String? obstacleId,
    bool reverseDirectionConfirmed = false,
  }) =>
      RiskThreat(
        level: CollisionRiskLevel.lv1,
        threat: ThreatInfo(
          kind: ThreatKind.obstacle,
          position: const LatLng(36.0, 140.0),
          obstacleKind: kind,
          obstacleId: obstacleId ?? kind.name,
          continuousIntersection: reverseDirectionConfirmed
              ? ContinuousIntersection(
                  intersects: true,
                  currentOverlap: true,
                  firstEntryTimeSeconds: null,
                  firstExitTimeSeconds: null,
                  minimumSeparationMeters: 0,
                  reasonCodes: const ['reverse_direction_confirmed'],
                )
              : null,
        ),
      );

  // ---- 1. 重なりの切迫度を接近速度で判定する ----

  group('重なりの切迫度', () {
    test('重なったまま距離が縮まらなければ連続音にならず猶予後は表示のみになる', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-steady-overlap',
        sessionGeneration: 1,
      );
      AlertCandidate step(int second) {
        final result = orchestrator.processAssessment(
          assessment: assessment([
            staticThreat(
              obstacleId: 'shore_north_65',
              sourceId: 'shore_north',
              overlap: true,
              distanceMeters: 3,
            ),
          ]),
          evaluatedAt: t0.add(Duration(seconds: second)),
          capabilities: capabilities,
          // 岸と並走している。停止していないので既存の安定停止抑制は働かない。
          ownSpeedMetersPerSecond: 4,
        );
        return result.snapshot.activeAlerts.single.candidate;
      }

      // 初回は接近速度を求められない。データ欠損を安全の根拠にしない。
      expect(step(0).behavior, AlertBehavior.continuousAction);

      final steady = step(1);
      expect(steady.behavior, AlertBehavior.singleAction);
      expect(
        steady.reasonCodes,
        contains('PRESENTATION_STEADY_OVERLAP_INTERMITTENT'),
      );

      for (var second = 2; second <= 5; second++) {
        expect(step(second).behavior, AlertBehavior.singleAction);
      }

      // 縮まらないまま猶予(5秒)を過ぎたら表示だけにする。
      final silent = step(6);
      expect(silent.behavior, AlertBehavior.visualOnly);
      expect(
        silent.reasonCodes,
        contains('PRESENTATION_STEADY_OVERLAP_SILENT'),
      );
    });

    test('重なったまま2m再接近したら連続音へ戻る', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-overlap-rearm',
        sessionGeneration: 1,
      );
      AlertCandidate step(int second, double distance) {
        final result = orchestrator.processAssessment(
          assessment: assessment([
            staticThreat(
              obstacleId: 'shore_north_65',
              sourceId: 'shore_north',
              overlap: true,
              distanceMeters: distance,
            ),
          ]),
          evaluatedAt: t0.add(Duration(seconds: second)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: 4,
        );
        return result.snapshot.activeAlerts.single.candidate;
      }

      for (var second = 0; second <= 6; second++) {
        step(second, 3);
      }
      expect(step(6, 3).behavior, AlertBehavior.visualOnly);

      // しきい値(0.3m/s)未満のじわじわした接近。基準距離から2m縮むまで
      // 連続音には戻らない。
      AlertCandidate? last;
      for (var index = 1; index <= 9; index++) {
        last = step(6 + index, 3 - 0.2 * index);
        expect(last.behavior, isNot(AlertBehavior.continuousAction));
      }
      expect(last, isNotNull);

      // 3.0 → 1.0 で2m。ここで再武装する。
      expect(step(16, 1.0).behavior, AlertBehavior.continuousAction);
    });

    test('重なっている辺が1秒ごとに入れ替わっても、連続音と1回の音を行き来しない', () {
      // 2026-12-03 実機ログ: 自艇の誤差の円で触れる辺と予測進路で当たる辺が
      // 毎秒入れ替わり、辺ごとの距離が約3m跳んで「2m近づいた」が誤って成立し、
      // 連続音と1回の音が入れ替わって鳴り直していた。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-overlap-edge-swap',
        sessionGeneration: 1,
      );
      AlertCandidate step(int second) {
        final odd = second.isOdd;
        final result = orchestrator.processAssessment(
          assessment: assessment([
            staticThreat(
              obstacleId: odd ? 'shore_north_65' : 'shore_north_66',
              sourceId: 'shore_north',
              overlap: true,
              distanceMeters: odd ? -1.0 : 2.0,
              aggregatedDistanceMeters: -1.0,
            ),
          ]),
          evaluatedAt: t0.add(Duration(seconds: second)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: 4,
        );
        return result.snapshot.activeAlerts.single.candidate;
      }

      final behaviors = [
        for (var second = 0; second <= 20; second++) step(second)
      ].map((candidate) {
        expect(candidate.distanceMeters, -1.0);
        return candidate.behavior;
      }).toList();
      // 最初に一度鳴ったあとは、連続音へ戻らない(距離は縮まっていない)。
      final firstNonContinuous =
          behaviors.indexWhere((b) => b != AlertBehavior.continuousAction);
      expect(firstNonContinuous, isNot(-1));
      expect(
        behaviors.skip(firstNonContinuous),
        everyElement(isNot(AlertBehavior.continuousAction)),
      );
    });

    test('距離が取れないまま重なっているときは連続音を維持する', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-overlap-no-distance',
        sessionGeneration: 1,
      );
      for (var second = 0; second <= 8; second++) {
        final result = orchestrator.processAssessment(
          assessment: assessment([
            staticThreat(
              obstacleId: 'shore_north_65',
              sourceId: 'shore_north',
              overlap: true,
            ),
          ]),
          evaluatedAt: t0.add(Duration(seconds: second)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: 4,
        );
        final candidate = result.snapshot.activeAlerts.single.candidate;
        expect(candidate.distanceMeters, isNull);
        // データ欠損は安全の根拠にならない。
        expect(candidate.behavior, AlertBehavior.continuousAction);
      }
    });

    test('他艇は距離が縮まらなくても連続音を維持する', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-overlap-other-boat',
        sessionGeneration: 1,
      );
      for (var second = 0; second <= 8; second++) {
        final result = orchestrator.processAssessment(
          assessment: assessment([
            boatThreat(boatId: 'boat-a', distanceMeters: 3),
          ]),
          evaluatedAt: t0.add(Duration(seconds: second)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: 4,
        );
        // 相手が接近してくるため、他艇は抑制の対象にしない。
        expect(
          result.snapshot.activeAlerts.single.candidate.behavior,
          AlertBehavior.continuousAction,
        );
      }
    });
  });

  // ---- 2. sourceId 単位の集約 ----

  group('sourceId集約', () {
    test('同じ基準線の複数の辺は1つの警告へまとまる', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-source-aggregation',
        sessionGeneration: 1,
      );
      final risks = assessment([
        staticThreat(
          obstacleId: 'shore_north_65',
          sourceId: 'shore_north',
          distanceMeters: 9,
          entrySeconds: 5,
        ),
        staticThreat(
          obstacleId: 'shore_north_66',
          sourceId: 'shore_north',
          distanceMeters: 4,
          entrySeconds: 3,
        ),
        staticThreat(
          obstacleId: 'shore_north_67',
          sourceId: 'shore_north',
          distanceMeters: 6,
          entrySeconds: 4,
        ),
      ]);
      final result = orchestrator.processAssessment(
        assessment: risks,
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 4,
      );

      expect(result.snapshot.activeAlerts, hasLength(1));
      final candidate = result.snapshot.activeAlerts.single.candidate;
      expect(candidate.targetId, 'shore_north');
      expect(candidate.alertId, contains('shore_north'));
      // 代表になった辺は診断ログから追えるよう理由コードに残す。
      expect(candidate.reasonCodes, contains('SOURCE_EDGE:shore_north_66'));
    });

    test('橋の手前の面と奥の面を通過しても音声エピソードは1回だけ', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-bridge-pass',
        sessionGeneration: 1,
      );
      // 手前の面(_0)へ近づき、抜けたあと奥の面(_2)が重なる。
      // 集約前は _0 と _2 で2回鳴っていた(橋の真下での再発音)。
      const nearFace = [30.0, 20.0, 12.0, 6.0, 2.0];
      const nearEntry = [6.0, 5.0, 4.0, 3.0, 2.0];
      const farFace = [60.0, 50.0, 40.0, 30.0, 20.0];
      const exitFace = [6.0, 3.0, -1.0];
      const exitEntry = [6.0, 3.0, 0.0];

      final eventIds = <String>{};
      final alertIds = <String>{};
      void observe(SafetyOrchestratorResult result) {
        for (final alert in result.snapshot.activeAlerts) {
          alertIds.add(alert.candidate.alertId);
          final eventId = alert.candidate.audioEventId;
          if (eventId != null) eventIds.add(eventId);
        }
      }

      for (var index = 0; index < nearFace.length; index++) {
        observe(orchestrator.processAssessment(
          assessment: assessment([
            staticThreat(
              obstacleId: 'bridge_railway_0',
              sourceId: 'bridge_railway',
              kind: StaticObstacleKind.bridge,
              distanceMeters: nearFace[index],
              entrySeconds: nearEntry[index],
            ),
            staticThreat(
              obstacleId: 'bridge_railway_2',
              sourceId: 'bridge_railway',
              kind: StaticObstacleKind.bridge,
              distanceMeters: farFace[index],
              entrySeconds: 10,
            ),
          ]),
          evaluatedAt: t0.add(Duration(seconds: index)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: 4,
        ));
      }
      for (var index = 0; index < exitFace.length; index++) {
        observe(orchestrator.processAssessment(
          assessment: assessment([
            staticThreat(
              obstacleId: 'bridge_railway_2',
              sourceId: 'bridge_railway',
              kind: StaticObstacleKind.bridge,
              distanceMeters: exitFace[index],
              entrySeconds: exitEntry[index],
              overlap: exitFace[index] < 0,
            ),
          ]),
          evaluatedAt: t0.add(Duration(seconds: 5 + index)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: 4,
        ));
      }

      expect(alertIds, hasLength(1));
      expect(eventIds, hasLength(1));
    });

    test('同じ橋の左右の橋脚は最も切迫した1件へ集約する', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-pier-aggregation',
        sessionGeneration: 1,
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([
          staticThreat(
            obstacleId: 'bridgepier_nioi_1',
            bridgeId: 'bridge_nioi',
            kind: StaticObstacleKind.bridgePier,
            distanceMeters: 8,
            entrySeconds: 8,
          ),
          staticThreat(
            obstacleId: 'bridgepier_nioi_2',
            bridgeId: 'bridge_nioi',
            kind: StaticObstacleKind.bridgePier,
            distanceMeters: 2,
            entrySeconds: 3,
          ),
        ]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 4,
      );

      expect(result.snapshot.activeAlerts, hasLength(1));
      final pier = result.snapshot.activeAlerts.single.candidate;
      expect(pier.targetId, 'bridge_nioi');
      expect(pier.behavior, AlertBehavior.continuousAction);
      expect(pier.audioAsset, 'audio/bridge_pier_warning.mp3');
    });
  });

  // ---- 3. 音声チャンネルの分離 ----

  group('音声チャンネル', () {
    test('衝突警告が鳴っている間はカーブを重ねて鳴らさない', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-guidance-yields',
        sessionGeneration: 1,
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([
          boatThreat(boatId: 'boat-a'),
          guidanceThreat(StaticObstacleKind.curve),
        ]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 4,
      );

      // 持続音は他艇が握る(continuousAction=band0 対 entryEvent=band3)。
      expect(result.snapshot.audioDirective?.asset,
          'audio/other_boat_warning.mp3');
      // カーブは2本目のプレイヤーへ回さない。重ねて鳴らすと
      // 「他艇に注意」と「カーブに注意」が混ざって両方聞き取れなくなる。
      expect(result.snapshot.oneShotAudioCues, isEmpty);
    });

    test('衝突警告が消えたらカーブの読み上げが戻る', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-guidance-resumes',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second, {required bool boat}) =>
          orchestrator.processAssessment(
            assessment: assessment([
              if (boat) boatThreat(boatId: 'boat-a'),
              guidanceThreat(StaticObstacleKind.curve),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 4,
          );

      step(0, boat: true);
      // 他艇の警告が解除(clearing)を終えたら、カーブが持続音チャンネルを
      // 取り戻す。解除待ちの間はまだ他艇が握っている(FSMの正常な挙動)。
      String? asset;
      for (var second = 1; second <= 20; second++) {
        asset = step(second, boat: false).snapshot.audioDirective?.asset;
        if (asset == 'audio/curve_warning.mp3') break;
      }
      expect(asset, 'audio/curve_warning.mp3');
    });

    test('system faultの音声資産は無効化し物理警告を邪魔しない', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-cue-with-fault',
        sessionGeneration: 1,
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([guidanceThreat(StaticObstacleKind.curve)]),
        evaluatedAt: t0,
        capabilities: capabilities,
        systemCandidates: [
          systemFault(
            detectorId: 'gps_health',
            category: 'gps_unavailable',
            at: t0,
            audioAsset: 'audio/system_fault_warning.mp3',
          ),
        ],
        ownSpeedMetersPerSecond: 4,
      );

      expect(result.snapshot.audioDirective?.asset, 'audio/curve_warning.mp3');
      expect(result.snapshot.oneShotAudioCues, isEmpty);
      expect(
        result.snapshot.activeAlerts
            .firstWhere(
                (alert) => alert.candidate.category == 'gps_unavailable')
            .candidate
            .audioAsset,
        isNull,
      );
    });

    test('無音のsystem faultが表示primaryでも鳴っている持続音を消さない', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-silent-fault',
        sessionGeneration: 1,
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([guidanceThreat(StaticObstacleKind.reverse)]),
        evaluatedAt: t0,
        capabilities: capabilities,
        systemCandidates: [
          systemFault(
            detectorId: 'position_sharing',
            category: 'position_sharing_unavailable',
            at: t0,
          ),
        ],
        ownSpeedMetersPerSecond: 4,
      );

      expect(
        result.state.primaryAlert?.candidate.category,
        'position_sharing_unavailable',
      );
      // 表示primaryが無音でも、音声の対象は独立に選ばれる。
      expect(result.snapshot.audioDirective, isNotNull);
      expect(
        result.snapshot.audioDirective!.asset,
        'audio/reverse_warning.mp3',
      );
    });

    test('system faultは確定時も5分後も無音で表示を維持する', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-visual-first-fault',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second) =>
          orchestrator.processAssessment(
            assessment: assessment(const []),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: const CapabilitySnapshot(
              gpsUsable: true,
              staticProfileUsable: true,
              audioUsable: true,
              dynamicReceiveUsable: false,
            ),
            systemCandidates: [
              systemFault(
                detectorId: 'dynamic_receive',
                category: 'other_boat_receive_unavailable',
                at: t0.add(Duration(seconds: second)),
                audioAsset: 'audio/other_boat_warning.mp3',
              ),
            ],
          );

      final confirmed = step(0);
      expect(confirmed.snapshot.audioDirective, isNull);
      expect(confirmed.snapshot.oneShotAudioCues, isEmpty);

      for (var second = 1; second <= 5; second++) {
        final quiet = step(second);
        expect(quiet.snapshot.oneShotAudioCues, isEmpty);
        expect(quiet.snapshot.audioDirective, isNull);
        // 表示は消さない(原則1)。
        expect(
          quiet.snapshot.activeAlerts.single.candidate.category,
          'other_boat_receive_unavailable',
        );
        expect(quiet.snapshot.visualDirective.orderedAlertIds, hasLength(1));
      }

      final justBefore = step(299);
      expect(justBefore.snapshot.oneShotAudioCues, isEmpty);

      final recued = step(300);
      expect(recued.snapshot.oneShotAudioCues, isEmpty);
      expect(recued.snapshot.audioDirective, isNull);
      expect(recued.snapshot.visualDirective.orderedAlertIds, hasLength(1));
    });

    test('読み上げは同時に2本鳴らさない(橋と他艇が重なっても1本)', () {
      // 全アセットが読み上げ音声になったので、2本流すと
      // どちらも聞き取れない。1本を確実に伝えるほうが良い。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-no-overlap',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second) =>
          orchestrator.processAssessment(
            assessment: assessment([
              boatThreat(boatId: 'boat-a'),
              staticThreat(
                obstacleId: 'bridge_main',
                sourceId: 'bridge_main',
                kind: StaticObstacleKind.bridge,
                entrySeconds: 3,
              ),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 4,
          );

      for (var second = 0; second <= 5; second++) {
        final snapshot = step(second).snapshot;
        expect(
          snapshot.oneShotAudioCues,
          isEmpty,
          reason: '$second秒: 2本目のプレイヤーへ回すと読み上げが重なる',
        );
        // 持続音チャンネルは常に1本だけ。
        expect(snapshot.audioDirective, isNotNull);
      }
    });

    test('橋だけなら持続音チャンネルで鳴る(取り合いに負けて消えない)', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-bridge-alone',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second) =>
          orchestrator.processAssessment(
            assessment: assessment([
              staticThreat(
                obstacleId: 'bridge_main',
                sourceId: 'bridge_main',
                kind: StaticObstacleKind.bridge,
                entrySeconds: 3,
              ),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 4,
          );

      step(0);
      final result = step(1);
      expect(
        result.snapshot.audioDirective?.asset,
        'audio/bridge_warning.mp3',
      );
      // 橋も橋脚と同じ物理警告ロジックを使う。
      expect(
        result.snapshot.audioDirective?.mode,
        AudioDirectiveMode.loop,
      );
    });

    test('区域内にいる間は2回1組でカーブを読み上げ直す', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-guidance-repeat',
        sessionGeneration: 1,
      );
      AlertCandidate step(int second) => orchestrator
          .processAssessment(
            assessment: assessment([guidanceThreat(StaticObstacleKind.curve)]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 4,
          )
          .snapshot
          .activeAlerts
          .single
          .candidate;

      // 1回だけでは聞き逃す。区域内にいる限り鳴らし直す。
      final entryId = step(0).audioEventId;
      expect(entryId, isNotNull);
      expect(step(0).reasonCodes, contains('GUIDANCE_ENTRY'));

      // 5秒経つまでは同じイベントID = 鳴り直さない。
      for (var second = 1; second <= 4; second++) {
        expect(step(second).audioEventId, entryId);
      }

      final firstRepeat = step(5);
      expect(firstRepeat.audioEventId, isNot(entryId));
      expect(firstRepeat.reasonCodes, contains('GUIDANCE_REPEAT'));
      // 資産は変わらない。同じ読み上げをもう一度鳴らすだけ。
      expect(firstRepeat.audioAsset, 'audio/curve_warning.mp3');

      // ここまでが1組(2回)。組を終えたら次の組まで静寂を置く。
      // 均等5秒で鳴らし続けると聞き手が慣れて無視するため、
      // 組にして体感のうるささを下げる(S3-08)。
      for (var second = 6; second <= 19; second++) {
        expect(
          step(second).audioEventId,
          firstRepeat.audioEventId,
          reason: '組の直後は静寂を置く($second 秒)',
        );
      }
      // 静寂(15秒)が明けたら次の組の1回目。
      final secondBurst = step(20);
      expect(secondBurst.audioEventId, isNot(firstRepeat.audioEventId));
      expect(secondBurst.reasonCodes, contains('GUIDANCE_REPEAT'));
      // 組の中は再び5秒間隔。
      expect(step(24).audioEventId, secondBurst.audioEventId);
      expect(step(25).audioEventId, isNot(secondBurst.audioEventId));
    });

    test('衝突警告に負けている間もカーブの周期は進み、復帰後に鳴り直す', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-guidance-repeat-yield',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second, {required bool boat}) =>
          orchestrator.processAssessment(
            assessment: assessment([
              if (boat) boatThreat(boatId: 'boat-a'),
              guidanceThreat(StaticObstacleKind.curve),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 4,
          );

      step(0, boat: false);
      // 他艇が現れている間、カーブは無音(重ねない)。
      for (var second = 1; second <= 6; second++) {
        final result = step(second, boat: true);
        expect(result.snapshot.oneShotAudioCues, isEmpty);
        expect(
          result.snapshot.audioDirective?.asset,
          'audio/other_boat_warning.mp3',
        );
      }
      // 他艇の解除が済んだら、進んでいた周期のイベントIDで読み上げが戻る。
      String? asset;
      for (var second = 7; second <= 26; second++) {
        asset = step(second, boat: false).snapshot.audioDirective?.asset;
        if (asset == 'audio/curve_warning.mp3') break;
      }
      expect(asset, 'audio/curve_warning.mp3');
    });

    test('区域を出れば周期は止まり、再進入で1回目から始まる', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-guidance-exit',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second, {required bool inside}) =>
          orchestrator.processAssessment(
            assessment: assessment(
              inside ? [guidanceThreat(StaticObstacleKind.curve)] : const [],
            ),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 4,
          );

      step(0, inside: true);
      // 退出中は候補そのものが消える。
      for (var second = 1; second <= 10; second++) {
        step(second, inside: false);
      }
      // 再武装(5秒)を満たしてから再進入すると、1回目として鳴る。
      final reentry = step(11, inside: true);
      final candidate = reentry.snapshot.activeAlerts.single.candidate;
      expect(candidate.reasonCodes, contains('GUIDANCE_ENTRY'));
      expect(candidate.audioAsset, 'audio/curve_warning.mp3');
    });

    test('逆走の再武装は60秒、カーブは5秒のまま', () {
      String? audioAssetOf(SafetyOrchestratorResult result) =>
          result.snapshot.activeAlerts.single.candidate.audioAsset;

      SafetyOrchestratorResult run(
        SafetyOrchestrator orchestrator,
        StaticObstacleKind kind,
        int second, {
        required bool inside,
      }) =>
          orchestrator.processAssessment(
            assessment: assessment(inside ? [guidanceThreat(kind)] : const []),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 4,
          );

      final reverse = SafetyOrchestrator(
        sessionId: 'session-reverse-rearm',
        sessionGeneration: 1,
      );
      expect(
        audioAssetOf(run(reverse, StaticObstacleKind.reverse, 0, inside: true)),
        'audio/reverse_warning.mp3',
      );
      run(reverse, StaticObstacleKind.reverse, 1, inside: false);
      // 10秒で戻ってきても鳴らない(カーブの5秒なら鳴ってしまう)。
      expect(
        audioAssetOf(
          run(reverse, StaticObstacleKind.reverse, 11, inside: true),
        ),
        isNull,
      );
      run(reverse, StaticObstacleKind.reverse, 12, inside: false);
      expect(
        audioAssetOf(
          run(reverse, StaticObstacleKind.reverse, 73, inside: true),
        ),
        'audio/reverse_warning.mp3',
      );

      final curve = SafetyOrchestrator(
        sessionId: 'session-curve-rearm',
        sessionGeneration: 1,
      );
      expect(
        audioAssetOf(run(curve, StaticObstacleKind.curve, 0, inside: true)),
        'audio/curve_warning.mp3',
      );
      run(curve, StaticObstacleKind.curve, 1, inside: false);
      expect(
        audioAssetOf(run(curve, StaticObstacleKind.curve, 7, inside: true)),
        'audio/curve_warning.mp3',
      );
    });

    test('方向確認済みの逆走は表示を即時に出し、音声だけ6秒待つ', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-reverse-confirm',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second, {required bool inside}) =>
          orchestrator.processAssessment(
            assessment: assessment(
              inside
                  ? [
                      guidanceThreat(
                        StaticObstacleKind.reverse,
                        reverseDirectionConfirmed: true,
                      ),
                    ]
                  : const [],
            ),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 4,
          );

      for (var second = 0; second <= 5; second++) {
        final snapshot = step(second, inside: true).snapshot;
        // 候補・バナー用の状態は即時に残す。音だけを待たせる。
        expect(snapshot.activeAlerts, hasLength(1));
        final candidate = snapshot.activeAlerts.single.candidate;
        expect(candidate.reasonCodes, contains('REVERSE_CONFIRM_PENDING'));
        expect(candidate.audioAsset, isNull);
        expect(
            snapshot.audioDirective?.asset, isNot('audio/reverse_warning.mp3'));
      }

      final confirmed = step(6, inside: true).snapshot;
      final confirmedCandidate = confirmed.activeAlerts.single.candidate;
      expect(confirmedCandidate.audioAsset, 'audio/reverse_warning.mp3');
      expect(confirmedCandidate.reasonCodes,
          isNot(contains('REVERSE_CONFIRM_PENDING')));
      expect(confirmed.audioDirective?.asset, 'audio/reverse_warning.mp3');

      // 退出すると確認状態を即座に消す。再進入では60秒のrearmとは独立して
      // 再び6秒連続を要求する。
      step(7, inside: false);
      final reentered =
          step(8, inside: true).snapshot.activeAlerts.single.candidate;
      expect(reentered.reasonCodes, contains('REVERSE_CONFIRM_PENDING'));
      expect(reentered.audioAsset, isNull);
    });

    test('逆走音声をオフにしても表示を残し、オンに戻せば次の読み上げで鳴る', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-reverse-audio-toggle',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second) =>
          orchestrator.processAssessment(
            assessment: assessment([
              guidanceThreat(
                StaticObstacleKind.reverse,
                reverseDirectionConfirmed: true,
              ),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 4,
          );

      // 方向確認を完了してから止める。検知・表示は設定とは独立である。
      for (var second = 0; second <= 6; second++) {
        step(second);
      }
      final beforeMute = step(6).snapshot.audioDirective!;
      expect(beforeMute.asset, 'audio/reverse_warning.mp3');

      orchestrator.setReverseGuidanceAudioEnabled(false);
      final muted = step(7).snapshot;
      expect(muted.activeAlerts, hasLength(1));
      expect(muted.visualDirective.orderedAlertIds, hasLength(1));
      expect(muted.activeAlerts.single.candidate.category, 'reverse');
      expect(muted.activeAlerts.single.candidate.audioAsset, isNull);
      expect(
        muted.activeAlerts.single.candidate.reasonCodes,
        contains('REVERSE_AUDIO_DISABLED'),
      );
      expect(muted.audioDirective, isNull);

      // オンへ戻しても、オフにする前のeventIdを再利用しない。単発音の
      // 重複防止が同じIDを二度再生しないため、次の評価で新しいIDを作る。
      orchestrator.setReverseGuidanceAudioEnabled(true);
      final resumed = step(8).snapshot.audioDirective!;
      expect(resumed.asset, 'audio/reverse_warning.mp3');
      expect(resumed.eventId, isNot(beforeMute.eventId));
    });

    test('桜川の逆走注意は既定で表示だけにし、切り替えれば鳴る。霞ヶ浦は既定で鳴る', () {
      SafetyOrchestratorResult Function(int) stepper(
        SafetyOrchestrator orchestrator,
        String laneId,
      ) =>
          (second) => orchestrator.processAssessment(
                assessment: assessment([
                  guidanceThreat(
                    StaticObstacleKind.reverse,
                    obstacleId: 'channel_reverse_$laneId',
                    reverseDirectionConfirmed: true,
                  ),
                ]),
                evaluatedAt: t0.add(Duration(seconds: second)),
                capabilities: capabilities,
                ownSpeedMetersPerSecond: 4,
              );

      final sakuragawa = SafetyOrchestrator(
        sessionId: 'session-sakuragawa-reverse',
        sessionGeneration: 1,
      );
      expect(sakuragawa.sakuragawaReverseGuidanceAudioEnabled, isFalse);
      final sakuraStep = stepper(sakuragawa, 'lane_sakuragawa_upstream_return');
      for (var second = 0; second <= 6; second++) {
        sakuraStep(second);
      }
      final silent = sakuraStep(7).snapshot;
      // 判定・表示は残し、音だけ出さない。
      expect(silent.activeAlerts, hasLength(1));
      expect(silent.activeAlerts.single.candidate.category, 'reverse');
      expect(silent.activeAlerts.single.candidate.audioAsset, isNull);
      expect(silent.activeAlerts.single.candidate.reasonCodes,
          contains('REVERSE_AUDIO_SAKURAGAWA_OFF'));
      expect(silent.audioDirective, isNull);

      sakuragawa.setSakuragawaReverseGuidanceAudioEnabled(true);
      expect(sakuraStep(8).snapshot.audioDirective?.asset,
          'audio/reverse_warning.mp3');

      sakuragawa.setSakuragawaReverseGuidanceAudioEnabled(false);
      expect(sakuraStep(9).snapshot.audioDirective, isNull);

      final kasumigaura = SafetyOrchestrator(
        sessionId: 'session-kasumigaura-reverse',
        sessionGeneration: 1,
      );
      final lakeStep = stepper(kasumigaura, 'lane_kasumikagaura_return');
      for (var second = 0; second <= 5; second++) {
        lakeStep(second);
      }
      expect(lakeStep(6).snapshot.audioDirective?.asset,
          'audio/reverse_warning.mp3');
    });

    test('逆走音声をオフにしても他艇の警告音はそのまま鳴る', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-reverse-audio-toggle-other-boat',
        sessionGeneration: 1,
      )..setReverseGuidanceAudioEnabled(false);

      final result = orchestrator.processAssessment(
        assessment: assessment([
          boatThreat(boatId: 'boat-a'),
          guidanceThreat(StaticObstacleKind.reverse),
        ]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 4,
      );

      expect(result.snapshot.audioDirective?.asset,
          'audio/other_boat_warning.mp3');
      final reverse = result.snapshot.activeAlerts.firstWhere(
        (alert) => alert.candidate.category == 'reverse',
      );
      expect(reverse.candidate.audioAsset, isNull);
      expect(reverse.candidate.reasonCodes, contains('REVERSE_AUDIO_DISABLED'));
    });
  });

  group('低速時の音声静音', () {
    test('3秒後に橋脚だけを静音し、漕ぎ出した1測位で復帰する', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-low-speed-pier',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second, double speed) =>
          orchestrator.processAssessment(
            assessment: assessment([
              staticThreat(
                obstacleId: 'bridgepier_nioi_1',
                bridgeId: 'bridge_nioi',
                kind: StaticObstacleKind.bridgePier,
                distanceMeters: 1,
                entrySeconds: 3,
              ),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: speed,
          );

      expect(step(0, 1.0).snapshot.audioDirective, isNotNull);
      expect(step(2, 1.0).snapshot.audioDirective, isNotNull);
      final muted = step(3, 1.0).snapshot;
      expect(muted.activeAlerts, hasLength(1));
      expect(muted.activeAlerts.single.candidate.audioAsset, isNull);
      expect(muted.audioDirective, isNull);

      final resumed = step(4, 2.0).snapshot;
      expect(resumed.activeAlerts.single.candidate.audioAsset,
          'audio/bridge_pier_warning.mp3');
    });

    test('抑制規則は下げるだけで、下げた結果を上書きしない', () {
      // 低速静音で visualOnly にした岸の警告が、安定停止の分岐で
      // singleAction へ「戻って」いた(`baseBehavior` を見て代入していた)。
      // 2026-08-05 の実機ログでは、これが桟橋で292サンプル鳴っていた
      // `PRESENTATION_STABLE_STOP_SINGLE` の正体である。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-suppression-monotonic',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second) =>
          orchestrator.processAssessment(
            assessment: assessment([
              staticThreat(
                obstacleId: 'shore_north_24',
                sourceId: 'shore_north',
                overlap: true,
                distanceMeters: 4,
              ),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            // 分速100m未満。橋の下・岸際で休憩している正常な運用。
            ownSpeedMetersPerSecond: 0.2,
          );

      // 3秒で低速静音が確定し、5秒で安定停止も確定する。
      // そのあとも音が戻らないこと。
      for (var second = 0; second <= 12; second++) {
        final snapshot = step(second).snapshot;
        if (second < 3) continue;
        expect(
          snapshot.audioDirective,
          isNull,
          reason: '$second秒目で音が戻っている',
        );
        expect(
          snapshot.activeAlerts.single.candidate.behavior,
          AlertBehavior.visualOnly,
        );
      }
    });

    test('係留中に速度が0.4m/sをまたいでも静音は巻き戻らない', () {
      // 係留中の艇は波と測位ノイズで 0.0〜0.6m/s を往復する。
      // 単一のしきい値だと安定停止に入っては抜けるを繰り返し、
      // そのたびに静音の確定待ちが巻き戻って単発音が漏れていた。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-stop-hysteresis',
        sessionGeneration: 1,
      );
      const wobble = <double>[0.2, 0.5, 0.1, 0.6, 0.3, 0.55, 0.15];
      SafetyOrchestratorResult step(int second, double speed) =>
          orchestrator.processAssessment(
            assessment: assessment([
              // 重なりではなく「到達予測のある」脅威にする。重なりは
              // 「縮まっていなければ表示のみ」という別規則が先に効くため、
              // ここで見たい静音の巻き戻りが隠れてしまう。
              staticThreat(
                obstacleId: 'shore_north_24',
                sourceId: 'shore_north',
                distanceMeters: 4,
                entrySeconds: 3,
              ),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: speed,
          );

      for (var second = 0; second <= 20; second++) {
        final snapshot = step(second, wobble[second % wobble.length]).snapshot;
        if (second < 3) continue;
        expect(
          snapshot.audioDirective,
          isNull,
          reason: '$second秒目で音が漏れている',
        );
      }

      // 本当に漕ぎ出せば(0.8m/s以上)、従来どおり鳴る。
      expect(step(21, 2.0).snapshot.audioDirective, isNotNull);
    });

    test('不確かさでのみ重なる候補は低速時に表示だけへ落とす', () {
      // GPS帯を含めたときだけ重なる候補(`gps_guard_entry`)は、測位が疎に
      // なるほど現れやすくなる。停止中にこれで鳴らすと、測位品質の低下が
      // そのまま過剰警告に化ける(2026-08-05 実機ログ: 桟橋で31回)。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-uncertainty-only',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second, double speed) =>
          orchestrator.processAssessment(
            assessment: assessment([
              staticThreat(
                obstacleId: 'shore_north_24',
                sourceId: 'shore_north',
                overlap: true,
                distanceMeters: 4,
                reasonCodes: const [
                  'continuous_domain_entry',
                  'gps_guard_entry',
                ],
              ),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: speed,
          );

      // 停止直後の1測位目から表示だけにする。3秒の確定待ちを持たないのは、
      // 有意接近のたびに巻き戻る確定待ちでは測位が疎な場面で成立しないため。
      final stopped = step(0, 0.2).snapshot;
      expect(stopped.activeAlerts, hasLength(1));
      expect(stopped.audioDirective, isNull);
      expect(
        stopped.activeAlerts.single.candidate.reasonCodes,
        contains('PRESENTATION_UNCERTAINTY_ONLY_VISUAL'),
      );

      // 漕ぎ出せば従来どおり鳴る。検知そのものは一切変えていない。
      final moving = step(1, 3.0).snapshot;
      expect(moving.audioDirective, isNotNull);
    });

    test('不確かさだけの他艇接近は、相手が動く又は速度不明なら音を維持する', () {
      // boatThreat の重なりに GPS 帯だけで入ったことを表す。
      // reason code は候補化後に付くため、専用の脅威を組み立てる。
      RiskAssessment uncertaintyBoatAssessment() => assessment([
            RiskThreat(
              level: CollisionRiskLevel.lv3,
              threat: ThreatInfo(
                kind: ThreatKind.boat,
                position: const LatLng(36.0, 140.0),
                boatId: 'other-uncertain',
                distanceMeters: 4,
                continuousIntersection: const ContinuousIntersection(
                  intersects: true,
                  currentOverlap: true,
                  firstEntryTimeSeconds: 0,
                  firstExitTimeSeconds: 2,
                  minimumSeparationMeters: 0,
                  reasonCodes: ['gps_guard_entry'],
                ),
              ),
            ),
          ]);

      SafetyOrchestratorResult uncertainRun(double? otherSpeed) {
        final orchestrator = SafetyOrchestrator(
          sessionId: 'session-uncertainty-other-${otherSpeed ?? 'unknown'}',
          sessionGeneration: 1,
        );
        return orchestrator.processAssessment(
          assessment: uncertaintyBoatAssessment(),
          evaluatedAt: t0,
          capabilities: capabilities,
          ownSpeedMetersPerSecond: 0.2,
          otherBoatSpeedById: {'other-uncertain': otherSpeed},
        );
      }

      expect(uncertainRun(2.0).snapshot.audioDirective, isNotNull);
      expect(uncertainRun(null).snapshot.audioDirective, isNotNull);

      final stopped = uncertainRun(0.1).snapshot;
      expect(stopped.audioDirective, isNull);
      expect(
        stopped.activeAlerts.single.candidate.reasonCodes,
        contains('PRESENTATION_UNCERTAINTY_ONLY_VISUAL'),
      );
    });

    test('区域案内は2回1組で鳴らし、組の間隔を伸ばす(S3-08)', () {
      // 逆走は「入った」という一度きりの事実ではなく、是正されるまで
      // 続く状態である。実機ログの逆走警告は誤検知ではなく実際に
      // 逆走していた。回数で打ち切ると、状態が続いているのに黙る。
      //
      // うるささは頻度で解く。2回鳴らして静寂、が1組。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-guidance-burst',
        sessionGeneration: 1,
      );
      final firedAt = <int>[];
      String? previous;
      for (var second = 0; second <= 300; second += 1) {
        final result = orchestrator.processAssessment(
          assessment: assessment([
            guidanceThreat(StaticObstacleKind.curve),
          ]),
          evaluatedAt: t0.add(Duration(seconds: second)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: 3,
        );
        final eventId = result.snapshot.audioDirective?.eventId;
        if (eventId != null && eventId != previous) {
          previous = eventId;
          firedAt.add(second);
        }
      }

      // 5分居続けても鳴り止まない。打ち切らないことが要件である。
      expect(firedAt.length, greaterThan(6));

      // 組の1回目と2回目は短い間隔(5秒)で続く。
      expect(firedAt[1] - firedAt[0], 5);
      expect(firedAt[3] - firedAt[2], 5);

      // 組と組のあいだは空く。しかも回を追うごとに広がる。
      final firstIdle = firedAt[2] - firedAt[1];
      final secondIdle = firedAt[4] - firedAt[3];
      expect(firstIdle, greaterThan(5));
      expect(secondIdle, greaterThan(firstIdle));

      // 上限で頭打ちになり、間延びし続けない。
      final gaps = <int>[
        for (var i = 1; i < firedAt.length; i++) firedAt[i] - firedAt[i - 1],
      ];
      expect(gaps.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(60));

      // 均等5秒なら61回。組にすることで大きく減る。
      expect(firedAt.length, lessThan(20));
    });

    test('他艇のGPS帯だけの重なりは、バンドを1段下げない(S3-06)', () {
      // 艇間の相対誤差は共通誤差が相殺してほぼ0であり(2026-08-06 実機:
      // 真値1.5〜2mに対しraw位置差 中央値1.7m)、不確かさは
      // ProtectionBudget の相対合成で領域として表現済みである。
      // ここで重ねてバンドを下げると二重に保守的になる。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-boat-guard-no-demotion',
        sessionGeneration: 1,
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([
          RiskThreat(
            level: CollisionRiskLevel.lv3,
            threat: ThreatInfo(
              kind: ThreatKind.boat,
              position: const LatLng(36.0, 140.0),
              boatId: 'other-guard',
              distanceMeters: 4,
              // GPS帯込みでのみ重なった候補。実機の評価器はここを
              // uncertain にし、候補の confidence が 0.7 になる。
              confidence: ThreatConfidence.uncertain,
              continuousIntersection: const ContinuousIntersection(
                intersects: true,
                currentOverlap: true,
                firstEntryTimeSeconds: 0,
                firstExitTimeSeconds: 2,
                minimumSeparationMeters: 0,
                reasonCodes: ['gps_guard_entry'],
              ),
            ),
          ),
        ]),
        evaluatedAt: t0,
        capabilities: capabilities,
        // 自艇は航行中。低速静音の分岐へは入らない。
        ownSpeedMetersPerSecond: 3,
        otherBoatSpeedById: const {'other-guard': 2.0},
      );
      final candidate = result.snapshot.activeAlerts.single.candidate;
      // 降格が効いていないことの確認。confidence は 0.7 のままである。
      expect(candidate.confidence, lessThan(1.0));
      expect(candidate.behavior, AlertBehavior.continuousAction);
    });

    test('静的区域のGPS帯だけの重なりは、接近中なら確実な候補と同じく鳴る(S3-06改)', () {
      // 危険区域は絶対座標に固定なので、自艇のGNSS誤差ぶんだけ広げた帯で
      // 「だけ」重なる候補は確度が低い。確度は鳴り始めの遅れ(10秒)で
      // 表すが、すでに重なっていれば到達は0秒なので鳴り始めの条件を満たす。
      // 2026-10-23 までは1段下げて断続音にしていた。重なった瞬間に音を
      // 弱めると、10秒前から鳴っていた音が到達の瞬間に止まってしまう。
      // 並走・係留(距離が縮まらない重なり)は別の分岐が表示のみへ落とす。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-static-guard-demotion',
        sessionGeneration: 1,
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([
          RiskThreat(
            level: CollisionRiskLevel.lv2,
            threat: ThreatInfo(
              kind: ThreatKind.obstacle,
              position: const LatLng(36.0, 140.0),
              obstacleKind: StaticObstacleKind.driftwood,
              obstacleId: 'driftwood-guard',
              distanceMeters: 4,
              confidence: ThreatConfidence.uncertain,
              continuousIntersection: const ContinuousIntersection(
                intersects: true,
                currentOverlap: true,
                firstEntryTimeSeconds: 0,
                firstExitTimeSeconds: 2,
                minimumSeparationMeters: 0,
                reasonCodes: ['gps_guard_entry'],
              ),
            ),
          ),
        ]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 3,
      );
      final candidate = result.snapshot.activeAlerts.single.candidate;
      expect(candidate.confidence, lessThan(1.0));
      expect(candidate.behavior, AlertBehavior.continuousAction);
    });

    test('確度の高い他艇接近は、低速になった直後(3秒の確定前)は鳴る', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-definite-other-at-rest',
        sessionGeneration: 1,
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([boatThreat(boatId: 'other-definite')]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 0.2,
        otherBoatSpeedById: const {'other-definite': 2.0},
      );
      expect(result.snapshot.audioDirective, isNotNull);
    });

    test('確度の高い候補は、低速になった直後(3秒の確定前)は鳴る', () {
      // 不確かさによる抑制が、実体の重なりまで巻き込まないことを固定する。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-definite-at-rest',
        sessionGeneration: 1,
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([
          staticThreat(
            obstacleId: 'driftwood_1',
            kind: StaticObstacleKind.driftwood,
            overlap: true,
            distanceMeters: 1,
            reasonCodes: const ['continuous_domain_entry'],
          ),
        ]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 0.2,
      );
      expect(
          result.snapshot.audioDirective?.asset, 'audio/driftwood_warning.mp3');
    });

    // 2026-11-07 利用者決定: 自艇が分速100mより遅い間は、すべての警告の
    // 音を止める。他艇も、相手の速度が分からなくても止める。表示は残す。
    test('低速が3秒続くと流木も他艇も音を止め、表示は残す', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-low-speed-all',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second) =>
          orchestrator.processAssessment(
            assessment: assessment([
              staticThreat(
                obstacleId: 'driftwood_1',
                kind: StaticObstacleKind.driftwood,
                distanceMeters: 1,
                entrySeconds: 3,
              ),
              // 相手の速度は渡さない(分からない)。
              boatThreat(boatId: 'other-unknown-speed'),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 1.0,
          );
      expect(step(0).snapshot.audioDirective, isNotNull);
      step(1);
      step(2);
      final afterConfirmation = step(3).snapshot;
      expect(afterConfirmation.audioDirective, isNull);
      expect(afterConfirmation.activeAlerts, hasLength(2));
      for (final alert in afterConfirmation.activeAlerts) {
        expect(alert.candidate.behavior, AlertBehavior.visualOnly);
        expect(
          alert.candidate.reasonCodes,
          contains('PRESENTATION_LOW_SPEED_SILENT'),
        );
      }
    });

    test('分速100m以上に戻れば、低速の間に出ていた警告が鳴る', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-low-speed-resume',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second, double speed) =>
          orchestrator.processAssessment(
            assessment: assessment([boatThreat(boatId: 'other-1')]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: speed,
          );
      for (var second = 0; second <= 3; second++) {
        step(second, 0.5);
      }
      expect(step(4, 0.5).snapshot.audioDirective, isNull);
      expect(step(5, 2.0).snapshot.audioDirective, isNotNull);
    });

    test('自艇の速度が分からないときは低速とみなさず鳴らす', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-low-speed-unknown',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult? last;
      for (var second = 0; second <= 4; second++) {
        last = orchestrator.processAssessment(
          assessment: assessment([boatThreat(boatId: 'other-1')]),
          evaluatedAt: t0.add(Duration(seconds: second)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: null,
        );
      }
      expect(last!.snapshot.audioDirective, isNotNull);
    });

    test('低速が3秒続くとカーブの読み上げも止める', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-low-speed-curve',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult? last;
      for (var second = 0; second <= 3; second++) {
        last = orchestrator.processAssessment(
          assessment: assessment(const []),
          evaluatedAt: t0.add(Duration(seconds: second)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: 1.0,
        );
      }
      last = orchestrator.processAssessment(
        assessment: assessment([
          RiskThreat(
            level: CollisionRiskLevel.lv1,
            threat: ThreatInfo(
              kind: ThreatKind.obstacle,
              position: const LatLng(36, 140),
              obstacleKind: StaticObstacleKind.curve,
              obstacleId: 'curve-a',
            ),
          ),
        ]),
        evaluatedAt: t0.add(const Duration(seconds: 4)),
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 1.0,
      );
      expect(last.snapshot.audioDirective, isNull);
      expect(last.snapshot.activeAlerts, hasLength(1));
    });
  });

  // ---- 5. 測位欠測による音声エピソードの再武装 ----

  group('測位欠測と音声エピソード', () {
    test('数秒消えて戻った同じ脅威は単発音を鳴らし直さない', () {
      // GPSが数秒途絶えると候補が消える。復帰した瞬間に「新しい脅威」として
      // 単発音が鳴り直していた(2026-08-05 実機ログ: 桟橋で8秒周期に同期)。
      // 測位の欠測は脅威が消えた証拠ではない。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-gap-rearm',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second, {required bool present}) =>
          orchestrator.processAssessment(
            assessment: assessment([
              if (present)
                staticThreat(
                  obstacleId: 'driftwood_1',
                  kind: StaticObstacleKind.driftwood,
                  distanceMeters: 2,
                  entrySeconds: 3,
                ),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 3.0,
          );

      final first = step(0, present: true).snapshot;
      final firstEventId = first.audioDirective?.eventId;
      expect(firstEventId, isNotNull);

      // 3秒の欠測。候補が消えるが、音声エピソードは据え置く。
      step(1, present: false);
      step(2, present: false);
      step(3, present: false);

      final resumed = step(4, present: true).snapshot;
      expect(resumed.audioDirective, isNotNull);
      expect(
        resumed.audioDirective!.eventId,
        firstEventId,
        reason: 'eventIdが同じなら use_alert の重複排除で鳴り直さない',
      );
    });

    test('保持時間を超えて消えた脅威は新しいエピソードとして鳴らし直す', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-gap-expired',
        sessionGeneration: 1,
      );
      SafetyOrchestratorResult step(int second, {required bool present}) =>
          orchestrator.processAssessment(
            assessment: assessment([
              if (present)
                staticThreat(
                  obstacleId: 'driftwood_1',
                  kind: StaticObstacleKind.driftwood,
                  distanceMeters: 2,
                  entrySeconds: 3,
                ),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 3.0,
          );

      final first = step(0, present: true).snapshot;
      final firstEventId = first.audioDirective?.eventId;
      expect(firstEventId, isNotNull);

      // 既定の保持時間は5秒。それを超えたら本当に離れたと扱う。
      for (var second = 1; second <= 8; second++) {
        step(second, present: false);
      }
      final resumed = step(9, present: true).snapshot;
      expect(resumed.audioDirective, isNotNull);
      expect(resumed.audioDirective!.eventId, isNot(firstEventId));
    });
  });

  // ---- 6. 桟橋エリア ----

  group('桟橋エリア', () {
    // 桟橋を囲む小さな四角形。実座標はプロットツールで入れる。
    const dock = <LatLng>[
      LatLng(36.0830, 140.2140),
      LatLng(36.0830, 140.2150),
      LatLng(36.0836, 140.2150),
      LatLng(36.0836, 140.2140),
    ];
    const insideDock = LatLng(36.0833, 140.2145);
    const outsideDock = LatLng(36.0900, 140.2145);

    SafetyOrchestratorResult run({
      required List<List<LatLng>> areas,
      required LatLng? ownPosition,
      required double ownSpeed,
      required double? otherSpeed,
    }) {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-mooring',
        sessionGeneration: 1,
        mooringAreas: areas,
      );
      return orchestrator.processAssessment(
        assessment: assessment([boatThreat(boatId: 'other-1')]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: ownSpeed,
        ownPosition: ownPosition,
        otherBoatSpeedById: {'other-1': otherSpeed},
        healthyBoatIds: const {'other-1'},
      );
    }

    test('区域内で双方が低速なら他艇の連続音を止め、表示は残す', () {
      final result = run(
        areas: const [dock],
        ownPosition: insideDock,
        ownSpeed: 0.2,
        otherSpeed: 0.2,
      );
      expect(result.snapshot.audioDirective, isNull);
      final candidate = result.snapshot.activeAlerts.single.candidate;
      expect(candidate.category, 'other_boat');
      // 表示・内部レベル・記録は一切変えない。
      expect(candidate.internalPriority, CollisionRiskLevel.lv3.index);
      expect(
          candidate.reasonCodes, contains('PRESENTATION_MOORING_AREA_SILENT'));
      expect(result.state.activeAlerts, hasLength(1));
    });

    test('相手が動いていれば区域内でも従来どおり鳴る', () {
      final result = run(
        areas: const [dock],
        ownPosition: insideDock,
        ownSpeed: 0.2,
        otherSpeed: 2.0,
      );
      expect(result.snapshot.audioDirective?.asset,
          'audio/other_boat_warning.mp3');
    });

    test('自艇が動いていれば区域内でも従来どおり鳴る', () {
      final result = run(
        areas: const [dock],
        ownPosition: insideDock,
        ownSpeed: 3.0,
        otherSpeed: 0.2,
      );
      expect(result.snapshot.audioDirective?.asset,
          'audio/other_boat_warning.mp3');
    });

    test('相手の速度が取れないときは抑制しない', () {
      final result = run(
        areas: const [dock],
        ownPosition: insideDock,
        ownSpeed: 0.2,
        otherSpeed: null,
      );
      expect(result.snapshot.audioDirective?.asset,
          'audio/other_boat_warning.mp3');
    });

    test('区域外では一切影響しない', () {
      final result = run(
        areas: const [dock],
        ownPosition: outsideDock,
        ownSpeed: 0.2,
        otherSpeed: 0.2,
      );
      expect(result.snapshot.audioDirective?.asset,
          'audio/other_boat_warning.mp3');
    });

    test('区域内で低速なら岸の警告も止め、表示は残す', () {
      // 桟橋は定義上いつも岸の隣にあり、艇は必ず岸へ寄せて止める。
      // そこで岸の警告を鳴らすのは原則4に正面から当たる。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-mooring-shore',
        sessionGeneration: 1,
        mooringAreas: const [dock],
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([
          staticThreat(
            obstacleId: 'shore_north_24',
            sourceId: 'shore_north',
            overlap: true,
            distanceMeters: 4,
          ),
        ]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 0.2,
        ownPosition: insideDock,
      );
      // 3秒の確定待ちを挟まず、最初の1測位から止める。
      expect(result.snapshot.audioDirective, isNull);
      final candidate = result.snapshot.activeAlerts.single.candidate;
      expect(
          candidate.reasonCodes, contains('PRESENTATION_MOORING_AREA_SILENT'));
      expect(result.state.activeAlerts, hasLength(1));
    });

    test('区域内でも漕いでいれば岸の警告は従来どおり鳴る', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-mooring-shore-moving',
        sessionGeneration: 1,
        mooringAreas: const [dock],
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([
          staticThreat(
            obstacleId: 'shore_north_24',
            sourceId: 'shore_north',
            distanceMeters: 4,
            entrySeconds: 3,
          ),
        ]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 3.0,
        ownPosition: insideDock,
      );
      expect(result.snapshot.audioDirective?.asset, 'audio/shore_warning.mp3');
    });

    test('区域内では低速なら流木も確定待ちなしで止める', () {
      // 2026-11-07 利用者決定: 低速ならすべての警告の音を止める。桟橋エリアでは
      // 3秒の確定待ちも挟まない。
      final orchestrator = SafetyOrchestrator(
        sessionId: 'session-mooring-driftwood',
        sessionGeneration: 1,
        mooringAreas: const [dock],
      );
      final result = orchestrator.processAssessment(
        assessment: assessment([
          staticThreat(
            obstacleId: 'driftwood_1',
            kind: StaticObstacleKind.driftwood,
            overlap: true,
            distanceMeters: 1,
          ),
        ]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 0.2,
        ownPosition: insideDock,
      );
      expect(result.snapshot.audioDirective, isNull);
      expect(
        result.snapshot.activeAlerts.single.candidate.reasonCodes,
        contains('PRESENTATION_MOORING_AREA_SILENT'),
      );
    });

    test('桟橋エリアが無いプロファイルでも従来どおり鳴る', () {
      final result = run(
        areas: const [],
        ownPosition: insideDock,
        ownSpeed: 0.2,
        otherSpeed: 0.2,
      );
      expect(result.snapshot.audioDirective?.asset,
          'audio/other_boat_warning.mp3');
    });

    test('自艇の座標が取れないときは抑制しない', () {
      final result = run(
        areas: const [dock],
        ownPosition: null,
        ownSpeed: 0.2,
        otherSpeed: 0.2,
      );
      expect(result.snapshot.audioDirective?.asset,
          'audio/other_boat_warning.mp3');
    });
  });

  // ---- 7. 港の中(2026-11-03 R4) ----

  group('港の中', () {
    // 桟橋から航路の入口までを囲む四角形。実座標はプロットツールで入れる。
    const harbor = <LatLng>[
      LatLng(36.0810, 140.2130),
      LatLng(36.0810, 140.2180),
      LatLng(36.0830, 140.2180),
      LatLng(36.0830, 140.2130),
    ];
    const insideHarbor = LatLng(36.0820, 140.2150);
    const outsideHarbor = LatLng(36.0900, 140.2150);

    SafetyOrchestrator orchestrator(String id, {bool withHarbor = true}) =>
        SafetyOrchestrator(
          sessionId: 'session-harbor-$id',
          sessionGeneration: 1,
          harborAreas: withHarbor ? const [harbor] : const [],
          // 8+ の停止時間 8.15秒 + 1秒。
          harborShoreAudioStartDeadline: const Duration(milliseconds: 9150),
        );

    // 到達まで数秒ある候補は、最初の評価では確定しない(実機でも1秒後に確定)。
    // 1秒おきに3回評価した結果を見る。
    SafetyOrchestratorResult shore(
      SafetyOrchestrator o, {
      required LatLng? position,
      double? entrySeconds,
      bool overlap = false,
      List<String> reasonCodes = const ['continuous_domain_entry'],
      double ownSpeed = 1.1,
      StaticObstacleKind kind = StaticObstacleKind.shore,
    }) {
      late SafetyOrchestratorResult result;
      for (var second = 0; second < 3; second++) {
        result = o.processAssessment(
          assessment: assessment([
            staticThreat(
              obstacleId: '${kind.name}_north_25',
              sourceId: '${kind.name}_north',
              kind: kind,
              overlap: overlap,
              distanceMeters: 8,
              entrySeconds: entrySeconds,
              reasonCodes: reasonCodes,
            ),
          ]),
          evaluatedAt: t0.add(Duration(seconds: second)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: ownSpeed,
          ownPosition: position,
        );
      }
      return result;
    }

    test('港の中の岸は、停止時間＋1秒より先なら表示だけにする', () {
      final result =
          shore(orchestrator('far'), position: insideHarbor, entrySeconds: 12);
      expect(result.snapshot.audioDirective, isNull);
      final candidate = result.snapshot.activeAlerts.single.candidate;
      expect(candidate.reasonCodes, contains('PRESENTATION_HARBOR_SHORE_LEAD'));
      // 表示・記録は残す。
      expect(result.state.activeAlerts, hasLength(1));
    });

    test('港の中の岸は、停止時間＋1秒以内なら1回だけ読み上げる', () {
      final result =
          shore(orchestrator('near'), position: insideHarbor, entrySeconds: 8);
      final directive = result.snapshot.audioDirective;
      expect(directive?.asset, 'audio/shore_warning.mp3');
      expect(directive?.mode, AudioDirectiveMode.playOnce);
      expect(result.snapshot.activeAlerts.single.candidate.reasonCodes,
          contains('PRESENTATION_HARBOR_SINGLE'));
    });

    test('港の外の岸は今までどおり13秒前から繰り返す', () {
      final result = shore(orchestrator('outside'),
          position: outsideHarbor, entrySeconds: 12);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });

    test('港の区域が無ければ、港の中の座標でも今までどおり', () {
      final result = shore(orchestrator('none', withHarbor: false),
          position: insideHarbor, entrySeconds: 12);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });

    test('座標が無ければ港の中とみなさない', () {
      final result =
          shore(orchestrator('no-position'), position: null, entrySeconds: 12);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });

    test('港の中で、測位の誤差の円だけで岸に重なる候補は表示だけにする', () {
      final result = shore(
        orchestrator('uncertain'),
        position: insideHarbor,
        overlap: true,
        reasonCodes: const ['own_position_set_entry'],
      );
      expect(result.snapshot.audioDirective, isNull);
      expect(result.snapshot.activeAlerts.single.candidate.reasonCodes,
          contains('PRESENTATION_HARBOR_UNCERTAINTY_VISUAL'));
    });

    test('港の中でも杭は今までどおり鳴らす', () {
      final result = shore(orchestrator('pile'),
          position: insideHarbor,
          entrySeconds: 12,
          kind: StaticObstacleKind.pile);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });

    SafetyOrchestratorResult boat(SafetyOrchestrator o,
            {required double ownSpeed, required double? otherSpeed}) =>
        o.processAssessment(
          assessment: assessment([boatThreat(boatId: 'other-1')]),
          evaluatedAt: t0,
          capabilities: capabilities,
          ownSpeedMetersPerSecond: ownSpeed,
          ownPosition: insideHarbor,
          otherBoatSpeedById: {'other-1': otherSpeed},
          healthyBoatIds: const {'other-1'},
        );

    test('港の中で自艇も相手も分速100m未満なら、他艇を1回だけ読み上げる', () {
      final result =
          boat(orchestrator('boat-slow'), ownSpeed: 0.5, otherSpeed: 1.5);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.playOnce);
      final candidate = result.snapshot.activeAlerts.single.candidate;
      expect(candidate.reasonCodes, contains('PRESENTATION_HARBOR_SINGLE'));
      expect(candidate.internalPriority, CollisionRiskLevel.lv3.index);
    });

    test('港の中でも相手が分速100m以上なら他艇は今までどおり繰り返す', () {
      final result =
          boat(orchestrator('boat-fast'), ownSpeed: 0.5, otherSpeed: 2.5);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });

    test('港の中でも相手の速度が分からなければ他艇は繰り返す', () {
      final result =
          boat(orchestrator('boat-unknown'), ownSpeed: 0.5, otherSpeed: null);
      expect(result.snapshot.audioDirective?.mode, AudioDirectiveMode.loop);
    });

    test('港の中では逆走注意を読み上げない(表示は残す)', () {
      final o = orchestrator('reverse');
      final result = o.processAssessment(
        assessment: assessment([guidanceThreat(StaticObstacleKind.reverse)]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 2.5,
        ownPosition: insideHarbor,
      );
      expect(result.snapshot.audioDirective, isNull);
      expect(result.snapshot.activeAlerts.single.candidate.reasonCodes,
          contains('PRESENTATION_HARBOR_GUIDANCE_SILENT'));
    });

    test('港の外では逆走注意を今までどおり読み上げる', () {
      final o = orchestrator('reverse-outside');
      final result = o.processAssessment(
        assessment: assessment([guidanceThreat(StaticObstacleKind.reverse)]),
        evaluatedAt: t0,
        capabilities: capabilities,
        ownSpeedMetersPerSecond: 2.5,
        ownPosition: outsideHarbor,
      );
      expect(
          result.snapshot.audioDirective?.asset, 'audio/reverse_warning.mp3');
    });
  });

  // ---- 同じ向きに漕ぐ艇(並走・縦列。2026-11-09 利用者決定) ----

  group('同じ向きの他艇', () {
    const start = LatLng(36.075, 140.21);
    const heading = 115.0;

    Boat boat(
      String id,
      int second, {
      double lateral = 0,
      double along = 0,
      double boatHeading = heading,
    }) {
      final forward = computeOffset(start, 3.5 * second + along, heading);
      final position = computeOffset(forward, lateral, heading + 90);
      return Boat(
        boatId: id,
        boatType: BoatType.r_4p,
        lat: position.latitude,
        lng: position.longitude,
        heading: boatHeading,
        speed: 3.5,
        timestamp: t0.add(Duration(seconds: second)),
      );
    }

    SafetyOrchestratorResult step(
      SafetyOrchestrator orchestrator,
      int second,
      List<RiskThreat> threats, {
      double partnerLateral = 8,
      double partnerHeading = heading,
    }) =>
        orchestrator.processAssessment(
          assessment: assessment(threats),
          evaluatedAt: t0.add(Duration(seconds: second)),
          capabilities: capabilities,
          ownSpeedMetersPerSecond: 3.5,
          ownBoat: boat('own', second),
          otherBoats: [
            boat('partner', second,
                lateral: partnerLateral, boatHeading: partnerHeading),
          ],
          healthyBoatIds: const {'partner', 'third'},
        );

    test('並走している相手への他艇警告は、最初の評価から表示だけにする', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'same-direction-partner',
        sessionGeneration: 1,
      );
      final result = step(orchestrator, 0, [boatThreat(boatId: 'partner')]);
      expect(result.snapshot.audioDirective, isNull);
      expect(result.snapshot.activeAlerts.single.candidate.reasonCodes,
          contains('PRESENTATION_SAME_DIRECTION_SILENT'));
      expect(result.sameDirectionChanges.single,
          ('partner', null, SameDirectionRelation.sameDirection));
    });

    test('向きの差が30°を超える相手(斜めに横切る艇)へは今までどおり鳴る', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'same-direction-crossing',
        sessionGeneration: 1,
      );
      final result = step(orchestrator, 0, [boatThreat(boatId: 'partner')],
          partnerHeading: heading + 40);
      expect(result.snapshot.audioDirective, isNotNull);
    });

    test('同じ向きでない3艇目の他艇警告は鳴らす', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'same-direction-third',
        sessionGeneration: 1,
      );
      final result = step(orchestrator, 0, [boatThreat(boatId: 'third')]);
      expect(result.snapshot.audioDirective, isNotNull);
    });

    test('同じ向きの艇が30m以内にいる間は逆走注意を読み上げず、離れたら6秒の確認をやり直す', () {
      final orchestrator = SafetyOrchestrator(
        sessionId: 'same-direction-reverse',
        sessionGeneration: 1,
      );
      final reverse = guidanceThreat(
        StaticObstacleKind.reverse,
        reverseDirectionConfirmed: true,
      );
      SafetyOrchestratorResult? result;
      for (var second = 0; second <= 20; second++) {
        result = step(orchestrator, second, [reverse]);
      }
      expect(result!.snapshot.audioDirective, isNull);
      expect(result.snapshot.activeAlerts.single.candidate.reasonCodes,
          contains('PRESENTATION_SAME_DIRECTION_SILENT'));

      // 相手が60m横へ離れる。6秒たつまでは鳴らさない。
      for (var second = 21; second <= 26; second++) {
        result = step(orchestrator, second, [reverse], partnerLateral: 60);
        expect(result.snapshot.audioDirective, isNull);
      }
      result = step(orchestrator, 27, [reverse], partnerLateral: 60);
      expect(
          result.snapshot.audioDirective?.asset, 'audio/reverse_warning.mp3');
    });

    group('縦列', () {
      /// 自艇は3.5m/s。相手は [otherAlong] の位置から、1秒に [closing]m ずつ近づく。
      /// 相手の位置は2秒おきに届く。
      SafetyOrchestratorResult run({
        required double otherAlong,
        required double closing,
        double lateral = 0,
        int seconds = 12,
      }) {
        final orchestrator = SafetyOrchestrator(
          sessionId: 'in-line-$otherAlong-$closing-$lateral',
          sessionGeneration: 1,
        );
        double alongAt(int second) => otherAlong > 0
            ? otherAlong - closing * second
            : otherAlong + closing * second;
        SafetyOrchestratorResult? result;
        for (var second = 0; second <= seconds; second++) {
          final reported = second - second % 2;
          result = orchestrator.processAssessment(
            assessment: assessment([
              boatThreat(
                boatId: 'other',
                overlap: false,
                entrySeconds: 3,
                distanceMeters: alongAt(second).abs(),
              ),
            ]),
            evaluatedAt: t0.add(Duration(seconds: second)),
            capabilities: capabilities,
            ownSpeedMetersPerSecond: 3.5,
            ownBoat: boat('own', second),
            otherBoats: [
              boat('other', reported,
                  along: alongAt(reported), lateral: lateral),
            ],
            healthyBoatIds: const {'other'},
          );
        }
        return result!;
      }

      test('前の艇に追いついていても、当たるまで4秒より先なら表示だけ', () {
        // 12秒目の前後の距離42m。艇首から艇尾まで約29m、1.5m/sで約19秒。
        final result = run(otherAlong: 60, closing: 1.5);
        expect(result.snapshot.audioDirective, isNull);
        expect(result.snapshot.activeAlerts.single.candidate.reasonCodes,
            contains('PRESENTATION_SAME_DIRECTION_SILENT'));
      });

      test('前の艇が進路上に残り、4秒以内に当たるなら鳴らす(安全網)', () {
        // 12秒目の前後の距離15m。艇首から艇尾まで約2m。
        final result = run(otherAlong: 33, closing: 1.5);
        expect(result.snapshot.audioDirective, isNotNull);
        expect(result.snapshot.activeAlerts.single.candidate.reasonCodes,
            contains('SAME_DIRECTION_OVERTAKING_SAFETY_NET'));
      });

      test('横に8mより離れて抜くなら、近くても鳴らさない', () {
        final result = run(otherAlong: 33, closing: 1.5, lateral: 10);
        expect(result.snapshot.audioDirective, isNull);
      });

      test('艇首が前の艇の艇尾を過ぎて横に並んだら、安全網を終える', () {
        // 14秒目の前後の距離は5m(艇の長さ13.4mより短い)。
        final result =
            run(otherAlong: 26, closing: 1.5, lateral: 4, seconds: 14);
        expect(result.snapshot.audioDirective, isNull);
      });

      test('追いつかれる側(前の遅い艇)は表示だけ', () {
        final result = run(otherAlong: -33, closing: 1.5);
        expect(result.snapshot.audioDirective, isNull);
        expect(result.snapshot.activeAlerts.single.candidate.reasonCodes,
            contains('PRESENTATION_SAME_DIRECTION_SILENT'));
      });
    });
  });
}
