// =====================================================
// 練習セッション(構造化された航行記録)のデータモデル
// 端末内にJSONファイルとして保存される(サーバー不要・費用ゼロ)。
// =====================================================

import 'session_feedback.dart';

// 練習の後の評価は記録の一部なので、記録のモデルと一緒に使えるようにする。
export 'session_feedback.dart';

/// 1秒ごとの記録点
class TrackPoint {
  final DateTime t;

  /// 単調時計ベースのセッション開始からの経過時間。
  final int? elapsedMs;
  final double lat;
  final double lng;
  final double speed; // [m/s]
  final double heading; // [度]
  final double? spm; // ストロークレート(計測不能時はnull)
  final String safetyLevel; // safe / caution / warning / emergency
  final double? rawLat;
  final double? rawLng;
  final double? gnssAccuracyMeters;
  final double? speedAccuracyMetersPerSecond;
  final double? headingAccuracyDegrees;
  final String? gnssQuality;
  final String? positionFilterResult;
  final double? estimateUncertaintyMeters;
  final double? estimateInnovationMeters;
  final String? estimateDisposition;
  final double? estimateNormalizedInnovationSquared;
  final double? rawGnssSpeedMetersPerSecond;
  final double? imuConfidence;
  final String? imuQuality;
  final double? distancePerStrokeMeters;
  final double? catchSpeedLossMetersPerSecond;
  final double? lateDriveSpeedGainMetersPerSecond;
  final double? recoverySpeedRetention;

  /// OSが返した生の進行方位 [度](負は無効)。[heading] はアプリが採用した方位。
  final double? rawCourseDegrees;

  /// 採用した速度・方位の出どころ(`gnss` / `position` / `held`)。
  final String? speedSource;
  final String? headingSource;

  /// 直近の評価で自艇が港の中(`harborAreas`)にいたか。港の中の鳴り方(R4)の
  /// 効果を実機ログで数えるための記録専用の値。港を描いていない記録では null。
  final bool? inHarborArea;

  /// 直近の評価で自艇が転回エリア(`turningAreas`)にいたか。転回エリアの鳴り方
  /// (2026-12-03)の効果を実機ログで数えるための記録専用の値。描いていなければ null。
  final bool? inTurningArea;

  TrackPoint({
    required this.t,
    this.elapsedMs,
    required this.lat,
    required this.lng,
    required this.speed,
    required this.heading,
    this.spm,
    required this.safetyLevel,
    this.rawLat,
    this.rawLng,
    this.gnssAccuracyMeters,
    this.speedAccuracyMetersPerSecond,
    this.headingAccuracyDegrees,
    this.gnssQuality,
    this.positionFilterResult,
    this.estimateUncertaintyMeters,
    this.estimateInnovationMeters,
    this.estimateDisposition,
    this.estimateNormalizedInnovationSquared,
    this.rawGnssSpeedMetersPerSecond,
    this.imuConfidence,
    this.imuQuality,
    this.distancePerStrokeMeters,
    this.catchSpeedLossMetersPerSecond,
    this.lateDriveSpeedGainMetersPerSecond,
    this.recoverySpeedRetention,
    this.rawCourseDegrees,
    this.speedSource,
    this.headingSource,
    this.inHarborArea,
    this.inTurningArea,
  });

