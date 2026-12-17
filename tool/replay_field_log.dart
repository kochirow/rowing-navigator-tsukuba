// 実機ログの航跡を警告パイプラインへ再生し、警告音が何回鳴るかを数える検証用ツール。
//
// 単体テストは「この条件で鳴る/鳴らない」を固定するが、
// **1回の練習で実際に何回鳴るか**は測れない。過剰警告は総量の問題なので、
// 実機ログを丸ごと通して総量を確認する経路を残しておく。
//
// 使い方(診断パッケージのフォルダを渡す):
//
//   flutter test tool/replay_field_log.dart \
//     --dart-define=LOG_DIR=/path/to/rowing_diagnostics_20260726
//
// 追加の指定:
//
//   --dart-define=SCENARIO=/path/to/scenario.json   他艇を注入する(下記)
//   --dart-define=OUT=/path/to/result.json          機械可読の結果を書き出す
//                                                   (audioRequests に鳴り方が変わった時刻・理由・位置)
//   --dart-define=REESTIMATE=true                   自艇の速度・方位を推定し直す(下記)
//
// LOG_DIR が無い場合はスキップする(CIでは走らない)。
// 診断パッケージは個人の航跡を含むためリポジトリには入れない。
//
// ## 実機との対応
//
// 再生の忠実度が低いと、総量の比較そのものが意味を失う。次の3点は
// **実機ログから読み取って再現する**。固定値で代用しない。
//
// - `track.csv` の `gnss_quality`。GPS品質は警告の確度・解除証拠・
//   陸上判定のすべてに効く。`true` 固定だと欠測が再現されない。
// - `manifest.json` の `boatType`。船体領域の寸法が変わる。
// - `manifest.json` の `dangerZoneOffsets`。岸の水面側5m/陸側15mなど、
//   端末ごとの実運用設定を再現しない比較は回帰確認にならない。
//
// アプリの1秒ウォッチドッグは、1ティックにつき**1回だけ**安全評価を適用する
// (`use_navigator.dart` の `runGpsWatchdogTick`)。ここでも1行につき1回だけ
// `processAssessment` を呼ぶ。2回呼ぶと、候補のある評価と候補のない評価が
// 同じティックで衝突し、実機には無い alerting⇄clearing の往復が生まれる。
//
// ## 速度・方位の推定し直し(REESTIMATE)
//
// `track.csv` の `speed_mps` / `heading_deg` は、**その時のアプリが採用した値**
// である。推定の修正前後を比べるには、生の測位から推定し直す必要がある。
// `REESTIMATE=true` では、`raw_lat` / `raw_lng`・`raw_gnss_speed_mps`・
// 速度精度・方位精度を [ConservativePositionEstimator] へ流し、出てきた
// 速度・方位で自艇を作る(位置は従来どおり `filtered_lat` / `filtered_lng`)。
//
// OSの生の方位は 2026-10-30 より前のログに無い(`raw_course_deg` 列)。
// 無い場合は `heading_deg` を代わりに渡す。方位精度が179°以上の行では
// どちらにしても使われないので、問題の状態の再現には影響しない。
//
// どちらのモードでも、`speed_accuracy_mps` が3.0以上の行について、
// 前後2秒(計5秒)の生の位置の変化から求めた速度との差を集計する
// (`stuckSpeedTracking`)。
//
// ## シナリオJSON(他艇の注入)
//
// `track.csv` には他艇が入っていないため、桟橋での着艇のような
// 「他艇が近くに停まっている」状況は実ログだけでは再生できない。
//
// ```json
// {
//   "otherBoats": [
//     {
//       "boatId": "other-1",
//       "boatType": "r_4x",
//       "samples": [
//         {"elapsedMs": 7490000, "lat": 36.0833, "lng": 140.2144,
//          "heading": 90, "speed": 0.2},
//         {"elapsedMs": 7990000, "lat": 36.0833, "lng": 140.2144,
//          "heading": 90, "speed": 0.2}
//       ]
//     }
//   ]
// }
// ```
//
// `samples` の間は線形補間し、範囲外の時刻には艇を出さない。
//
// シナリオには桟橋エリアも書ける。座標をプロットする前に、抑制ポリシーを
// 実ログの航跡で確かめるために使う。プロファイル側の `mooringAreas` へ
// **追加**される(置き換えではない)。
//
// ```json
// { "mooringAreas": [ { "points": [ {"lat": .., "lng": ..}, ... ] } ] }
//
// 港の中(`harborAreas`)・転回エリア(`turningAreas`)も同じ形で書ける。地図データへ
// 描く前に、その鳴り方を実ログの航跡で確かめるために使う(プロファイル側へ**追加**)。
// ```
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/config/risk_evaluator_config.dart';
import 'package:rowing_navigator/models/alert_candidate.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/models/danger_zone_settings.dart';
import 'package:rowing_navigator/models/safety_snapshot.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/config/alert_presentation_config.dart';
import 'package:rowing_navigator/config/navigator_config.dart';
import 'package:rowing_navigator/services/ashore_detector.dart';
import 'package:rowing_navigator/services/channel_lane_resolver.dart';
import 'package:rowing_navigator/services/conservative_position_estimator.dart';
import 'package:rowing_navigator/utils/geo_math.dart';
import 'package:rowing_navigator/services/collision_risk_evaluator_service.dart';
import 'package:rowing_navigator/services/legacy_danger_zone_generator.dart';
import 'package:rowing_navigator/services/preset_obstacle_service.dart';
import 'package:rowing_navigator/services/safety_orchestrator.dart';
import 'package:rowing_navigator/types/boat_type.dart';

