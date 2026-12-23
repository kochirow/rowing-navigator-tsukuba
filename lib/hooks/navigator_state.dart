import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/boat_model.dart';
import '../models/message_model.dart';
import '../models/nav_config_model.dart';
import '../models/navigation_warning.dart';
import '../models/safety_snapshot.dart';
import '../models/shared_stroke_trace.dart';
import '../models/static_obstacle_model.dart';
import '../services/channel_centerline.dart';
import '../services/channel_lane_resolver.dart';
import '../services/gps_health_monitor.dart';
import '../services/preset_obstacle_service.dart';
import '../services/risk_evaluator_settings_service.dart';
import '../services/rowing_motion_fusion.dart';
import '../services/warning_audio_volume_settings_service.dart';
import '../types/nav_mode.dart';
import '../types/safety_level.dart';

/// 航行フックが地図や操作パネルに渡す状態と操作。
class UseNavigator {
  final ValueNotifier<NavConfig?> config;
  final ValueNotifier<NavMode> mode;
  final ValueNotifier<SafetyLevel> safetyLevel;
  final ValueNotifier<NavigationWarning?> currentWarning;
  final ValueNotifier<List<NavigationWarning>> activeWarnings;
  final ValueNotifier<int> activeWarningCount;
  final ValueNotifier<SafetyRunMode> safetyRunMode;

  /// 確度の低い当たり予測を鳴らし始める残り時間(保存名は旧来の「本警告」)。
  /// いま効いている値で、チーム共有の値も反映済み。
  /// 使い方画面の説明文を実際の設定と一致させるために公開する(読むだけ)。
  final ValueNotifier<double> primaryWarningLeadTimeSeconds;

  /// 鳴っている警告音の指示(読むだけ)。画面の縁の点滅を音と連動させるために公開する。
  final ValueNotifier<AudioDirective?> audioDirective;
  final ValueNotifier<double> warningTimeSeconds;
  final ValueNotifier<Boat?> myBoat;
  final ValueNotifier<List<Boat>> otherBoats;
  final ValueNotifier<List<Message>> receivedPracticeLogMessages;
  final ValueNotifier<List<StaticObstacle>> obstacles;
  final ValueNotifier<ChannelCenterline?> channelCenterline;
  final ValueNotifier<ChannelLaneResolver?> channelLaneResolver;
  final List<List<LatLng>>? guidanceExclusions;
  final bool hasGuidanceFix;
  final ValueNotifier<GpsHealthQuality> gpsQuality;
  final ValueNotifier<bool>? backgroundUnconfirmed;
  final ValueNotifier<bool> isGpsStreamRecovering;
  final ValueNotifier<bool> isPositionSharingUnavailable;

  /// 位置共有の能力が確認できない状態。**表示のみ。音は足さない。**
  ///
  /// 「他艇がいない」とは区別する。0隻は正常状態でもあり得るので、
  /// 隻数ではなく能力(購読接続・送信設定・認可)を見ている。
  final ValueNotifier<bool> isSharingCapabilityUnconfirmed;

  /// 端末の出力音量が低い。**表示のみ。音は足さない。**
  final ValueNotifier<bool> isAudioOutputVolumeLow;
  final ValueNotifier<bool> isDynamicReceiveUnavailable;

  /// 陸上と判定して警告音を止めている状態。
  /// 検知・表示・記録・位置共有は止まっていない。
  final ValueNotifier<bool> isAshore;

  /// 陸上判定を手動で解除する。
  final void Function() overrideAshoreToWater;
  final ValueNotifier<bool> isTemporaryObstacleReceiveUnavailable;
  final ValueNotifier<bool> isSharedSafetyCalibrationSyncUnavailable;
  final ValueNotifier<String> safetySettingsLabel;
  final ValueNotifier<bool> safetySettingsNeedsAttention;
  final ValueNotifier<DangerZoneSettingsSource?> dangerZoneSettingsSource;
  final ValueNotifier<int?> appliedSharedSafetyRevision;
  final ValueNotifier<bool> reverseGuidanceAudioEnabled;
  final ValueNotifier<bool> sakuragawaReverseGuidanceAudioEnabled;
  final ValueNotifier<bool> isWatching;
  final ValueNotifier<bool> isTransitioning;
  final ValueNotifier<DateTime> preProcessTime;
  final ValueNotifier<DateTime> postProcessTime;
  final ValueNotifier<DateTime?> sessionStartedAt;
  final ValueNotifier<double> totalDistance;
  final ValueNotifier<int?> batteryLevel;
  final ValueNotifier<double?> spm;
  final ValueNotifier<RowingMotionMetrics?> strokeMotion;