  Map<String, dynamic> toJson() => {
        't': t.millisecondsSinceEpoch,
        if (elapsedMs != null) 'elapsedMs': elapsedMs,
        'lat': lat,
        'lng': lng,
        'speed': speed,
        'heading': heading,
        if (spm != null) 'spm': spm,
        'safetyLevel': safetyLevel,
        if (rawLat != null) 'rawLat': rawLat,
        if (rawLng != null) 'rawLng': rawLng,
        if (gnssAccuracyMeters != null)
          'gnssAccuracyMeters': gnssAccuracyMeters,
        if (speedAccuracyMetersPerSecond != null)
          'speedAccuracyMetersPerSecond': speedAccuracyMetersPerSecond,
        if (headingAccuracyDegrees != null)
          'headingAccuracyDegrees': headingAccuracyDegrees,
        if (gnssQuality != null) 'gnssQuality': gnssQuality,
        if (positionFilterResult != null)
          'positionFilterResult': positionFilterResult,
        if (estimateUncertaintyMeters != null)
          'estimateUncertaintyMeters': estimateUncertaintyMeters,
        if (estimateInnovationMeters != null)
          'estimateInnovationMeters': estimateInnovationMeters,
        if (estimateDisposition != null)
          'estimateDisposition': estimateDisposition,
        if (estimateNormalizedInnovationSquared != null)
          'estimateNormalizedInnovationSquared':
              estimateNormalizedInnovationSquared,
        if (rawGnssSpeedMetersPerSecond != null)
          'rawGnssSpeedMetersPerSecond': rawGnssSpeedMetersPerSecond,
        if (imuConfidence != null) 'imuConfidence': imuConfidence,
        if (imuQuality != null) 'imuQuality': imuQuality,
        if (distancePerStrokeMeters != null)
          'distancePerStrokeMeters': distancePerStrokeMeters,
        if (catchSpeedLossMetersPerSecond != null)
          'catchSpeedLossMetersPerSecond': catchSpeedLossMetersPerSecond,
        if (lateDriveSpeedGainMetersPerSecond != null)
          'lateDriveSpeedGainMetersPerSecond':
              lateDriveSpeedGainMetersPerSecond,
        if (recoverySpeedRetention != null)
          'recoverySpeedRetention': recoverySpeedRetention,
        if (rawCourseDegrees != null) 'rawCourseDegrees': rawCourseDegrees,
        if (speedSource != null) 'speedSource': speedSource,
        if (headingSource != null) 'headingSource': headingSource,
        if (inHarborArea != null) 'inHarborArea': inHarborArea,
        if (inTurningArea != null) 'inTurningArea': inTurningArea,
      };

  factory TrackPoint.fromJson(Map<String, dynamic> json) => TrackPoint(
        t: DateTime.fromMillisecondsSinceEpoch((json['t'] as num).toInt()),
        elapsedMs: (json['elapsedMs'] as num?)?.toInt(),
        lat: (json['lat'] as num).toDouble(),
        lng: (json['lng'] as num).toDouble(),
        speed: (json['speed'] as num).toDouble(),
        heading: (json['heading'] as num).toDouble(),
        spm: (json['spm'] as num?)?.toDouble(),
        safetyLevel: json['safetyLevel'] as String? ?? 'safe',
        rawLat: (json['rawLat'] as num?)?.toDouble(),
        rawLng: (json['rawLng'] as num?)?.toDouble(),
        gnssAccuracyMeters: (json['gnssAccuracyMeters'] as num?)?.toDouble(),
        speedAccuracyMetersPerSecond:
            (json['speedAccuracyMetersPerSecond'] as num?)?.toDouble(),
        headingAccuracyDegrees:
            (json['headingAccuracyDegrees'] as num?)?.toDouble(),
        gnssQuality: json['gnssQuality'] as String?,
        positionFilterResult: json['positionFilterResult'] as String?,
        estimateUncertaintyMeters:
            (json['estimateUncertaintyMeters'] as num?)?.toDouble(),
        estimateInnovationMeters:
            (json['estimateInnovationMeters'] as num?)?.toDouble(),
        estimateDisposition: json['estimateDisposition'] as String?,
        estimateNormalizedInnovationSquared:
            (json['estimateNormalizedInnovationSquared'] as num?)?.toDouble(),
        rawGnssSpeedMetersPerSecond:
            (json['rawGnssSpeedMetersPerSecond'] as num?)?.toDouble(),
        imuConfidence: (json['imuConfidence'] as num?)?.toDouble(),
        imuQuality: json['imuQuality'] as String?,
        distancePerStrokeMeters:
            (json['distancePerStrokeMeters'] as num?)?.toDouble(),
        catchSpeedLossMetersPerSecond:
            (json['catchSpeedLossMetersPerSecond'] as num?)?.toDouble(),
        lateDriveSpeedGainMetersPerSecond:
            (json['lateDriveSpeedGainMetersPerSecond'] as num?)?.toDouble(),
        recoverySpeedRetention:
            (json['recoverySpeedRetention'] as num?)?.toDouble(),
        rawCourseDegrees: (json['rawCourseDegrees'] as num?)?.toDouble(),
        speedSource: json['speedSource'] as String?,
        headingSource: json['headingSource'] as String?,
        inHarborArea: json['inHarborArea'] as bool?,
        inTurningArea: json['inTurningArea'] as bool?,
      );
}