const _logDir = String.fromEnvironment('LOG_DIR');
const _scenarioPath = String.fromEnvironment('SCENARIO');
const _outPath = String.fromEnvironment('OUT');
const _reestimate = bool.fromEnvironment('REESTIMATE');
const _defaultScenarioPath = 'test/replay/mooring_scenario.json';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('実機ログの航跡を再生して警告音の総量を数える', () async {
    if (_logDir.isEmpty) {
      markTestSkipped('LOG_DIR が未指定のためスキップ');
      return;
    }
    final trackFile = File('$_logDir/track.csv');
    if (!trackFile.existsSync()) {
      markTestSkipped('track.csv が見つからない: ${trackFile.path}');
      return;
    }

    final manifest = _readManifest('$_logDir/manifest.json');
    final boatType = _boatTypeFrom(manifest);
    final settings = _dangerZoneSettingsFrom(manifest);

    final service = PresetObstacleService(
      includeTestZones: false,
      useLocalDangerZoneSettings: false,
      useLocalFixedObstacleCalibrations: false,
    );
    final centerline = await service.loadChannelCenterline();
    final targets = await service.loadCalibrationTargets();
    // 区域ごとの「鳴り始めを早める」(2026-12-03)。校正対象の一覧には載らない
    // ので、アプリ(`loadPresets`)と同じく地図データから直接読む。
    final leadBySourceId = _warningLeadSecondsBySourceId();
    final obstacles = <StaticObstacle>[
      ...LegacyDangerZoneGenerator().generate(
        baselines: targets
            .map((target) => DangerZoneBaseline(
                  id: target.sourceId,
                  name: target.name,
                  kind: switch (target.kind) {
                    StaticObstacleKind.shore => DangerZoneKind.shore,
                    StaticObstacleKind.bridge => DangerZoneKind.bridge,
                    StaticObstacleKind.island => DangerZoneKind.island,
                    StaticObstacleKind.driftwood => DangerZoneKind.driftwood,
                    _ => DangerZoneKind.testZone,
                  },
                  points: target.sourcePoints,
                  warningLeadSeconds: leadBySourceId[target.sourceId],
                ))
            .where((baseline) => baseline.kind != DangerZoneKind.testZone)
            .toList(growable: false),
        settings: settings,
      ),
      // カーブ・逆走・橋脚・杭は完成ポリゴンなので基準線展開の対象外。
      // 橋脚・杭はアプリでは `loadPresets` が足している。再生で落とすと
      // 橋脚の警告が丸ごと測れない(2026-10-23 まで落ちていた)。
      ...await _polygonZones(),
    ];

    // アプリと同じく、レーン(逆走判定)を読み込む。2026-10-30 まで再生には
    // 入っておらず、逆走の表示・音が再生に現れなかった。
    final laneResolver = ChannelLaneResolver(
      await service.loadChannelLanes(),
      centerlines: await service.loadChannelCenterlines(),
    );

    final ashoreAreas = await service.loadAshoreAreas();
    final mooringAreas = await service.loadMooringAreas();
    final harborAreas = await service.loadHarborAreas();
    final turningAreas = await service.loadTurningAreas();
    final ashoreDetector = AshoreDetector(
      ashoreAreas: ashoreAreas.map((area) => area.points).toList(),
    );
    // **既定シナリオを黙って混ぜない。**
    //
    // 以前は SCENARIO 未指定のとき `test/replay/mooring_scenario.json` を
    // 自動で読み、合成他艇3艇が実機ログの再生へ混入していた。実ログの
    // 総量を測っているつもりで別のものを測ることになる(実際に誤った
    // 数字を出した)。既定は「実機ログそのまま」にし、合成を混ぜるときは
    // 明示させる。`SCENARIO=default` と書けば同梱シナリオを使える。
    final scenarioPath =
        _scenarioPath == 'default' ? _defaultScenarioPath : _scenarioPath;
    final scenario = _readScenario(scenarioPath);
    if (scenarioPath.isNotEmpty) {
      // ignore: avoid_print
      print('シナリオ: $scenarioPath');
    }
    final evaluator = CollisionRiskEvaluatorService();
    final orchestrator = SafetyOrchestrator(
      sessionId: 'replay',
      sessionGeneration: 1,
      mooringAreas: [
        ...mooringAreas.map((area) => area.points),
        ...scenario.mooringAreas,
      ],
      harborAreas: [
        ...harborAreas.map((area) => area.points),
        ...scenario.harborAreas,
      ],
      turningAreas: [
        ...turningAreas.map((area) => area.points),
        ...scenario.turningAreas,
      ],
      // アプリと同じく、艇種の停止時間 + 1秒で港の中・転回エリアの岸を鳴らし始める。
      harborShoreAudioStartDeadline: harborShoreAudioStartDeadlineFor(boatType),
    );

    final rows = const LineSplitter().convert(trackFile.readAsStringSync());
    final header = rows.first.split(',');
    int col(String name) => header.indexOf(name);
    final iLat = col('filtered_lat');
    final iLng = col('filtered_lng');
    final iSpeed = col('speed_mps');
    final iHeading = col('heading_deg');
    final iAccuracy = col('gnss_accuracy_m');
    final iElapsed = header.indexOf('elapsed_ms');
    final iTimestamp = header.indexOf('timestamp');
    if (iElapsed < 0 && iTimestamp < 0) {
      markTestSkipped(
        'replay skipped: track.csv に elapsed_ms も timestamp もありません',
      );
      return;
    }
    final iQuality = header.indexOf('gnss_quality');
    final iRawLat = header.indexOf('raw_lat');
    final iRawLng = header.indexOf('raw_lng');
    final iRawSpeed = header.indexOf('raw_gnss_speed_mps');
    final iSpeedAccuracy = header.indexOf('speed_accuracy_mps');
    final iHeadingAccuracy = header.indexOf('heading_accuracy_deg');
    final iRawCourse = header.indexOf('raw_course_deg');
    if (_reestimate && (iRawLat < 0 || iRawLng < 0)) {
      markTestSkipped('REESTIMATE には raw_lat / raw_lng が必要です');
      return;
    }
    double? cell(List<String> f, int index) =>
        index >= 0 && index < f.length ? double.tryParse(f[index]) : null;
    final estimator = ConservativePositionEstimator();
    // 問題の状態(速度精度3.0m/s以上)の行で、5秒窓の位置由来速度と比べる。
    final rawRows = rows
        .skip(1)
        .where((line) => line.trim().isNotEmpty)
        .map((line) => line.split(','))
        .toList(growable: false);
    final speedErrors = <double>[];
    var stuckMovingRows = 0;
    var stuckWrongLowSpeedRows = 0;
    final displayedSamples = <String, int>{};
    var rowIndex = -1;

    final origin = DateTime.utc(2026, 1, 1);
    DateTime? legacyOrigin;
    final presentationSamples = <String, int>{};
    final playsByCategory = <String, int>{};
    final cuesByCategory = <String, int>{};
    // 音声エピソードの新規発行。実機の `audio_directive_changed` に相当する。
    final audioEpisodesByCategory = <String, int>{};
    // 同一 alertId の clearing→alerting 往復。フラッピングの指標。
    final reArmByAlertId = <String, int>{};
    final phaseByAlertId = <String, AlertPhase>{};
    final seenEventIds = <String>{};
    final audioStartTimeline = <String>[];
    final audioRequests = <Map<String, Object?>>[];
    // 音が鳴っていた測位の数(≒秒)。開始回数だけでは「鳴り続けた長さ」が
    // 分からない。鳴り方(繰り返し/1回)とカテゴリで分ける。
    final audibleSamples = <String, int>{};
    final lowConfidenceAudibleSamples = <String, int>{};
    String? previousDirectiveKey;
    var ashoreSamples = 0;
    var unusableSamples = 0;
    final mutedByAshore = <String, int>{};

    for (final line in rows.skip(1)) {
      if (line.trim().isEmpty) continue;
      final f = line.split(',');
      DateTime? timestamp;
      if (iTimestamp >= 0 && f[iTimestamp].trim().isNotEmpty) {
        timestamp = DateTime.tryParse(f[iTimestamp].trim())?.toUtc();
        if (timestamp == null) {
          markTestSkipped('replay skipped: timestamp を解釈できない行があります');
          return;
        }
      }
      final rowTimestamp = timestamp;
      final elapsedMs = iElapsed >= 0
          ? int.tryParse(f[iElapsed].trim())
          : rowTimestamp == null
              ? null
              : () {
                  final start = legacyOrigin ??= rowTimestamp;
                  return rowTimestamp.difference(start).inMilliseconds;
                }();
      if (elapsedMs == null) {
        markTestSkipped(
          'replay skipped: elapsed_ms のない行に timestamp がありません',
        );
        return;
      }
      final at = timestamp ?? origin.add(Duration(milliseconds: elapsedMs));
      final quality = iQuality >= 0 ? f[iQuality] : 'good';
      // track.csv は「採用された測位」の列なので、`unusable` は
      // 「この測位の時点でGPS品質監視が利用不可と判定していた」を意味する。
      final gpsUsable = quality != 'unusable';
      final dataQuality = switch (quality) {
        'good' => AlertDataQuality.good,
        'degraded' => AlertDataQuality.degraded,
        _ => AlertDataQuality.unusable,
      };
      if (!gpsUsable) unusableSamples++;
      rowIndex++;
      var speed = double.parse(f[iSpeed]);
      var heading = double.parse(f[iHeading]);
      if (_reestimate) {
        final rawLat = cell(f, iRawLat);
        final rawLng = cell(f, iRawLng);
        if (rawLat != null && rawLng != null) {
          final output = estimator
              .update(
                fix: ConservativeFix(
                  position: LatLng(rawLat, rawLng),
                  timestamp: at,
                  elapsed: Duration(milliseconds: elapsedMs),
                  accuracyMeters: cell(f, iAccuracy) ?? 5,
                  speedMetersPerSecond: cell(f, iRawSpeed),
                  headingDegrees: cell(f, iRawCourse) ?? heading,
                  speedAccuracyMetersPerSecond: cell(f, iSpeedAccuracy),
                  headingAccuracyDegrees: cell(f, iHeadingAccuracy),
                ),
              )
              .output;
          if (output != null) {
            speed = output.speedMetersPerSecond;
            // アプリ(buildMyBoat)と同じく、停止中は直前の方位を保つ。
            if (speed >= stoppedSpeedThreshold) {
              heading = output.headingDegrees;
            }
          }
        }
      }
      final speedAccuracy = cell(f, iSpeedAccuracy);
      if (speedAccuracy != null &&
          speedAccuracy >= gnssSpeedUnusableAccuracyMetersPerSecond) {
        final reference = _windowSpeed(
          rawRows,
          rowIndex,
          iRawLat: iRawLat,
          iRawLng: iRawLng,
          iTimestamp: iTimestamp,
          iElapsed: iElapsed,
        );
        if (reference != null && reference >= 1.0) {
          stuckMovingRows++;
          speedErrors.add((speed - reference).abs());
          if (reference >= lowSpeedAudioMuteSpeedMetersPerSecond &&
              speed < lowSpeedAudioMuteSpeedMetersPerSecond) {
            stuckWrongLowSpeedRows++;
          }
        }
      }
      final boat = Boat(
        boatId: 'own',
        boatType: boatType,
        lat: double.parse(f[iLat]),
        lng: double.parse(f[iLng]),
        heading: heading,
        speed: speed,
        timestamp: at,
        accuracy: double.tryParse(f[iAccuracy]),
      );
      final ashore = ashoreDetector.update(AshoreObservation(
        position: LatLng(boat.lat, boat.lng),
        at: at,
        accuracyMeters: boat.accuracy,
        gpsQualityUsable: gpsUsable,
      ));
      if (ashore.isAshore) ashoreSamples++;
      final otherBoats = scenario.boatsAt(elapsedMs, at);
      final otherBoatSpeedById = scenario.speedsAt(elapsedMs);
      final assessment = evaluator.assessRisk(
        boat,
        otherBoats,
        obstacles,
        // アプリと同じ予測地平で評価する。10秒固定だと、13秒前から
        // 鳴り始める警告が再生に現れない(2026-10-23 まで10秒固定だった)。
        warningTimeSeconds: advanceWarningLeadSeconds,
        centerline: centerline,
        laneResolver: laneResolver,
      );
      final result = orchestrator.processAssessment(
        assessment: assessment,
        obstacles: obstacles,
        ownBoat: boat,
        ashore: ashore.isAshore,
        evaluatedAt: at,
        dataQuality: dataQuality,
        ownSpeedMetersPerSecond: boat.speed,
        ownPosition: LatLng(boat.lat, boat.lng),
        otherBoatSpeedById: otherBoatSpeedById,
        healthyBoatIds: otherBoats.map((other) => other.boatId).toSet(),
        capabilities: CapabilitySnapshot(
          gpsUsable: gpsUsable,
          staticProfileUsable: true,
          audioUsable: true,
        ),
      );
      final directive = result.snapshot.audioDirective;
      // Track rows cannot confirm audio output. Assume immediate start and
      // completion for eligible requests and mark the assumption in the report.
      if (directive != null && !ashore.isAshore) {
        orchestrator.navigationAudio.started(directive.eventId, at);
        orchestrator.navigationAudio.finished(directive.eventId);
      }
      final categoryById = {
        for (final alert in result.snapshot.activeAlerts)
          alert.candidate.alertId: alert.candidate.category,
      };
      final confidenceById = {
        for (final alert in result.snapshot.activeAlerts)
          alert.candidate.alertId: alert.candidate.confidence,
      };
      if (directive != null && !ashore.isAshore) {
        final category = categoryById[directive.alertId] ?? '?';
        final key = '$category/${directive.mode.name}';
        audibleSamples[key] = (audibleSamples[key] ?? 0) + 1;
        // 確度の低い候補(GPS誤差込み・回頭中の方位のブレでのみ当たる)が
        // どれだけ鳴っているか。原則4の監視対象。
        final confidence = confidenceById[directive.alertId] ?? 1.0;
        if (confidence < 1.0) {
          lowConfidenceAudibleSamples[key] =
              (lowConfidenceAudibleSamples[key] ?? 0) + 1;
        }
      }
      if (directive != null) {
        final category = categoryById[directive.alertId] ?? '?';
        final key = '${directive.alertId}:${directive.mode.name}:'
            '${directive.eventId}';
        if (key != previousDirectiveKey) {
          previousDirectiveKey = key;
          playsByCategory[category] = (playsByCategory[category] ?? 0) + 1;
          // どこで鳴ったかが分からないと、総量が減った理由を確かめられない。
          audioStartTimeline.add('${elapsedMs ~/ 1000}s $category');
          // 実機の events.jsonl の warning_presentation_requested と同じ形で残す。
          // 鳴り方(連続音/1回)が切り替わった時刻と理由を、実機と並べて比べるため。
          final reasons = [
            for (final alert in result.snapshot.activeAlerts)
              if (alert.candidate.alertId == directive.alertId)
                ...alert.candidate.reasonCodes,
          ];
          audioRequests.add({
            't': at.millisecondsSinceEpoch,
            'elapsedMs': elapsedMs,
            'lat': boat.lat,
            'lng': boat.lng,
            'speedMps': boat.speed,
            'details': {
              'warningKey': directive.alertId,
              'category': category,
              'mode': directive.mode.name,
              'eventId': directive.eventId,
              'reasons': reasons,
            },
          });
        }
      } else {
        previousDirectiveKey = null;
      }
      for (final alert in result.state.alerts) {
        final id = alert.candidate.alertId;
        final previous = phaseByAlertId[id];
        if (previous == AlertPhase.clearing &&
            alert.phase == AlertPhase.alerting) {
          reArmByAlertId[id] = (reArmByAlertId[id] ?? 0) + 1;
        }
        phaseByAlertId[id] = alert.phase;
        final eventId = alert.candidate.audioEventId;
        if (eventId != null && seenEventIds.add(eventId)) {
          final category = alert.candidate.category;
          audioEpisodesByCategory[category] =
              (audioEpisodesByCategory[category] ?? 0) + 1;
        }
      }
      // 実機ログの alerts.jsonl と同じ軸で数える。音声チャンネルを
      // 取れたかに関係なく、その候補へ割り当てられた提示の重さを見る。
      for (final alert in result.snapshot.activeAlerts) {
        final candidate = alert.candidate;
        for (final code in candidate.reasonCodes) {
          if (!code.startsWith('PRESENTATION_')) continue;
          final key = '${candidate.category}/$code';
          if (ashore.isAshore) {
            // 陸上判定中は持続音を止める。表示・記録は続いている。
            mutedByAshore[key] = (mutedByAshore[key] ?? 0) + 1;
            continue;
          }
          presentationSamples[key] = (presentationSamples[key] ?? 0) + 1;
        }
      }
      for (final alert in result.snapshot.activeAlerts) {
        final category = alert.candidate.category;
        displayedSamples[category] = (displayedSamples[category] ?? 0) + 1;
      }
      for (final cue in result.snapshot.oneShotAudioCues) {
        cuesByCategory[cue.category] = (cuesByCategory[cue.category] ?? 0) + 1;
      }
    }

    int total(Map<String, int> m) => m.values.fold(0, (a, b) => a + b);
    final summary = <String, dynamic>{
      'logDir': _logDir,
      'boatType': boatType.name,
      'points': rows.length - 1,
      'gpsUnusableSamples': unusableSamples,
      'ashoreSamples': ashoreSamples,
      'otherBoatsInjected': scenario.boatCount,
      'scenarioCases': scenario.cases,
      'mooringAreasInjected': scenario.mooringAreas.length,
      'harborAreasInjected': scenario.harborAreas.length,
      'audioStartAssumed': true,
      'audioStarts': playsByCategory,
      'audibleSamples': audibleSamples,
      'lowConfidenceAudibleSamples': lowConfidenceAudibleSamples,
      'audioStartTimeline': audioStartTimeline,
      'audioRequests': audioRequests,
      'audioEpisodes': audioEpisodesByCategory,
      'reArmByAlertId': reArmByAlertId,
      'presentationSamples': presentationSamples,
      'oneShotCues': cuesByCategory,
      'mutedByAshore': mutedByAshore,
      'reestimate': _reestimate,
      'displayedSamples': displayedSamples,
      'stuckSpeedTracking': {
        'movingRows': stuckMovingRows,
        'medianAbsErrorMetersPerSecond': _median(speedErrors),
        'p90AbsErrorMetersPerSecond': _percentile(speedErrors, .9),
        'wronglyBelowLowSpeedMuteRows': stuckWrongLowSpeedRows,
      },
    };
    if (_outPath.isNotEmpty) {
      File(_outPath).writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(summary),
      );
    }
    // ignore: avoid_print
    print('''
==== 実機ログ再生結果 (${rows.length - 1} 点 / $boatType) ====
GPS利用不可だった測位: $unusableSamples
他艇の注入: ${scenario.boatCount} 艇
持続音の開始回数 (合計 ${total(playsByCategory)}):
${_format(playsByCategory)}
音が鳴っていた測位数 (合計 ${total(audibleSamples)}):
${_format(audibleSamples)}
うち確度の低い候補 (合計 ${total(lowConfidenceAudibleSamples)}):
${_format(lowConfidenceAudibleSamples)}
鳴った時刻:
${_formatList(audioStartTimeline)}
音声エピソードの新規発行 (合計 ${total(audioEpisodesByCategory)}):
${_format(audioEpisodesByCategory)}
clearing→alerting の往復 (合計 ${total(reArmByAlertId)}):
${_format(reArmByAlertId)}
提示の内訳サンプル数 (合計 ${total(presentationSamples)}):
${_format(presentationSamples)}
単発キュー (合計 ${total(cuesByCategory)}):
${_format(cuesByCategory)}
陸上判定だったサンプル: $ashoreSamples / ${rows.length - 1}
陸上判定で無音化した提示 (合計 ${total(mutedByAshore)}):
${_format(mutedByAshore)}
表示された候補の測位数 (合計 ${total(displayedSamples)}):
${_format(displayedSamples)}
速度・方位の推定し直し: $_reestimate
速度精度3.0m/s以上で動いていた行: $stuckMovingRows
  5秒窓の位置由来速度との差 中央値 ${_median(speedErrors)?.toStringAsFixed(2)} / 90% ${_percentile(speedErrors, .9)?.toStringAsFixed(2)} m/s
  実際は${lowSpeedAudioMuteSpeedMetersPerSecond.toStringAsFixed(2)}m/s以上なのに速度がそれ未満だった行: $stuckWrongLowSpeedRows
''');
  }, timeout: const Timeout(Duration(minutes: 10)));
}

