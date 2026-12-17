import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:rowing_navigator/config/location_activity_config.dart';
import 'package:rowing_navigator/config/navigator_config.dart';
import 'package:rowing_navigator/config/practice_log_config.dart';

import 'location_activity_settings_service.dart';

// =============================================
// 位置情報サービス
// =============================================
class GeoService {
  GeoService({
    Future<Position?> Function()? lastKnownPosition,
    LocationActivitySettingsService? activitySettings,
  })  : _lastKnownPosition =
            lastKnownPosition ?? Geolocator.getLastKnownPosition,
        _activitySettings =
            activitySettings ?? LocationActivitySettingsService();

  /// OSの最後の位置を取る関数。テストでは差し替える。
  final Future<Position?> Function() _lastKnownPosition;
  final LocationActivitySettingsService _activitySettings;
  Position? _lastObservedPosition;

  /// 航行中の位置取得に使う用途指定(R7)。航行開始の前に
  /// [refreshNavigationActivity] で端末の設定を読み直す。
  NavigationLocationActivity _navigationActivity =
      defaultNavigationLocationActivity;
  NavigationLocationActivity get navigationActivity => _navigationActivity;

  /// 端末の設定(「詳細」で fitness に戻したか)を読み直す。失敗しても既定を使う。
  Future<NavigationLocationActivity> refreshNavigationActivity() async {
    _navigationActivity = await _activitySettings.load();
    return _navigationActivity;
  }

  bool independentNavigation = false;

  LocationSettings _locationSettings(
    LocationAccuracy accuracy, {
    Duration? timeLimit,
  }) {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: accuracy,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 1),
        timeLimit: timeLimit,
        foregroundNotificationConfig: independentNavigation
            ? null
            : const ForegroundNotificationConfig(
                notificationTitle: 'Rowing Navigator が航行を記録中',
                // 実機のlock/background試験が完了するまでは、安全評価の継続を
                // 通知文だけで保証しない。通知はセッション実行中の事実だけを示す。
                notificationText: '航行中です。位置の共有と警告を続けています。',
                notificationChannelName: '航行中の位置情報',
                enableWakeLock: true,
                setOngoing: true,
              ),
      );
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: accuracy,
        // -1 is kCLDistanceFilterNone. 0 is not equivalent in
        // geolocator_apple's Objective-C mapper (2.3.13 and 2.4.3).
        distanceFilter: iosDistanceFilterNone,
        timeLimit: timeLimit,
        activityType: switch (_navigationActivity) {
          NavigationLocationActivity.maritime => ActivityType.maritime,
          NavigationLocationActivity.fitness => ActivityType.fitness,
        },
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
      );
    }
    return LocationSettings(
      accuracy: accuracy,
      distanceFilter: 0,
      timeLimit: timeLimit,
    );
  }

  @visibleForTesting
  LocationSettings locationSettingsForTesting(
    LocationAccuracy accuracy, {
    Duration? timeLimit,
  }) =>
      _locationSettings(accuracy, timeLimit: timeLimit);

  // 現在地を取得
  Future<Position> getCurrentPosition(LocationAccuracy accuracy,
      {Duration? timeout}) async {
    final Position position = await Geolocator.getCurrentPosition(
      locationSettings: _locationSettings(
        accuracy,
        timeLimit:
            timeout ?? const Duration(seconds: initialPositionTimeoutSeconds),
      ),
    );
    _lastObservedPosition = position;
    return position;
  }

  /// 航行開始用の位置を取得する。**例外を投げず、無ければ null を返す。**
  ///
  /// 同じ画面で既に取得した位置かOSのlast-known fixを足掛かりにする。
  /// 新しいfixは待たない(直後に始まる位置streamが届ける)。初回位置が
  /// 無いことを理由に航行開始を止めない(原則1・不変条件5)。古さ・精度は
  /// 呼び出し側のGPS品質監視で「利用不可」として扱い、新しいstream測位を待つ。
  Future<Position?> getNavigationBootstrapPosition() async {
    final observed = _lastObservedPosition;
    if (observed != null) return observed;
    try {
      return await _lastKnownPosition();
    } catch (error) {
      debugPrint('航行開始用のlast-known位置を取得できません(開始は続けます): $error');
      return null;
    }
  }

  Stream<Position> getPositionStream(LocationAccuracy accuracy) {
    return Geolocator.getPositionStream(
      locationSettings: _locationSettings(accuracy),
    ).map((position) {
      _lastObservedPosition = position;
      return position;
    });
  }

  /// 監視者トラック専用。航行用の1秒・bestForNavigation設定を流用せず、
  /// 画面消灯中も位置バックグラウンド資格を維持しつつ10秒単位で記録する。
  Stream<Position> getObserverPositionStream() {
    final LocationSettings settings;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      settings = AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
        intervalDuration: const Duration(seconds: observerTrackIntervalSec),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Rowing Navigator が監視記録中',
          notificationText: '監視ログを記録中です。',
          notificationChannelName: '監視中の位置情報',
          enableWakeLock: false,
          setOngoing: true,
        ),
      );
    } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      settings = AppleSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
        activityType: ActivityType.fitness,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
      );
    } else {
      settings = const LocationSettings(
          accuracy: LocationAccuracy.high, distanceFilter: 5);
    }
    return Geolocator.getPositionStream(locationSettings: settings)
        .map((position) {
      _lastObservedPosition = position;
      return position;
    });
  }
}