/// 警告の候補・状態遷移・音声指示を後から再現するための診断イベント。
///
/// 他艇は永続IDではなく、航行セッション内だけで有効な [targetRef] を保存する。
class AlertDiagnosticEvent {
  /// alerts.jsonl と events.jsonl を横断して並べるための通し番号。
  final int? sequence;

  /// 端末時計の変更に影響されにくい、セッション開始からの経過時間。
  final int? elapsedMs;
  final DateTime t;
  final String event;
  final String alertId;
  final String detectorId;
  final String category;
  final String? targetRef;
  final String phase;
  final String? fromPhase;
  final String? toPhase;
  final bool isPrimary;
  final int riskLevel;
  final bool currentOverlap;
  final double confidence;
  final String dataQuality;
  final double? distanceMeters;

  /// 領域同士の最接近距離 [m](DCPA相当)。重なるときは0。
  final double? separationMeters;
  final double? actionDeadlineSec;
  final List<String> reasonCodes;
  final String? audioMode;
  final String? audioAction;

  /// 他艇の警告で、評価に使った相手の速度 [m/s] と、相手の方位を
  /// 信頼したか(`ShipDomainService.headingIsReliable`)。港の中の他艇の
  /// 鳴り方(相手の速さで変わる)を後から確かめるための記録専用の値。
  final double? targetSpeedMps;
  final bool? targetHeadingReliable;

  /// 他艇の警告で、相手が送ってきた向き [度] と、自艇の向きを基準にした
  /// 相手の位置(前後: 正なら前、横: 正なら右)[m]。同じ向きの判定(向きの差30°)と
  /// 追いつく側の安全網(横2m)を、次のログで確かめるための記録専用の値
  /// (2026-11-09 追加)。
  final double? targetHeadingDeg;
  final double? targetAlongMeters;
  final double? targetLateralMeters;

  AlertDiagnosticEvent({
    this.sequence,
    this.elapsedMs,
    required this.t,
    required this.event,
    required this.alertId,
    required this.detectorId,
    required this.category,
    required this.phase,
    required this.isPrimary,
    required this.riskLevel,
    required this.currentOverlap,
    required this.confidence,
    required this.dataQuality,
    this.targetRef,
    this.fromPhase,
    this.toPhase,
    this.distanceMeters,
    this.separationMeters,
    this.actionDeadlineSec,
    this.reasonCodes = const [],
    this.audioMode,
    this.audioAction,
    this.targetSpeedMps,
    this.targetHeadingReliable,
    this.targetHeadingDeg,
    this.targetAlongMeters,
    this.targetLateralMeters,
  });

  Map<String, dynamic> toJson() => {
        if (sequence != null) 'seq': sequence,
        if (elapsedMs != null) 'elapsedMs': elapsedMs,
        't': t.millisecondsSinceEpoch,
        'event': event,
        'alertId': alertId,
        'detectorId': detectorId,
        'category': category,
        if (targetRef != null) 'targetRef': targetRef,
        'phase': phase,
        if (fromPhase != null) 'fromPhase': fromPhase,
        if (toPhase != null) 'toPhase': toPhase,
        'isPrimary': isPrimary,
        'riskLevel': riskLevel,
        'currentOverlap': currentOverlap,
        'confidence': confidence,
        'dataQuality': dataQuality,
        if (distanceMeters != null) 'distanceMeters': distanceMeters,
        if (separationMeters != null) 'separationMeters': separationMeters,
        if (actionDeadlineSec != null) 'actionDeadlineSec': actionDeadlineSec,
        'reasonCodes': reasonCodes,
        if (audioMode != null) 'audioMode': audioMode,
        if (audioAction != null) 'audioAction': audioAction,
        if (targetSpeedMps != null) 'targetSpeedMps': targetSpeedMps,
        if (targetHeadingReliable != null)
          'targetHeadingReliable': targetHeadingReliable,
        if (targetHeadingDeg != null) 'targetHeadingDeg': targetHeadingDeg,
        if (targetAlongMeters != null) 'targetAlongMeters': targetAlongMeters,
        if (targetLateralMeters != null)
          'targetLateralMeters': targetLateralMeters,
      };