double? _median(List<double> values) => _percentile(values, .5);

double? _percentile(List<double> values, double fraction) {
  if (values.isEmpty) return null;
  final sorted = [...values]..sort();
  return sorted[((sorted.length - 1) * fraction).round()];
}

/// [index] の行の前後2秒(計5秒)の生の位置の変化から求めた速度 [m/s]。
double? _windowSpeed(
  List<List<String>> rows,
  int index, {
  required int iRawLat,
  required int iRawLng,
  required int iTimestamp,
  required int iElapsed,
}) {
  if (iRawLat < 0 || iRawLng < 0) return null;
  int? millis(List<String> f) {
    if (iElapsed >= 0) return int.tryParse(f[iElapsed].trim());
    if (iTimestamp >= 0) {
      return DateTime.tryParse(f[iTimestamp].trim())?.millisecondsSinceEpoch;
    }
    return null;
  }

  final center = millis(rows[index]);
  if (center == null) return null;
  var start = index;
  while (start > 0) {
    final t = millis(rows[start - 1]);
    if (t == null || center - t > 2000) break;
    start--;
  }
  var end = index;
  while (end < rows.length - 1) {
    final t = millis(rows[end + 1]);
    if (t == null || t - center > 2000) break;
    end++;
  }
  final t0 = millis(rows[start]);
  final t1 = millis(rows[end]);
  if (t0 == null || t1 == null || t1 - t0 < 3000) return null;
  final a = rows[start];
  final b = rows[end];
  final lat0 = double.tryParse(a[iRawLat]);
  final lng0 = double.tryParse(a[iRawLng]);
  final lat1 = double.tryParse(b[iRawLat]);
  final lng1 = double.tryParse(b[iRawLng]);
  if (lat0 == null || lng0 == null || lat1 == null || lng1 == null) {
    return null;
  }
  return distanceMeters(LatLng(lat0, lng0), LatLng(lat1, lng1)) /
      ((t1 - t0) / 1000);
}