  /// 直近1ストロークの共有用波形。監視共有がONのときだけ送られる。
  final ValueNotifier<SharedStrokeTrace?> latestStrokeTrace;

  final ValueNotifier<String?> audioError;
  final Future<Position> Function(LocationAccuracy accuracy) getCurrentPosition;
  final Future<void> Function(NavConfig config) startNavigation;
  final Future<bool> Function() checkAudio;
  final Future<bool> Function() testAudio;

  /// アプリ内の警告音量 [0.0〜1.0]。実際の音量は端末の音量との掛け算。
  final WarningAudioVolume warningAudioVolume;
  final Future<void> Function(double volume) setWarningAudioVolume;

  /// 監視モードで異常を検知したときに鳴らす通知音。
  final Future<void> Function() playCoachAnomalyAlert;
  final Future<void> Function() stopNavigation;
  final Future<void> Function() startWatching;
  final Future<void> Function() stopWatching;
  final Future<void> Function() reloadDefaultObstacles;
  final Future<bool> Function({
    required String key,
    required Object? from,
    required Object? to,
    int? sharedRevision,
  }) applyNavigationObstacleSettings;
  final Future<void> Function(
    WarningLeadTimes previous,
    int? sharedRevision,
  ) applyWarningLeadTimesDuringNavigation;
  final void Function(bool enabled) setReverseGuidanceAudioEnabled;
  final void Function(bool enabled) setSakuragawaReverseGuidanceAudioEnabled;

  UseNavigator({
    required this.config,
    required this.mode,
    required this.safetyLevel,
    required this.currentWarning,
    required this.activeWarnings,
    required this.activeWarningCount,
    required this.safetyRunMode,
    required this.primaryWarningLeadTimeSeconds,
    required this.audioDirective,
    required this.warningTimeSeconds,
    required this.myBoat,
    required this.otherBoats,
    required this.receivedPracticeLogMessages,
    required this.obstacles,
    required this.channelCenterline,
    required this.channelLaneResolver,
    required this.guidanceExclusions,
    required this.hasGuidanceFix,
    required this.gpsQuality,
    this.backgroundUnconfirmed,
    required this.isGpsStreamRecovering,
    required this.isPositionSharingUnavailable,
    required this.isSharingCapabilityUnconfirmed,
    required this.isAudioOutputVolumeLow,
    required this.isDynamicReceiveUnavailable,
    required this.isAshore,
    required this.overrideAshoreToWater,
    required this.isTemporaryObstacleReceiveUnavailable,
    required this.isSharedSafetyCalibrationSyncUnavailable,
    required this.safetySettingsLabel,
    required this.safetySettingsNeedsAttention,
    required this.dangerZoneSettingsSource,
    required this.appliedSharedSafetyRevision,
    required this.reverseGuidanceAudioEnabled,
    required this.sakuragawaReverseGuidanceAudioEnabled,
    required this.isWatching,
    required this.isTransitioning,
    required this.preProcessTime,
    required this.postProcessTime,
    required this.sessionStartedAt,
    required this.totalDistance,
    required this.batteryLevel,
    required this.spm,
    required this.strokeMotion,
    required this.latestStrokeTrace,
    required this.audioError,
    required this.getCurrentPosition,
    required this.startNavigation,
    required this.checkAudio,
    required this.testAudio,
    required this.warningAudioVolume,
    required this.setWarningAudioVolume,
    required this.playCoachAnomalyAlert,
    required this.stopNavigation,
    required this.startWatching,
    required this.stopWatching,
    required this.reloadDefaultObstacles,
    required this.applyNavigationObstacleSettings,
    required this.applyWarningLeadTimesDuringNavigation,
    required this.setReverseGuidanceAudioEnabled,
    required this.setSakuragawaReverseGuidanceAudioEnabled,
  });
}