  factory AlertDiagnosticEvent.fromJson(Map<String, dynamic> json) =>
      AlertDiagnosticEvent(
        sequence: (json['seq'] as num?)?.toInt(),
        elapsedMs: (json['elapsedMs'] as num?)?.toInt(),
        t: DateTime.fromMillisecondsSinceEpoch((json['t'] as num).toInt()),
        event: json['event'] as String? ?? 'observation',
        alertId: json['alertId'] as String? ?? 'unknown',
        detectorId: json['detectorId'] as String? ?? 'unknown',
        category: json['category'] as String? ?? 'generic',
        targetRef: json['targetRef'] as String?,
        phase: json['phase'] as String? ?? 'safe',
        fromPhase: json['fromPhase'] as String?,
        toPhase: json['toPhase'] as String?,
        isPrimary: json['isPrimary'] as bool? ?? false,
        riskLevel: (json['riskLevel'] as num?)?.toInt() ?? 0,
        currentOverlap: json['currentOverlap'] as bool? ?? false,
        confidence: (json['confidence'] as num?)?.toDouble() ?? 1,
        dataQuality: json['dataQuality'] as String? ?? 'good',
        distanceMeters: (json['distanceMeters'] as num?)?.toDouble(),
        separationMeters: (json['separationMeters'] as num?)?.toDouble(),
        actionDeadlineSec: (json['actionDeadlineSec'] as num?)?.toDouble(),
        reasonCodes: (json['reasonCodes'] as List<dynamic>? ?? const [])
            .map((item) => item.toString())
            .toList(growable: false),
        audioMode: json['audioMode'] as String?,
        audioAction: json['audioAction'] as String?,
        targetSpeedMps: (json['targetSpeedMps'] as num?)?.toDouble(),
        targetHeadingReliable: json['targetHeadingReliable'] as bool?,
        targetHeadingDeg: (json['targetHeadingDeg'] as num?)?.toDouble(),
        targetAlongMeters: (json['targetAlongMeters'] as num?)?.toDouble(),
        targetLateralMeters: (json['targetLateralMeters'] as num?)?.toDouble(),
      );
}

/// GPS品質・画面状態・ライフサイクルなどの軽量診断イベント。
class SessionDiagnosticEvent {
  /// alerts.jsonl と events.jsonl を横断して並べるための通し番号。
  final int? sequence;

  /// 端末時計の変更に影響されにくい、セッション開始からの経過時間。
  final int? elapsedMs;
  final DateTime t;
  final String type;
  final Map<String, dynamic> details;

  SessionDiagnosticEvent({
    this.sequence,
    this.elapsedMs,
    required this.t,
    required this.type,
    this.details = const {},
  });

  Map<String, dynamic> toJson() => {
        if (sequence != null) 'seq': sequence,
        if (elapsedMs != null) 'elapsedMs': elapsedMs,
        't': t.millisecondsSinceEpoch,
        'type': type,
        'details': details,
      };

  factory SessionDiagnosticEvent.fromJson(Map<String, dynamic> json) =>
      SessionDiagnosticEvent(
        sequence: (json['seq'] as num?)?.toInt(),
        elapsedMs: (json['elapsedMs'] as num?)?.toInt(),
        t: DateTime.fromMillisecondsSinceEpoch((json['t'] as num).toInt()),
        type: json['type'] as String? ?? 'unknown',
        details: Map<String, dynamic>.from(json['details'] as Map? ?? const {}),
      );
}

/// 診断ZIPのmanifestへ引き継ぐ、航行開始時点の構成スナップショット。
class SessionDiagnosticMetadata {
  final String appVersion;
  final String buildNumber;
  final String gitCommitSha;
  final String buildTimestampUtc;
  final String buildFlavor;
  final String operatingSystemVersion;
  final String platform;
  final int hazardProfileVersion;
  final String hazardProfileSha256;
  final Map<String, dynamic> settingsSnapshot;