String _formatList(List<String> lines) {
  if (lines.isEmpty) return '  (なし)';
  return lines.map((line) => '  $line').join('\n');
}

String _format(Map<String, int> counts) {
  if (counts.isEmpty) return '  (なし)';
  final entries = counts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return entries.map((e) => '  ${e.key}: ${e.value}').join('\n');
}

Map<String, dynamic> _readManifest(String path) {
  final file = File(path);
  if (!file.existsSync()) return const {};
  try {
    return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  } catch (_) {
    return const {};
  }
}

BoatType _boatTypeFrom(Map<String, dynamic> manifest) {
  final raw = (manifest['session'] as Map<String, dynamic>?)?['boatType'] ??
      (manifest['settings'] as Map<String, dynamic>?)?['boatType'];
  if (raw is! String) return BoatType.r_1x;
  for (final type in BoatType.values) {
    if (type.name == raw) return type;
  }
  return BoatType.r_1x;
}

/// manifest の `dangerZoneOffsets` を再現する。
///
/// `DangerZoneSettings.defaults()` は岸の水面側も15mで実運用と別物なので、
/// manifest が無い場合だけ実機で使っている 5m / 15m へ寄せる。
DangerZoneSettings _dangerZoneSettingsFrom(Map<String, dynamic> manifest) {
  final raw =
      (manifest['settings'] as Map<String, dynamic>?)?['dangerZoneOffsets'];
  var settings = DangerZoneSettings.defaults();
  for (final kind in DangerZoneKind.values) {
    final entry = raw is Map<String, dynamic> ? raw[kind.name] : null;
    final water = entry is Map<String, dynamic>
        ? (entry['waterSideMeters'] as num?)?.toDouble()
        : null;
    final land = entry is Map<String, dynamic>
        ? (entry['landSideMeters'] as num?)?.toDouble()
        : null;
    settings = settings.withOffsets(
      kind,
      DangerZoneOffsets(
        waterSideMeters: water ?? 5,
        landSideMeters: land ?? (kind == DangerZoneKind.shore ? 15 : 5),
      ),
    );
  }
  return settings;
}

Future<List<StaticObstacle>> _polygonZones() async {
  final raw = jsonDecode(
    File('assets/data/sakuragawa_obstacles.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final zones = <StaticObstacle>[];
  for (final item in raw['obstacles'] as List<dynamic>) {
    final map = item as Map<String, dynamic>;
    final kind = StaticObstacleKind.fromJson(map['kind'] as String?);
    final isPolygonHazard = kind == StaticObstacleKind.bridgePier ||
        kind == StaticObstacleKind.pile;
    if (!kind.isEntryGuidance && !isPolygonHazard) continue;
    zones.add(StaticObstacle(
      id: map['id'] as String,
      sourceId: map['id'] as String,
      bridgeId: kind == StaticObstacleKind.bridgePier
          ? map['bridgeId'] as String?
          : null,
      name: map['name'] as String?,
      points: (map['points'] as List<dynamic>)
          .map<LatLng>((p) => LatLng(
                (p['lat'] as num).toDouble(),
                (p['lng'] as num).toDouble(),
              ))
          .toList(),
      isDefault: true,
      kind: kind,
      warningLeadSeconds:
          StaticObstacle.parseWarningLeadSeconds(map['warningLeadSeconds']),
    ));
  }
  return zones;
}

/// 基準線の「鳴り始めを早める」秒数を、地図データから id ごとに読む。
Map<String, double> _warningLeadSecondsBySourceId() {
  final raw = jsonDecode(
    File('assets/data/sakuragawa_obstacles.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final result = <String, double>{};
  for (final item in raw['dangerZoneBaselines'] as List<dynamic>) {
    final map = item as Map<String, dynamic>;
    final lead =
        StaticObstacle.parseWarningLeadSeconds(map['warningLeadSeconds']);
    final id = map['id'];
    if (lead != null && id is String) result[id] = lead;
  }
  return result;
}

_Scenario _readScenario(String path) {
  if (path.isEmpty) return const _Scenario([], [], [], []);
  final file = File(path);
  if (!file.existsSync()) return const _Scenario([], [], [], []);
  final raw = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  List<List<LatLng>> polygons(String key) {
    final result = <List<LatLng>>[];
    for (final item in (raw[key] as List<dynamic>? ?? const [])) {
      final points = <LatLng>[];
      for (final p
          in ((item as Map<String, dynamic>)['points'] as List<dynamic>? ??
              const [])) {
        final point = p as Map<String, dynamic>;
        points.add(LatLng(
          (point['lat'] as num).toDouble(),
          (point['lng'] as num).toDouble(),
        ));
      }
      if (points.length >= 3) result.add(points);
    }
    return result;
  }

  final mooringAreas = polygons('mooringAreas');
  final harborAreas = polygons('harborAreas');
  final turningAreas = polygons('turningAreas');
  final boats = <_ScenarioBoat>[];
  for (final item in (raw['otherBoats'] as List<dynamic>? ?? const [])) {
    final map = item as Map<String, dynamic>;
    final samples = <_ScenarioSample>[];
    for (final s in (map['samples'] as List<dynamic>? ?? const [])) {
      final sample = s as Map<String, dynamic>;
      samples.add(_ScenarioSample(
        elapsedMs: (sample['elapsedMs'] as num).toInt(),
        lat: (sample['lat'] as num).toDouble(),
        lng: (sample['lng'] as num).toDouble(),
        heading: (sample['heading'] as num?)?.toDouble() ?? 0,
        speed: (sample['speed'] as num?)?.toDouble(),
      ));
    }
    samples.sort((a, b) => a.elapsedMs.compareTo(b.elapsedMs));
    if (samples.isEmpty) continue;
    boats.add(_ScenarioBoat(
      boatId: map['boatId'] as String? ?? 'other',
      caseName: map['case'] as String?,
      boatType: BoatType.values.firstWhere(
        (type) => type.name == map['boatType'],
        orElse: () => BoatType.r_1x,
      ),
      samples: samples,
    ));
  }
  return _Scenario(boats, mooringAreas, harborAreas, turningAreas);
}

class _Scenario {
  final List<_ScenarioBoat> boats;
  final List<List<LatLng>> mooringAreas;
  final List<List<LatLng>> harborAreas;
  final List<List<LatLng>> turningAreas;

  const _Scenario(
      this.boats, this.mooringAreas, this.harborAreas, this.turningAreas);

  int get boatCount => boats.length;

  List<String> get cases => boats
      .map((boat) => boat.caseName)
      .whereType<String>()
      .toList(growable: false);

  List<Boat> boatsAt(int elapsedMs, DateTime at) {
    if (boats.isEmpty) return const [];
    final result = <Boat>[];
    for (final boat in boats) {
      final sample = boat.sampleAt(elapsedMs);
      if (sample == null) continue;
      result.add(Boat(
        boatId: boat.boatId,
        boatType: boat.boatType,
        lat: sample.lat,
        lng: sample.lng,
        heading: sample.heading,
        // Boatの安全評価モデルは速度を必須とするため、速度不明は幾何計算
        // では0へ縮退する。ただし提示判定へは下記speedsAtでnullを渡す。
        speed: sample.speed ?? 0,
        timestamp: at,
        serverUpdatedAt: at,
      ));
    }
    return result;
  }

  Map<String, double?> speedsAt(int elapsedMs) {
    final result = <String, double?>{};
    for (final boat in boats) {
      final sample = boat.sampleAt(elapsedMs);
      if (sample != null) result[boat.boatId] = sample.speed;
    }
    return result;
  }
}

class _ScenarioBoat {
  final String boatId;
  final String? caseName;
  final BoatType boatType;
  final List<_ScenarioSample> samples;

  const _ScenarioBoat({
    required this.boatId,
    required this.caseName,
    required this.boatType,
    required this.samples,
  });

  /// 指定時刻の位置を線形補間で返す。範囲外では艇を出さない。
  _ScenarioSample? sampleAt(int elapsedMs) {
    if (elapsedMs < samples.first.elapsedMs) return null;
    if (elapsedMs > samples.last.elapsedMs) return null;
    for (var i = 0; i < samples.length - 1; i++) {
      final a = samples[i];
      final b = samples[i + 1];
      if (elapsedMs < a.elapsedMs || elapsedMs > b.elapsedMs) continue;
      final span = b.elapsedMs - a.elapsedMs;
      final t = span == 0 ? 0.0 : (elapsedMs - a.elapsedMs) / span;
      final speed = a.speed != null && b.speed != null
          ? a.speed! + (b.speed! - a.speed!) * t
          : null;
      return _ScenarioSample(
        elapsedMs: elapsedMs,
        lat: a.lat + (b.lat - a.lat) * t,
        lng: a.lng + (b.lng - a.lng) * t,
        heading: a.heading + (b.heading - a.heading) * t,
        speed: speed,
      );
    }
    return samples.last;
  }
}

class _ScenarioSample {
  final int elapsedMs;
  final double lat;
  final double lng;
  final double heading;
  final double? speed;

  const _ScenarioSample({
    required this.elapsedMs,
    required this.lat,
    required this.lng,
    required this.heading,
    required this.speed,
  });
}