  SessionDiagnosticMetadata({
    required this.appVersion,
    required this.buildNumber,
    this.gitCommitSha = 'unknown',
    this.buildTimestampUtc = 'unknown',
    this.buildFlavor = 'unknown',
    this.operatingSystemVersion = 'unknown',
    required this.platform,
    required this.hazardProfileVersion,
    required this.hazardProfileSha256,
    this.settingsSnapshot = const {},
  });

  Map<String, dynamic> toJson() => {
        'appVersion': appVersion,
        'buildNumber': buildNumber,
        'gitCommitSha': gitCommitSha,
        'buildTimestampUtc': buildTimestampUtc,
        'buildFlavor': buildFlavor,
        'operatingSystemVersion': operatingSystemVersion,
        'platform': platform,
        'hazardProfileVersion': hazardProfileVersion,
        'hazardProfileSha256': hazardProfileSha256,
        'settingsSnapshot': settingsSnapshot,
      };

  factory SessionDiagnosticMetadata.fromJson(Map<String, dynamic> json) =>
      SessionDiagnosticMetadata(
        appVersion: json['appVersion'] as String? ?? 'unknown',
        buildNumber: json['buildNumber'] as String? ?? 'unknown',
        gitCommitSha: json['gitCommitSha'] as String? ?? 'unknown',
        buildTimestampUtc: json['buildTimestampUtc'] as String? ?? 'unknown',
        buildFlavor: json['buildFlavor'] as String? ?? 'unknown',
        operatingSystemVersion:
            json['operatingSystemVersion'] as String? ?? 'unknown',
        platform: json['platform'] as String? ?? 'unknown',
        hazardProfileVersion:
            (json['hazardProfileVersion'] as num?)?.toInt() ?? 0,
        hazardProfileSha256:
            json['hazardProfileSha256'] as String? ?? 'unknown',
        settingsSnapshot: Map<String, dynamic>.from(
            json['settingsSnapshot'] as Map? ?? const {}),
      );
}

enum AlertEpisodeRating {
  tooEarly,
  appropriate,
  falseAlarm,
  positionMismatch,
  tooFrequent;

  String get displayLabel => switch (this) {
        AlertEpisodeRating.tooEarly => '早すぎる',
        AlertEpisodeRating.appropriate => '適切',
        AlertEpisodeRating.falseAlarm => '誤警告',
        AlertEpisodeRating.positionMismatch => '位置ずれ',
        AlertEpisodeRating.tooFrequent => '鳴りすぎ',
      };

  static AlertEpisodeRating? fromName(String? value) {
    for (final rating in values) {
      if (rating.name == value) return rating;
    }
    return null;
  }
}

/// 練習全体の警告への一言評価。個別の評価(1練習で数十〜数百件)より答えやすい。
enum AlertOverallRating {
  justRight,
  tooMany,
  tooFew;

  String get displayLabel => switch (this) {
        AlertOverallRating.justRight => 'ちょうどよい',
        AlertOverallRating.tooMany => '多すぎた',
        AlertOverallRating.tooFew => '足りなかった',
      };

  static AlertOverallRating? fromName(String? value) {
    for (final rating in values) {
      if (rating.name == value) return rating;
    }
    return null;
  }
}

/// 500mごとのスプリット
class Split {
  final int index; // 1始まり
  final double distanceMeters; // 実際の距離(端数区間は500未満)
  final double timeSec;

  Split(
      {required this.index,
      required this.distanceMeters,
      required this.timeSec});

  /// 500m換算ペース [秒/500m]
  double get paceSecPer500 =>
      distanceMeters > 0 ? timeSec * (500.0 / distanceMeters) : 0;

  Map<String, dynamic> toJson() =>
      {'index': index, 'distanceMeters': distanceMeters, 'timeSec': timeSec};

  factory Split.fromJson(Map<String, dynamic> json) => Split(
        index: (json['index'] as num).toInt(),
        distanceMeters: (json['distanceMeters'] as num).toDouble(),
        timeSec: (json['timeSec'] as num).toDouble(),
      );
}

/// 自動検出されたピース(漕いでいた区間)
class Piece {
  final DateTime startTime;
  final DateTime endTime;
  final double distanceMeters;
  final double durationSec;
  final double maxSpeed;
  final double? avgSpm;

  Piece({
    required this.startTime,
    required this.endTime,
    required this.distanceMeters,
    required this.durationSec,
    required this.maxSpeed,
    this.avgSpm,
  });

  double get avgPaceSecPer500 =>
      distanceMeters > 0 ? durationSec * (500.0 / distanceMeters) : 0;

  Map<String, dynamic> toJson() => {
        'startTime': startTime.millisecondsSinceEpoch,
        'endTime': endTime.millisecondsSinceEpoch,
        'distanceMeters': distanceMeters,
        'durationSec': durationSec,
        'maxSpeed': maxSpeed,
        if (avgSpm != null) 'avgSpm': avgSpm,
      };

  factory Piece.fromJson(Map<String, dynamic> json) => Piece(
        startTime: DateTime.fromMillisecondsSinceEpoch(
            (json['startTime'] as num).toInt()),
        endTime: DateTime.fromMillisecondsSinceEpoch(
            (json['endTime'] as num).toInt()),
        distanceMeters: (json['distanceMeters'] as num).toDouble(),
        durationSec: (json['durationSec'] as num).toDouble(),
        maxSpeed: (json['maxSpeed'] as num).toDouble(),
        avgSpm: (json['avgSpm'] as num?)?.toDouble(),
      );
}

/// セッションのサマリー(保存時に自動計算される)
class SessionSummary {
  final double totalDistanceMeters;
  final double durationSec;
  final double maxSpeed; // [m/s]
  final double avgSpeed; // 移動中の平均 [m/s]
  final double movingTimeSec;
  final double restTimeSec;
  final List<Split> splits250;
  final List<Split> splits;
  final List<Piece> pieces;
  final Map<String, int> alertCounts; // safetyLevel名 → 秒数(≒回数)

  SessionSummary({
    required this.totalDistanceMeters,
    required this.durationSec,
    required this.maxSpeed,
    required this.avgSpeed,
    this.movingTimeSec = 0,
    this.restTimeSec = 0,
    this.splits250 = const [],
    required this.splits,
    required this.pieces,
    required this.alertCounts,
  });

  double get avgPaceSecPer500 => avgSpeed > 0 ? 500.0 / avgSpeed : 0;

  Map<String, dynamic> toJson() => {
        'totalDistanceMeters': totalDistanceMeters,
        'durationSec': durationSec,
        'maxSpeed': maxSpeed,
        'avgSpeed': avgSpeed,
        'movingTimeSec': movingTimeSec,
        'restTimeSec': restTimeSec,
        'splits250': splits250.map((s) => s.toJson()).toList(),
        'splits': splits.map((s) => s.toJson()).toList(),
        'pieces': pieces.map((p) => p.toJson()).toList(),
        'alertCounts': alertCounts,
      };

  factory SessionSummary.fromJson(Map<String, dynamic> json) => SessionSummary(
        totalDistanceMeters: (json['totalDistanceMeters'] as num).toDouble(),
        durationSec: (json['durationSec'] as num).toDouble(),
        maxSpeed: (json['maxSpeed'] as num).toDouble(),
        avgSpeed: (json['avgSpeed'] as num).toDouble(),
        movingTimeSec: (json['movingTimeSec'] as num?)?.toDouble() ?? 0,
        restTimeSec: (json['restTimeSec'] as num?)?.toDouble() ?? 0,
        splits250: (json['splits250'] as List<dynamic>? ?? [])
            .map((s) => Split.fromJson(Map<String, dynamic>.from(s)))
            .toList(),
        splits: (json['splits'] as List<dynamic>? ?? [])
            .map((s) => Split.fromJson(Map<String, dynamic>.from(s)))
            .toList(),
        pieces: (json['pieces'] as List<dynamic>? ?? [])
            .map((p) => Piece.fromJson(Map<String, dynamic>.from(p)))
            .toList(),
        alertCounts: Map<String, int>.from(json['alertCounts'] ?? {}),
      );
}

/// 練習セッション
class Session {
  static const currentSchemaVersion = 3;

  final int schemaVersion;
  final String id;
  final DateTime startedAt;
  final DateTime endedAt;
  final String boatTypeName;
  final String seatPosLabel;
  final List<TrackPoint> points;
  final SessionSummary summary;
  final SessionDiagnosticMetadata? diagnosticMetadata;
  final List<AlertDiagnosticEvent> alertEvents;
  final List<SessionDiagnosticEvent> diagnosticEvents;

  /// `AlertEpisode.id` → `AlertEpisodeRating.name`。
  final Map<String, String> alertEpisodeRatings;

  /// この練習の警告全体への一言評価(`AlertOverallRating.name`)。未評価は null。
  final String? alertOverallRating;

  /// 診断ログを共有した時刻。未送信は null。
  ///
  /// 「未送信のログをまとめて送る」の対象を決めるためだけに使う。
  /// 過去の記録には項目が無いので、未送信として読む。
  final DateTime? diagnosticsSharedAt;

  /// falseの場合は、航行中のチェックポイントから回復した記録。
  ///
  /// 過去バージョンのJSONにはフィールドがないため、省略時は
  /// 完了済みとして互換性を保つ。
  final bool isComplete;

  /// 漕いだ本人の評価とひとこと(R1)。未入力は null。
  final SessionUserFeedback? userFeedback;

  /// 練習の後の「今日の記録」シートを出した時刻。出したら二度と出さない(R1-R12)。
  final DateTime? endPromptShownAt;

  /// 記録の終わり方。終了操作で終わった記録は null。途切れた記録を次回起動時に
  /// 完了へ直したものは [endReasonRecoveredAfterTermination](R1-R14)。
  final String? endReason;

  static const endReasonRecoveredAfterTermination = 'recoveredAfterTermination';

  /// 終了操作をせずに途切れ、最後の記録の時刻で確定した記録か。
  bool get wasRecoveredAfterTermination =>
      endReason == endReasonRecoveredAfterTermination;

  Session({
    this.schemaVersion = currentSchemaVersion,
    required this.id,
    required this.startedAt,
    required this.endedAt,
    required this.boatTypeName,
    required this.seatPosLabel,
    required this.points,
    required this.summary,
    this.isComplete = true,
    this.diagnosticMetadata,
    this.alertEvents = const [],
    this.diagnosticEvents = const [],
    this.alertEpisodeRatings = const {},
    this.alertOverallRating,
    this.diagnosticsSharedAt,
    this.userFeedback,
    this.endPromptShownAt,
    this.endReason,
  });

  bool get isDiagnosticsShared => diagnosticsSharedAt != null;

  /// [alertOverallRating] と [diagnosticsSharedAt] は null へ戻せるよう、
  /// 関数で渡す(`() => null` で消す)。
  Session copyWith({
    DateTime? endedAt,
    SessionSummary? summary,
    bool? isComplete,
    SessionDiagnosticMetadata? diagnosticMetadata,
    List<AlertDiagnosticEvent>? alertEvents,
    List<SessionDiagnosticEvent>? diagnosticEvents,
    Map<String, String>? alertEpisodeRatings,
    String? Function()? alertOverallRating,
    DateTime? Function()? diagnosticsSharedAt,
    SessionUserFeedback? Function()? userFeedback,
    DateTime? endPromptShownAt,
    String? endReason,
  }) =>
      Session(
        schemaVersion: schemaVersion,
        id: id,
        startedAt: startedAt,
        endedAt: endedAt ?? this.endedAt,
        boatTypeName: boatTypeName,
        seatPosLabel: seatPosLabel,
        points: points,
        summary: summary ?? this.summary,
        isComplete: isComplete ?? this.isComplete,
        diagnosticMetadata: diagnosticMetadata ?? this.diagnosticMetadata,
        alertEvents: alertEvents ?? this.alertEvents,
        diagnosticEvents: diagnosticEvents ?? this.diagnosticEvents,
        alertEpisodeRatings: alertEpisodeRatings ?? this.alertEpisodeRatings,
        alertOverallRating: alertOverallRating != null
            ? alertOverallRating()
            : this.alertOverallRating,
        diagnosticsSharedAt: diagnosticsSharedAt != null
            ? diagnosticsSharedAt()
            : this.diagnosticsSharedAt,
        userFeedback: userFeedback != null ? userFeedback() : this.userFeedback,
        endPromptShownAt: endPromptShownAt ?? this.endPromptShownAt,
        endReason: endReason ?? this.endReason,
      );

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'id': id,
        'startedAt': startedAt.millisecondsSinceEpoch,
        'endedAt': endedAt.millisecondsSinceEpoch,
        'boatTypeName': boatTypeName,
        'seatPosLabel': seatPosLabel,
        'points': points.map((p) => p.toJson()).toList(),
        'summary': summary.toJson(),
        'isComplete': isComplete,
        if (diagnosticMetadata != null)
          'diagnosticMetadata': diagnosticMetadata!.toJson(),
        if (alertEvents.isNotEmpty)
          'alertEvents': alertEvents.map((event) => event.toJson()).toList(),
        if (diagnosticEvents.isNotEmpty)
          'diagnosticEvents':
              diagnosticEvents.map((event) => event.toJson()).toList(),
        if (alertEpisodeRatings.isNotEmpty)
          'alertEpisodeRatings': alertEpisodeRatings,
        if (alertOverallRating != null)
          'alertOverallRating': alertOverallRating,
        if (diagnosticsSharedAt != null)
          'diagnosticsSharedAt': diagnosticsSharedAt!.millisecondsSinceEpoch,
        if (userFeedback != null) 'userFeedback': userFeedback!.toJson(),
        if (endPromptShownAt != null)
          'endPromptShownAt': endPromptShownAt!.millisecondsSinceEpoch,
        if (endReason != null) 'endReason': endReason,
      };

  factory Session.fromJson(Map<String, dynamic> json) => Session(
        schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
        id: json['id'] as String,
        startedAt: DateTime.fromMillisecondsSinceEpoch(
            (json['startedAt'] as num).toInt()),
        endedAt: DateTime.fromMillisecondsSinceEpoch(
            (json['endedAt'] as num).toInt()),
        boatTypeName: json['boatTypeName'] as String? ?? '',
        seatPosLabel: json['seatPosLabel'] as String? ?? '',
        points: (json['points'] as List<dynamic>? ?? [])
            .map((p) => TrackPoint.fromJson(Map<String, dynamic>.from(p)))
            .toList(),
        summary:
            SessionSummary.fromJson(Map<String, dynamic>.from(json['summary'])),
        isComplete: json['isComplete'] as bool? ?? true,
        diagnosticMetadata: json['diagnosticMetadata'] is Map
            ? SessionDiagnosticMetadata.fromJson(
                Map<String, dynamic>.from(json['diagnosticMetadata'] as Map))
            : null,
        alertEvents: (json['alertEvents'] as List<dynamic>? ?? const [])
            .map((event) => AlertDiagnosticEvent.fromJson(
                Map<String, dynamic>.from(event as Map)))
            .toList(growable: false),
        diagnosticEvents:
            (json['diagnosticEvents'] as List<dynamic>? ?? const [])
                .map((event) => SessionDiagnosticEvent.fromJson(
                    Map<String, dynamic>.from(event as Map)))
                .toList(growable: false),
        alertEpisodeRatings: Map<String, String>.from(
            json['alertEpisodeRatings'] as Map? ?? const {}),
        alertOverallRating: json['alertOverallRating'] as String?,
        diagnosticsSharedAt: json['diagnosticsSharedAt'] is num
            ? DateTime.fromMillisecondsSinceEpoch(
                (json['diagnosticsSharedAt'] as num).toInt())
            : null,
        userFeedback: SessionUserFeedback.fromJson(json['userFeedback']),
        endPromptShownAt: json['endPromptShownAt'] is num
            ? DateTime.fromMillisecondsSinceEpoch(
                (json['endPromptShownAt'] as num).toInt())
            : null,
        endReason: json['endReason'] as String?,
      );
}
