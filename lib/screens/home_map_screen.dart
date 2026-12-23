import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:geolocator/geolocator.dart';
/* spellchecker: disable */
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/providers/nav_config_providers.dart';
import '../features/home_map/first_person_map.dart';
import '../features/home_map/first_person_navigation.dart';
import '../features/home_map/widgets/first_person_overlay.dart';
import '../features/home_map/prediction_shapes.dart';
import 'package:rowing_navigator/features/home_map/widgets/nav_setting_modal.dart';
import 'package:rowing_navigator/features/home_map/widgets/navigation_safety_settings_sheet.dart';

import '../config/coach_config.dart';
import '../config/map_style_config.dart';
import '../config/navigator_config.dart';
import '../features/home_map/widgets/boat_list_panel.dart';
import '../features/home_map/widgets/boat_status_card.dart';
import '../features/home_map/widgets/practice_log_status.dart';
import '../features/home_map/widgets/background_location_disclosure_dialog.dart';
import '../features/home_map/widgets/ashore_notice.dart';
import '../features/home_map/widgets/observer_priority_banner.dart';
import '../features/home_map/widgets/observer_status_icon.dart';
import '../features/home_map/widgets/map_display_panel.dart';
import '../features/home_map/map_menu_layout.dart';
import '../features/home_map/feature_reel/feature_reel.dart';
import '../hooks/use_pending_log_count.dart';
import '../features/home_map/widgets/map_menu_sheet.dart';
import '../features/home_map/widgets/nav_phase_chip.dart';
import '../features/home_map/widgets/navigation_status_panel.dart';
import '../features/home_map/widgets/reverse_guidance_audio_notice.dart';
import '../features/home_map/widgets/rounded_button.dart';
import '../features/home_map/widgets/nav_widgets.dart';
import '../features/home_map/widgets/stroke_trace_sheet.dart';
import '../hooks/use_coach_watch.dart';
import '../hooks/use_observer_session.dart';
import '../hooks/use_stroke_trace_sharing.dart';
import '../hooks/use_tracking.dart';
import '../services/channel_centerline.dart';
import '../services/collision_risk_evaluator_service.dart';
import '../services/map_render_update_policy.dart';
import '../services/safety_shape_overlay_service.dart';
import '../types/tracking_mode.dart';
import '../utils/rowing_navigation.dart';
import '../widgets/map_control_button.dart';
import '../widgets/app_state_views.dart';
import '../features/home_map/area_outline_lines.dart';
import '../features/home_map/session_end_prompt.dart';
import '../models/navigation_warning.dart';
import '../theme/app_theme.dart';
import '../theme/hazard_palette.dart';
import '../theme/map_layer_spec.dart';
import '../utils/tactile_feedback.dart';
import '../hooks/use_navigator.dart';
import '../hooks/use_lap_metrics.dart';
import '../hooks/use_workout.dart';
import '../hooks/use_nav_map.dart';
import '../models/nav_config_model.dart';
import '../services/auth_service.dart';
import '../services/map_display_settings_service.dart';
import '../services/permission_service.dart';
import '../services/preset_obstacle_service.dart';
import '../services/team_service.dart';
import '../types/home_phase.dart';
import '../types/marker_type.dart';
import '../types/nav_mode.dart';
import 'app_entry_gate.dart';
import 'about_app_screen.dart';
import 'area_setting_screen.dart';
import 'danger_zone_settings_screen.dart';
import 'device_status_screen.dart';
import 'record_list_screen.dart';
import 'practice_log_list_screen.dart';
import 'first_run_guide_screen.dart';
import 'usage_guide_screen.dart';
import 'team_screen.dart';

const _sakuragawaFallbackCenter = LatLng(36.069, 140.208);

/// 自艇を画面上端から指定の比率の位置へ置くための
/// カメラパディング。上寄せ(比率 < 0.5)なら下側へ入れる。
EdgeInsets _selfBoatCameraPadding(double mapHeight, double selfY) {
  if (!mapHeight.isFinite || mapHeight <= 0) return EdgeInsets.zero;
  final shift = mapHeight * (2 * selfY - 1);
  return shift >= 0
      ? EdgeInsets.only(top: shift)
      : EdgeInsets.only(bottom: -shift);
}

enum _NavigationStartRecoveryAction {
  none,
  locationSettings,
  audioCheck,
}

class _NavigationStartRecovery {
  final String message;
  final String? actionLabel;
  final _NavigationStartRecoveryAction action;

  const _NavigationStartRecovery({
    required this.message,
    this.actionLabel,
    this.action = _NavigationStartRecoveryAction.none,
  });
}

_NavigationStartRecovery _navigationStartRecoveryFor(Object error) {
  final detail = error.toString().replaceFirst('Bad state: ', '');
  final normalized = detail.toLowerCase();
  if (detail.contains('音声') || detail.contains('警告音')) {
    return const _NavigationStartRecovery(
      message: '警告音を準備できません。端末の音量と音声出力を確認してください。',
      actionLabel: '音声確認',
      action: _NavigationStartRecoveryAction.audioCheck,
    );
  }
  if (detail.contains('権限') ||
      detail.contains('位置情報サービス') ||
      detail.contains('位置情報の利用許可')) {
    return const _NavigationStartRecovery(
      message: '位置情報を利用できません。端末の位置情報設定を確認してください。',
      actionLabel: '位置情報設定',
      action: _NavigationStartRecoveryAction.locationSettings,
    );
  }
  if (detail.contains('GPS') ||
      normalized.contains('timeout') ||
      detail.contains('現在地') ||
      detail.contains('位置を取得')) {
    return const _NavigationStartRecovery(
      message: 'GPSを十分に受信できません。空が見える屋外へ移動して、同じ画面から再試行してください。',
    );
  }
  if (detail.contains('危険区域') ||
      normalized.contains('firebase') ||
      normalized.contains('network') ||
      normalized.contains('connection') ||
      detail.contains('通信')) {
    return const _NavigationStartRecovery(
      message: '通信データを準備できません。通信状態を確認し、同じ画面から再試行してください。',
    );
  }
  // 例外の文面は利用者が対処できる情報ではないので、画面に出さずログへ残す。
  debugPrint('航行開始の失敗: $detail');
  return const _NavigationStartRecovery(
    message: '航行の準備を完了できませんでした。同じ画面から再試行してください。',
  );
}

Future<bool> _confirmBackgroundLocationUse(BuildContext context) async {
  final currentPermission = await Geolocator.checkPermission();
  if (currentPermission == LocationPermission.always) return true;
  if (!context.mounted) return false;

  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const BackgroundLocationDisclosureDialog(),
      ) ??
      false;
}

void _returnToTeamEntry(BuildContext context) {
  Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const AppEntryGate()),
    (_) => false,
  );
}

/// アプリのホーム。起動から終了まで、地図が全画面のまま変わらない。
///
/// **導線は「地図」と「メニュー」の2つだけ。** 一時期は出艇前だけ
/// 3つのタブ(出艇/記録/準備)を出していたが、地図の上のメニューと同じ高さに
/// 2本目の導線ができ、どちらを見れば目的の物があるのか判断させることに
/// なった。航行中は地図が全画面でなければならず、そこで触る項目を置く
/// メニューは消せない。だから消したのはタブのほうである。
///
/// 姿勢(`HomePhase`)で操作を割るという考えはそのまま残っている。ただし
/// 姿勢は状況によって勝手に変わるもので、利用者がタブで選ぶものではない。
/// 姿勢は**メニューの中身**を決めるだけでよい。
class HomeMapScreen extends HookConsumerWidget {
  const HomeMapScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Hooks
    final navigator = useNavigator();
    final navMap = useNavMap();
    final tracking = useTracking();
    final auth = AuthService();
    final coachWatchEnabled =
        navigator.mode.value == NavMode.observer && navigator.isWatching.value;
    final observerSession = useObserverSession(
      enabled: coachWatchEnabled,
      otherBoats: navigator.otherBoats,
      receivedMessages: navigator.receivedPracticeLogMessages,
      teamId: TeamService.activeMembership?.teamId,
      recordedBy: auth.currentUser?.uid,
      channelCenterline: navigator.channelCenterline.value,
      channelLaneResolver: navigator.channelLaneResolver.value,
    );
    final coachWatch = observerSession.coachWatch;
    final watchedAt = DateTime.now();
    final watchedBoats = coachWatchEnabled
        ? liveCoachStatuses(coachWatch.boatStatuses.value,
            navigator.otherBoats.value, watchedAt)
        : const <BoatStatus>[];
    final observerWarnings = observerSession.warnings;
    final practiceLogRecording = observerSession.recording;
    // State
    final loading = useState(true);
    final initLatLng = useState<LatLng?>(null);
    final initError = useState<String?>(null);
    final initAttempt = useState(0);
    final locationPermissionGranted = useState(false);
    final showInfo = useState(false);
    final showBoatList = useState(false);
    final shipDomains = useState<Set<Polygon>>({});
    // 停止距離の輪。ポリラインなので、監視モードの航跡と1つの集合へまとめて
    // 地図へ渡す(片方を設定するともう片方が消える事故を防ぐ)。
    final stoppingDistanceLines = useState<Set<Polyline>>({});
    final shipDomainRenderSnapshot = useRef<ShipDomainRenderSnapshot?>(null);
    final obstacles = useState<Set<Polygon>>({});
    // 開発者が明示的に有効化したときだけ判定形状を加える別レイヤー。
    // 通常の shipDomains はここへ判定用の拡張を混ぜない（不変条件6）。
    final developerSafetyShapeOverlay = useState<Set<Polygon>>({});
    // 航路の中央線。**表示専用**なので use_navigator(安全経路のフック)へは
    // 通さず、画面側で直接読む。読めなくても航行・警告は従来どおり動く
    // (原則1)。
    final channelCenterlines =
        useState<Map<String, ChannelCenterline>>(const {});
    final showChannelLanes = useState(true); // 既定ON
    final channelDividerLines = useState<Set<Polyline>>({});
    // 直射日光下で危険区域を浮き上がらせる地図スタイル(端末内設定)。
    final highContrastMap = useState(false);
    final firstPerson = useState(false);
    // ホームで機能の紹介を流すか(メニューの「表示」で切り替える。既定ON)。
    final featureReel = useFeatureReelSetting();
    // 航行中の「夜の配色」。航行中かつ通常地図のときだけ暗い地図にし、
    // 予測線・危険区域もそれに合わせた色にする(NavPalette・HazardPalette)。
    // 高コントラスト・航空写真を選んだときはその選択を優先する(原則2)。
    // 見た目だけで、安全判定・警告には関係しない。
    // 計器の下半分(ドラム)。表示専用で、記録は練習全体のまま残る。
    final lap = useLapMetrics(
      myBoat: navigator.myBoat.value,
      fixProcessedAt: navigator.postProcessTime.value,
      totalDistanceMeters: navigator.totalDistance.value,
      motion: navigator.strokeMotion.value,
      sessionStartedAt: navigator.sessionStartedAt.value,
    );
    // ワークアウト(表示専用)。航行が終われば止まる。
    final workout = useWorkout(
      myBoat: navigator.myBoat.value,
      fixProcessedAt: navigator.postProcessTime.value,
      totalDistanceMeters: navigator.totalDistance.value,
      motion: navigator.strokeMotion.value,
      navigating: navigator.mode.value == NavMode.navigator,
    );
    final useNightMap = navigator.mode.value == NavMode.navigator &&
        navMap.mapType.value == MapType.normal &&
        !highContrastMap.value;
    final inFirstPerson =
        firstPerson.value && navigator.mode.value == NavMode.navigator;
    final landscapeView = inFirstPerson &&
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final selfX = landscapeView ? firstPersonLandscapeX : 0.5;
    final selfY =
        inFirstPerson ? firstPersonSelfY : navigationSelfBoatScreenRatio;
    final following = inFirstPerson &&
        navMap.isReady.value &&
        tracking.mode.value == TrackingMode.track;
    final course = useFirstPersonNavigation(navigator, following: following);
    final lastTiltedView = useRef<CameraPosition?>(null);
    final showDeveloperSafetyShapeOverlay = useState(false);
    useStrokeTraceSharing(
      // 監視への共有は計測と一体で、切替を持たない。航行中の画面には
      // 波形を出さない(2026-08-13に廃止)が、陸上で見る監視端末では
      // 有用なので共有は残す。共有先は位置共有と同じチーム内で、
      // 増える転送量は位置の1/20未満(2026-08-03 設計メモ)。
      // 共有は安全経路の外側。ここが失敗しても位置共有・警告は動き続ける。
      enabled: navigator.mode.value == NavMode.navigator &&
          (navigator.config.value?.strokeRateEnabled ?? false),
      boatId: navigator.config.value?.boatId,
      trace: navigator.latestStrokeTrace,
    );
    final mapDisplaySettings = useMemoized(MapDisplaySettingsService.new);
    final safetyShapeOverlayService =
        useMemoized(SafetyShapeOverlayService.new);
    final announcedImminentWarnings = useRef(<String>{});
    final previousSharedCalibrationFailure = useRef(false);
    final announcedCoachAnomalies = useRef(<String, DateTime>{});
    final lowBatteryNotificationShown = useRef(false);
    final gestureAutoRecenterTimer = useRef<Timer?>(null);
    // Services
    final permission = PermissionService();
    // Constants
    const locationAccuracy = LocationAccuracy.bestForNavigation;

    void showNavigationStartFailure(Object error) {
      final recovery = _navigationStartRecoveryFor(error);
      SnackBarAction? action;
      switch (recovery.action) {
        case _NavigationStartRecoveryAction.locationSettings:
          action = SnackBarAction(
            label: recovery.actionLabel!,
            onPressed: () async => Geolocator.openAppSettings(),
          );
          break;
        case _NavigationStartRecoveryAction.audioCheck:
          action = SnackBarAction(
            label: recovery.actionLabel!,
            onPressed: () async {
              final ok = await navigator.testAudio();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(ok
                    ? '警告音を再生しました。実際に聞こえたことを確認してください。'
                    : '音声を再生できませんでした。端末の音量・消音設定を確認してください。'),
              ));
            },
          );
          break;
        case _NavigationStartRecoveryAction.none:
          break;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(recovery.message),
          duration: const Duration(seconds: 7),
          action: action,
        ));
    }

    focusP14y(double lat, double lng, double heading,
        {bool force = false, double? overrideZoomLevel}) async {
      // 地図がまだ作られていなければ何もしない。地図は航行の前提ではない
      // (航行開始・GPS・警告・位置共有は地図を待たない。原則1)。地図が
      // 準備できれば、艇印の描画(`navMap.isReady` を依存に持つ useEffect)
      // から自艇の追従が始まる。
      if (!navMap.isReady.value) return;
      // Focus programatically
      tracking.setProgFlag(true); // プログラムによる操作フラグを立てる
      try {
        final currentZoomLevel = await navMap.getZoomLevel();
        // 航行中に利用者が選んだ拡大・縮小倍率を保ったまま、現在地へ
        // 戻す。以前は縮小した場合に18へ戻ってしまっていた。
        //
        // [overrideZoomLevel] を渡すのは航行開始・監視開始の1回だけ。
        // 毎秒の追従・ジェスチャー後の自動復帰では渡さないため、利用者が
        // ピンチで選んだ倍率は上書きされない(原則2)。
        final zoomLevel = overrideZoomLevel ??
            zoomForMapRefocus(
              currentZoomLevel,
              fallbackZoomLevel: initialMapZoomLevel,
            );
        final tilt =
            firstPerson.value && navigator.mode.value == NavMode.navigator
                ? firstPersonTilt
                : 0.0;
        final moved = await navMap.focus(lat, lng, heading, zoomLevel,
            force: force, tilt: tilt);
        // 微小更新を省略した場合はonCameraIdleが呼ばれない。
        if (!moved) tracking.setProgFlag(false);
      } catch (_) {
        tracking.setProgFlag(false);
        rethrow;
      }
    }

    // 航行終了や追従解除中の設定変更でも、次の画面に傾きを残さない。
    useEffect(() {
      if (inFirstPerson) return null;
      final view = lastTiltedView.value;
      lastTiltedView.value = null;
      if (view != null && view.tilt != 0 && navMap.isReady.value) {
        unawaited(focusP14y(
                view.target.latitude, view.target.longitude, view.bearing,
                force: true, overrideZoomLevel: view.zoom)
            .catchError((Object _) {}));
      }
      return null;
    }, [inFirstPerson]);

    /// 監視中の全艇が収まる位置へカメラを引く。
    ///
    /// 監視者は陸上にいて端末を操作できるため、確認ダイアログは挟まない
    /// (誤操作しても自分でもう一度動かせる)。
    Future<void> fitAllWatchedBoats() async {
      final points = watchedBoats
          .map((status) => LatLng(status.boat.lat, status.boat.lng))
          .toList();
      if (points.isEmpty) return;
      // 自動追従に戻されないよう、プログラムによる操作として扱う。
      tracking.setProgFlag(true);
      try {
        await navMap.fitBounds(points);
      } catch (_) {
        // 地図が準備できていないだけ。監視表示はそのまま続く。
        tracking.setProgFlag(false);
      }
    }

    /// 監視中に指定した艇へカメラを寄せる。艇一覧・異常チップから使う。
    ///
    /// 倍率は `max(現在の倍率, watchFocusMinimumZoomLevel)`。引きすぎている
    /// ときだけ寄せ、すでに寄っているなら引き戻さない。
    Future<void> focusOnWatchedBoat(String boatId) async {
      final matches =
          watchedBoats.where((status) => status.boat.boatId == boatId);
      if (matches.isEmpty) return;
      final boat = matches.first.boat;
      double zoomLevel;
      try {
        final current = await navMap.getZoomLevel();
        zoomLevel = current.isFinite && current > watchFocusMinimumZoomLevel
            ? current
            : watchFocusMinimumZoomLevel;
      } catch (_) {
        zoomLevel = watchFocusMinimumZoomLevel;
      }
      tracking.setProgFlag(true);
      try {
        // heading に 0 を渡して地図を北固定にする。監視者の見ている向きを
        // 艇の向きで回すと、艇を選ぶたびに地図が回って読めなくなる。
        final moved =
            await navMap.focus(boat.lat, boat.lng, 0, zoomLevel, force: true);
        if (!moved) tracking.setProgFlag(false);
      } catch (_) {
        tracking.setProgFlag(false);
      }
    }

    void cancelGestureAutoRecenter() {
      gestureAutoRecenterTimer.value?.cancel();
      gestureAutoRecenterTimer.value = null;
    }

    void scheduleGestureAutoRecenter() {
      cancelGestureAutoRecenter();
      if (navigator.mode.value != NavMode.navigator ||
          !tracking.mode.value.allowsAutomaticRecentering) {
        return;
      }
      gestureAutoRecenterTimer.value = Timer(mapAutoRecenterDelay, () {
        gestureAutoRecenterTimer.value = null;
        if (navigator.mode.value != NavMode.navigator ||
            !tracking.mode.value.allowsAutomaticRecentering) {
          return;
        }
        tracking.setMode(TrackingMode.track);
        final myBoat = navigator.myBoat.value;
        if (myBoat == null) return;
        unawaited(focusP14y(
          myBoat.lat,
          myBoat.lng,
          rowingMapBearing(myBoat.heading),
          force: true,
        ).catchError((_) {}));
      });
    }

    useEffect(() {
      return cancelGestureAutoRecenter;
    }, const []);

    // 端末とデータ画面の組み立て。地図の値を渡すため、ここに置く。
    DeviceStatusScreen buildDeviceStatusScreen() {
      final boat = navigator.myBoat.value;
      return DeviceStatusScreen(
        latitude: boat?.lat,
        longitude: boat?.lng,
        accuracyMeters: boat?.accuracy,
        speedMetersPerSecond: boat?.speed,
        headingDegrees: boat?.heading,
        lastFixAt: boat?.timestamp,
        batteryPercent: navigator.batteryLevel.value,
        positionSharingUnavailable:
            navigator.isPositionSharingUnavailable.value,
        otherBoatReceiveUnavailable:
            navigator.isDynamicReceiveUnavailable.value,
        sharingCapabilityUnconfirmed:
            navigator.isSharingCapabilityUnconfirmed.value,
        audioOutputVolumeLow: navigator.isAudioOutputVolumeLow.value,
        temporaryObstacleReceiveUnavailable:
            navigator.isTemporaryObstacleReceiveUnavailable.value,
        safetyRunMode: navigator.safetyRunMode.value,
        otherBoatCount: navigator.otherBoats.value.length,
        obstacleCount: navigator.obstacles.value.length,
        navigating: navigator.mode.value == NavMode.navigator,
      );
    }

    // 開発者用の判定形状オーバーレイ設定を読み直す。判定そのものは変えない
    // 表示設定なので、設定画面から戻ったときにだけ復元すればよい。
    Future<void> reloadDeveloperSafetyShapeOverlay() async {
      showDeveloperSafetyShapeOverlay.value =
          await mapDisplaySettings.loadDeveloperSafetyShapeOverlay();
    }

    // いまどの姿勢にいるか。`NavMode.observer` は出艇前と監視中の両方を
    // 含むので、そのままでは画面の出し分けに使えない。
    final phase = navigator.mode.value == NavMode.navigator
        ? HomePhase.navigating
        : navigator.isWatching.value
            ? HomePhase.watching
            : HomePhase.ashore;

    // 表示切替のパネル。メニュー(行き先の一覧)から出して、閉じずに続けて
    // 切り替えられる形にした。理由は `MapDisplayPanel` の説明を参照。
    //
    // 高さの上限を画面の55%にしているのは、上部の計器カードと警告バナーを
    // 覆わないため。警告表示はメニュー・パネルより常に優先する。
    void openDisplayPanel() {
      unawaited(showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.55,
        ),
        builder: (_) => MapDisplayPanel(
          mapType: navMap.mapType,
          onMapTypeChanged: navMap.setMapType,
          showChannelCenterline: showChannelLanes,
          onShowChannelCenterlineChanged: (next) {
            showChannelLanes.value = next;
            unawaited(mapDisplaySettings.saveShowChannelLanes(next));
          },
          firstPerson: firstPerson,
          onFirstPersonChanged: (next) {
            firstPerson.value = next;
            unawaited(mapDisplaySettings.saveFirstPerson(next));
          },
          highContrast: highContrastMap,
          onHighContrastChanged: (next) {
            highContrastMap.value = next;
            unawaited(mapDisplaySettings.saveHighContrast(next));
          },
          showFeatureReel: featureReel,
          onShowFeatureReelChanged: featureReel.set,
        ),
      ));
    }

    // 副次操作は、マップ上に並べると小型端末でオーバーフローするため、
    // 単一の「メニュー」からシートで開く。**アプリの導線はこれ1本である。**
    //
    // **中身は姿勢で組み替える。** 以前は1本のリストに、行き先・設定・
    // 道具・表示スイッチという性質の違う4種類が同居し、航行中は12項目の
    // うち4項目が「航行終了後に利用できます」で無効表示になっていた。
    // 決めるのは「その姿勢で操作できるのはどれか」であり、無効表示が
    // 消えるのはその結果である。
    //
    // 航行中は漕ぎながらチラ見して押せる6項目だけにし、見出しも出さない。
    // 出艇前・監視中は行き先が増えるので、平らに並べず塊へ分ける
    // (`MapMenuAction.section`)。塊の順番は固定なので覚えた位置はずれない。
    final pendingLogs = usePendingLogCount(phase);

    // メニューの項目の中身。ホームの機能の紹介の枠を押したときも、同じ
    // 項目を開く(行き先を2か所で作らない)。
    Map<MapMenuItemId, MapMenuAction> menuActions() {
      final isObserver = navigator.mode.value == NavMode.observer;
      // 何をどの順・どの見出しで出すかは `mapMenuLayout` が決める。
      // ここは id ごとに中身(名前・副題・押したときの処理)を作るだけ。
      final layout = mapMenuLayout(phase, showDeveloper: !kReleaseMode);
      final sectionOf = {for (final s in layout) s.id: s.section};
      return <MapMenuItemId, MapMenuAction>{
        // 先頭は無害な表示切替にする。艇上で誤って押しても地図の見え方が
        // 変わるだけで、危険区域の登録画面が開いたりはしない。
        // 塊には入れず、見出し無しで一番上に置く。
        MapMenuItemId.display: MapMenuAction(
          icon: Icons.layers_outlined,
          title: '表示',
          subtitle: '地図種別・航路の中央線・高コントラスト',
          onTap: openDisplayPanel,
        ),
        // 航行前のワークアウトの準備。航行中は地図右のボタンが入口。
        MapMenuItemId.workout: workoutPrepareMenuAction(context, workout,
            section: sectionOf[MapMenuItemId.workout]),
        MapMenuItemId.addHazard: MapMenuAction(
          icon: Icons.add_location_alt_outlined,
          title: '危険区域の追加・編集',
          // 同梱の危険区域の位置調整もここから行う(2026-11-05 利用者決定で、
          // 別の項目「同梱の危険区域の位置調整」をまとめた)。名前だけでは
          // 位置調整が入っていると分からないので、副題で示す。
          subtitle: '区域の追加・位置調整',
          section: sectionOf[MapMenuItemId.addHazard],
          onTap: () async {
            // 編集権限は全チームメンバー共通。航行中でも第一発見者がすぐ登録でき、
            // 背景の位置共有・警告処理は継続する。
            // ただしこの画面は地図に全画面で重なるため、航行中は警告バナーを
            // 画面上部へ引き継ぐ(音だけになる状態を作らない)。
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => AreaSettingScreen(
                  navigationWarnings: navigator.mode.value == NavMode.navigator
                      ? navigator.activeWarnings
                      : null,
                ),
              ),
            );
            await navigator.reloadDefaultObstacles();
          },
        ),
        // 名前を「警告の設定」へ揃えないのは、安全上の契約が違うため。
        // 航行中のシートは共有安全設定の保留版を持ち、「確認して反映」を
        // 押すまで足元の危険区域を変えない。監視中の設定画面にはこの
        // 仕組みがない。同名にすると同じものだと誤解させる。
        MapMenuItemId.warningSettings: MapMenuAction(
          icon: Icons.shield_outlined,
          title: isObserver ? '警告の設定' : '航行中の警告設定',
          // 副題は、名前だけでは中身が分からない項目にだけ付け、
          // 中身を短く並べる(2026-10-23 利用者決定)。名前で分かる項目
          // (チーム・練習記録・使い方など)には付けない。
          subtitle: isObserver ? '鳴り始め・区域の幅・対象' : '鳴り始め・区域の幅・対象・逆走の音',
          section: sectionOf[MapMenuItemId.warningSettings],
          onTap: () async {
            if (!isObserver) {
              await showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.55,
                ),
                builder: (_) => NavigationSafetySettingsSheet(
                  safetySettingsLabel: navigator.safetySettingsLabel.value,
                  usesSharedSafetySettings:
                      navigator.dangerZoneSettingsSource.value ==
                          DangerZoneSettingsSource.shared,
                  appliedSharedSafetyRevision:
                      navigator.appliedSharedSafetyRevision.value,
                  onApplyWarningLeadTimes:
                      navigator.applyWarningLeadTimesDuringNavigation,
                  onApplyObstacles: navigator.applyNavigationObstacleSettings,
                  reverseGuidanceAudioEnabled:
                      navigator.reverseGuidanceAudioEnabled.value,
                  onReverseGuidanceAudioEnabledChanged:
                      navigator.setReverseGuidanceAudioEnabled,
                  sakuragawaReverseGuidanceAudioEnabled:
                      navigator.sakuragawaReverseGuidanceAudioEnabled.value,
                  onSakuragawaReverseGuidanceAudioEnabledChanged:
                      navigator.setSakuragawaReverseGuidanceAudioEnabled,
                ),
              );
              return;
            }
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const DangerZoneSettingsScreen(),
              ),
            );
            await navigator.reloadDefaultObstacles();
            // 開発者トグルは設定画面の最下部で変更する。判定そのものを
            // 変更しない表示設定なので、戻ったときに復元すればよい。
            await reloadDeveloperSafetyShapeOverlay();
          },
        ),
        MapMenuItemId.team: MapMenuAction(
          icon: Icons.groups_outlined,
          title: 'チーム',
          section: sectionOf[MapMenuItemId.team],
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TeamScreen()),
            );
          },
        ),
        // 記録は読むだけなので、監視中でも開ける。航行中は艇の上で
        // 過去の記録を読む場面がないので出さない。
        MapMenuItemId.practiceRecords: MapMenuAction(
          icon: Icons.timeline_outlined,
          title: '練習記録',
          // 名前で分かるので説明は付けない。未送信のログがあるときだけ件数(状態)を出す。
          subtitle:
              pendingLogs.value > 0 ? '未送信のログ ${pendingLogs.value}件' : null,
          section: sectionOf[MapMenuItemId.practiceRecords],
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const RecordListScreen()),
            );
            // 送った・送信済みにした分を反映する。
            await pendingLogs.refresh();
          },
        ),
        // 自動回収したログを Web ページで見る(アプリ内のブラウザで開く)。
        MapMenuItemId.practiceReview: practiceReviewMenuAction(context,
            section: sectionOf[MapMenuItemId.practiceReview]),
        MapMenuItemId.practiceLog: MapMenuAction(
          icon: Icons.folder_zip_outlined,
          title: '監視ログ',
          // 航行後の「練習記録」とは別物なので、何の記録かだけ添える。
          subtitle: '監視中に記録した全艇の位置',
          section: sectionOf[MapMenuItemId.practiceLog],
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const PracticeLogListScreen(),
              ),
            );
            // 一覧で送信済み／未送信を切り替えた分を、練習記録の件数へ反映する。
            await pendingLogs.refresh();
          },
        ),
        // 地図の簡易操作に加え、メニューから説明も確認できる。
        MapMenuItemId.warningVolume: MapMenuAction(
          icon: Icons.volume_up_outlined,
          title: '警告音の音量',
          subtitle: 'いま ${(navigator.warningAudioVolume.value * 100).round()}%',
          section: sectionOf[MapMenuItemId.warningVolume],
          onTap: () => showWarningAudioVolumeSheet(
            context,
            volume: navigator.warningAudioVolume,
            onChanged: navigator.setWarningAudioVolume,
          ),
        ),
        // 端末とデータ・使い方は航行中でも開ける。航行を止めず、
        // 安全経路へは何も書き込まない。
        //
        // リリースでも見られるようにする。現地で「鳴らない」と言われたとき、
        // 何が落ちているのかを開発ビルド無しで確かめられる必要がある。
        MapMenuItemId.deviceStatus: MapMenuAction(
          icon: Icons.monitor_heart_outlined,
          title: '端末とデータ',
          subtitle: 'GPS・安全機能の状態・プライバシー',
          section: sectionOf[MapMenuItemId.deviceStatus],
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => buildDeviceStatusScreen()),
            );
          },
        ),
        MapMenuItemId.usageGuide: MapMenuAction(
          icon: Icons.help_outline,
          title: '使い方',
          section: sectionOf[MapMenuItemId.usageGuide],
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => UsageGuideScreen(
                  primaryWarningLeadSeconds:
                      navigator.primaryWarningLeadTimeSeconds.value,
                  advanceWarningLeadSeconds: navigator.warningTimeSeconds.value,
                ),
              ),
            );
          },
        ),
        // 読み物なので、漕ぎながら開く場面のない航行中には出さない。
        MapMenuItemId.aboutApp: MapMenuAction(
          icon: Icons.info_outline,
          title: AboutAppScreen.title,
          section: sectionOf[MapMenuItemId.aboutApp],
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AboutAppScreen()),
            );
          },
        ),
        MapMenuItemId.developerDetails: MapMenuAction(
          icon: Icons.article_outlined,
          title: '詳細（開発用）',
          subtitle: '緯度経度・処理時刻などの内部情報',
          section: sectionOf[MapMenuItemId.developerDetails],
          onTap: () {
            showInfo.value = !showInfo.value;
          },
        ),
      };
    }

    void openMapMenu() {
      final layout = mapMenuLayout(phase, showDeveloper: !kReleaseMode);
      final items = menuActions();
      final actions = [for (final s in layout) items[s.id]!];
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        // 先頭のタイル(練習記録・チーム・使い方)は下の一覧と同じ行き先を
        // 2回出していたので廃止した(2026-10-23)。
        builder: (_) => MapMenuSheet(actions: actions),
      );
    }

    // ##########################
    // 初期位置の取得
    // Firebaseの匿名認証とチーム所属は入口で復元済み。ここでは新しい
    // 匿名UIDを作らず、認証が失われた場合は招待コード再参加へ戻す。
    // ##########################
    useEffect(() {
      var cancelled = false;
      unawaited(Future<void>(() async {
        if (cancelled) return;
        loading.value = true;
        initError.value = null;
        try {
          // 起動直後にOS権限を要求しない。拒否中でも記録、
          // プライバシー、設定に入れるよう、桜川中心を初期表示する。
          navMap.setMapType(MapType.normal);
          final serviceEnabled = await Geolocator.isLocationServiceEnabled();
          if (cancelled) return;
          final currentPermission = await Geolocator.checkPermission();
          if (cancelled) return;
          final granted = serviceEnabled &&
              (currentPermission == LocationPermission.whileInUse ||
                  currentPermission == LocationPermission.always);
          locationPermissionGranted.value = granted;
          if (granted) {
            final currentPosition =
                await navigator.getCurrentPosition(locationAccuracy);
            if (cancelled) return;
            initLatLng.value =
                LatLng(currentPosition.latitude, currentPosition.longitude);
          } else {
            initLatLng.value = _sakuragawaFallbackCenter;
          }
        } catch (e) {
          if (cancelled) return;
          // 現在地の一時的な取得失敗でアプリ全体をブロックしない。
          initLatLng.value = _sakuragawaFallbackCenter;
          initError.value = null;
        } finally {
          if (!cancelled) loading.value = false;
        }
      }));
      return () {
        cancelled = true;
      };
    }, [initAttempt.value]);

    // 初めて使う端末にだけ、待機中に案内を1回出す(表示だけ。不変条件5)。
    useFirstRunGuide(
      context,
      ready: !loading.value && phase == HomePhase.ashore,
      primaryWarningLeadSeconds: navigator.primaryWarningLeadTimeSeconds.value,
      advanceWarningLeadSeconds: navigator.warningTimeSeconds.value,
    );

    // 練習・監視を終えたら、出艇前の地図に「今日の記録」シートを出す(R1)。
    // 航行中・監視中には出さない。表示の失敗は地図を止めない。
    useSessionEndPrompt(
      context,
      ready: !loading.value && phase == HomePhase.ashore,
    );

    // 地図の見え方設定を復元する。失敗しても既定(通常表示)で続行する。
    useEffect(() {
      var disposed = false;
      unawaited(mapDisplaySettings.loadFirstPerson().then((enabled) {
        if (!disposed) firstPerson.value = enabled;
      }));
      unawaited(mapDisplaySettings.loadHighContrast().then((enabled) {
        if (disposed) return;
        highContrastMap.value = enabled;
      }));
      unawaited(
          mapDisplaySettings.loadDeveloperSafetyShapeOverlay().then((enabled) {
        if (disposed) return;
        showDeveloperSafetyShapeOverlay.value = enabled;
      }));
      unawaited(mapDisplaySettings.loadShowChannelLanes().then((enabled) {
        if (disposed) return;
        showChannelLanes.value = enabled;
      }));
      return () => disposed = true;
    }, const []);

    // 航路の中心線を起動時に1回だけ読む。表示専用なので、読めなければ
    // 中央線を描かないだけで、航行も警告も従来どおり動く(原則1)。
    useEffect(() {
      var disposed = false;
      unawaited(
          PresetObstacleService().loadChannelCenterlines().then((centerlines) {
        if (disposed) return;
        channelCenterlines.value = centerlines;
      }).catchError((Object error) {
        if (kDebugMode) debugPrint('Channel centerline not displayed: $error');
      }));
      return () => disposed = true;
    }, const []);

    // 桟橋エリア・港の中の輪郭(破線)。**表示専用**で、音を控えめにする判断は
    // use_navigator 側が同じプロファイルを読んで独立に行う(area_outline_lines.dart)。
    final areaOutlineLines = useAreaOutlineLines(
      isSatellite: navMap.mapType.value == MapType.hybrid,
    );

    // ##########################
    // 航路の中央線を描く
    // ##########################
    // **描くのは中央線1本だけで、レーンの外側の辺は描かない。**
    // 漕手が知りたいのは「中央線のどちら側か」の1点で、外側の辺は岸の
    // 危険区域と重なる冗長な線だった。廃止の経緯は map_layer_spec.dart。
    //
    // 中心線は予測(`ChannelPathPredictor`)が使うものと同じ線を描く。
    // 別の線を「中央線」として見せると、地図と警告が食い違う。
    useEffect(() {
      if (!showChannelLanes.value) {
        if (channelDividerLines.value.isNotEmpty) {
          channelDividerLines.value = {};
        }
        return null;
      }
      final isSatellite = navMap.mapType.value == MapType.hybrid;
      final style = channelDividerStyleFor(isSatellite: isSatellite);
      final pattern = <PatternItem>[
        PatternItem.dash(style.dashLengthPixels.toDouble()),
        PatternItem.gap(style.gapLengthPixels.toDouble()),
      ];
      final nextLines = <Polyline>{};
      for (final entry in channelCenterlines.value.entries) {
        final points = entry.value.vertices;
        if (points.length < 2) continue;
        // 縁取りと芯の2本で1本の線にする。縁取りにも同じ破線を使う
        // (連続にすると、破線ではなく暗い実線の上の白い破線に見える)。
        nextLines.add(Polyline(
          polylineId: PolylineId('channel_divider_casing_${entry.key}'),
          points: points,
          color: style.casingColor,
          width: style.casingWidth,
          patterns: pattern,
          zIndex: channelDividerZIndex,
          consumeTapEvents: false,
        ));
        nextLines.add(Polyline(
          polylineId: PolylineId('channel_divider_core_${entry.key}'),
          points: points,
          color: style.coreColor,
          width: style.coreWidth,
          patterns: pattern,
          zIndex: channelDividerZIndex,
          consumeTapEvents: false,
        ));
      }
      channelDividerLines.value = nextLines;
      return null;
    }, [
      channelCenterlines.value,
      showChannelLanes.value,
      navMap.mapType.value,
    ]);

    // 起動時は音を鳴らさず、対象別の警告音の準備状態だけ自動確認する。
    // 問題があっても画面に警告を出すだけで、航行開始は妨げない。
    useEffect(() {
      unawaited(Future<void>(() async {
        await navigator.checkAudio();
      }).catchError((Object error) {
        if (kDebugMode) debugPrint('Boat marker render failed: $error');
      }));
      return null;
    }, []);

    // 監視中の地図操作で追跡を解除していても、航行開始時は必ず
    // ローイング用の後ろ向き追跡へ戻す。
    useEffect(() {
      if (navigator.mode.value == NavMode.navigator) {
        cancelGestureAutoRecenter();
        tracking.setMode(TrackingMode.track);
      }
      return null;
    }, [navigator.mode.value]);

    // 臨時危険区域の受信障害は「今そうなっている状態」であって出来事ではない。
    // 5秒で消えるトーストに載せると、見逃したあとは能力が落ちたまま
    // 気づけない。計器カードの能力低下バッジ(常設)が同じ内容を
    // 持ち続けるため、ここでは重ねて通知しない。
    //
    // 連続音の警告が出た瞬間だけ強い触覚を返す。風・イヤホン無し・エルゴ音で
    // 音が届かないときの冗長経路。同じ警告が続く間は繰り返さない。
    useEffect(() {
      final imminentKeys = navigator.activeWarnings.value
          .where((warning) => warning.urgency == WarningDisplayUrgency.imminent)
          .map((warning) => warning.key)
          .toSet();
      final isNew =
          imminentKeys.difference(announcedImminentWarnings.value).isNotEmpty;
      announcedImminentWarnings.value = imminentKeys;
      if (isNew) TactileFeedback.alert();
      return null;
    }, [navigator.activeWarnings.value]);

    // 共有校正の受信障害も航行を止めず、最後に検証できた範囲を使い続ける。
    // 同じ障害が継続している間は通知を繰り返さない。
    useEffect(() {
      final unavailable =
          navigator.isSharedSafetyCalibrationSyncUnavailable.value;
      final newlyUnavailable =
          unavailable && !previousSharedCalibrationFailure.value;
      previousSharedCalibrationFailure.value = unavailable;
      if (newlyUnavailable) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('チーム安全設定を更新できません。直前の設定で航行を続けます。'),
            duration: Duration(seconds: 5),
            behavior: SnackBarBehavior.floating,
          ));
        });
      }
      return null;
    }, [navigator.isSharedSafetyCalibrationSyncUnavailable.value]);

    // 自艇の低電池は安全機能を止めず、閾値を下回った時に一度だけ
    // 小さく知らせる。25%まで回復するか航行終了で通知ラッチを戻す。
    useEffect(() {
      final level = navigator.batteryLevel.value;
      if (navigator.mode.value != NavMode.navigator) {
        lowBatteryNotificationShown.value = false;
        return null;
      }
      if (level == null) return null;
      if (level >= lowBatteryWarningResetPercent) {
        lowBatteryNotificationShown.value = false;
        return null;
      }
      if (level <= lowBatteryWarningPercent &&
          !lowBatteryNotificationShown.value) {
        lowBatteryNotificationShown.value = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('電池残量 $level%'),
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
          ));
        });
      }
      return null;
    }, [navigator.mode.value, navigator.batteryLevel.value]);

    // 監視異常の提示は「地図上の件数の印(ObserverStatusIcon)+ 艇一覧」で行う。
    // ここが受け持つのは音だけで、既定では一度も鳴らない。
    //
    // 以前は新規異常のたびに `playCoachAnomalyAlert()`(= 他艇衝突と同じ
    // add_warning.mp3)と赤い danger SnackBar を出し、`anomalyReannounceSec`
    // 間隔で鳴らし直していた。実機テストで利用者から
    // 「監視は画面で見られれば十分。音はトランシーバーアプリと干渉し、
    // 近隣住民にも迷惑」「細かいエラーを大きく伝えすぎ」との指摘を受け、
    // DESIGN_PRINCIPLES 原則2(使い方は使い手が決める)に従って既定を無音にした。
    //
    // トレードオフ: 監視者が画面から目を離している間、沈・電池切れへの
    // 気づきが音では得られない。運用でそこを拾いたい場合は
    // `coachAudibleAnomalyKindNames` に種類を足すと、この経路が復活する。
    // 異常の**表示**は常に出しており、情報は減らしていない(原則1)。
    useEffect(() {
      final watching = navigator.mode.value == NavMode.observer &&
          navigator.isWatching.value;
      // 音を鳴らす対象が無ければ再通知ラッチも持たない。次に対象が現れた
      // ときは「新規」として扱われ、設定を有効にした運用でも正しく鳴る。
      final audible = watching
          ? coachWatch.anomalies.value
              .where((anomaly) => isAudibleCoachAnomalyKind(anomaly.kind))
              .toList()
          : const <BoatAnomaly>[];
      if (audible.isEmpty) {
        announcedCoachAnomalies.value = <String, DateTime>{};
        return null;
      }
      final now = DateTime.now();
      const reannounceInterval = Duration(seconds: anomalyReannounceSec);
      final announceTargets = audible.where((anomaly) {
        final lastAnnouncedAt = announcedCoachAnomalies.value[anomaly.key];
        return lastAnnouncedAt == null ||
            now.difference(lastAnnouncedAt) >= reannounceInterval;
      }).toList();
      announcedCoachAnomalies.value = {
        for (final anomaly in audible)
          anomaly.key: announceTargets.contains(anomaly)
              ? now
              : (announcedCoachAnomalies.value[anomaly.key] ?? now),
      };
      if (announceTargets.isNotEmpty) {
        unawaited(navigator.playCoachAnomalyAlert());
      }
      return null;
    }, [
      navigator.mode.value,
      navigator.isWatching.value,
      coachWatch.anomalies.value,
    ]);

    // ##########################
    // 自艇および他艇を描画
    // ##########################
    useEffect(() {
      if (!navMap.isReady.value) return;
      final evalService = CollisionRiskEvaluatorService();
      Future(() async {
        final markerSpecs = <BoatMarkerRenderSpec>[];
        // 自艇のマーカーを作成
        final myBoat = navigator.myBoat.value;
        if (myBoat != null) {
          final travelBearing = normalizeBearing(myBoat.heading);
          markerSpecs.add(BoatMarkerRenderSpec(
            markerId: myBoat.boatId,
            type: MarkerType.myBoat,
            firstPerson: inFirstPerson,
            boatType: myBoat.boatType,
            lat: myBoat.lat,
            lng: myBoat.lng,
            heading: travelBearing,
            title: '自艇',
            // 吹き出しは値だけ。名前・艇種は札とタイトルが既に示す。
            snippet: "${livePaceLabel(myBoat.speed)} ・ "
                "${myBoat.heading.toStringAsFixed(0)}°",
          ));
        }
        // 他艇は新しい受信値が届いた時だけ描画位置を更新する。
        // 1Hzの安全判定では従来どおり現在時刻まで外挿するが、表示だけの
        // 補間で全艇マーカーを毎秒再生成しないことで電池消費を抑える。
        final otherBoats = navigator.otherBoats.value;
        for (final boat in otherBoats) {
          final age = coachBoatUpdateAge(boat, watchedAt).inMilliseconds / 1000;
          final pace = coachWatchEnabled
              ? coachPace(boat, age)
              : livePaceLabel(boat.speed);
          markerSpecs.add(BoatMarkerRenderSpec(
            markerId: boat.boatId,
            type: MarkerType.otherBoat,
            boatType: boat.boatType,
            lat: boat.lat,
            lng: boat.lng,
            heading: boat.heading,
            title: boat.label,
            snippet: "$pace ・ "
                "${boat.heading.toStringAsFixed(0)}°"
                "${boat.battery != null ? ' ・ 電池 ${boat.battery}%' : ''}",
            // 他艇は受信鮮度で既に絞られている。航行中だけ名称を隠すと、
            // 警告対象が誰かを確認できないため、表示対象はすべてラベルを出す。
            nameLabel: boat.label,
            metricsLabel: coachWatchEnabled ? coachMetrics(boat, age) : null,
            // 監視モードだけ航跡と同じ識別色にする。航行中は色分けしない
            // (`BoatPalette.otherBoat` の説明を参照)。
            color: coachWatch.boatColors.value[boat.boatId],
            warningLabel: observerWarnings.mapLabelFor(boat.boatId), // 監視中だけ
          ));
        }
        final rendered = await navMap.renderBoatMarkers(markerSpecs);
        // より新しいGPS更新の描画が始まっていたら、古い位置へ
        // カメラを戻さず、その新しい処理に追跡を任せる。
        if (!rendered) return;
        // ナビゲーションモードかつトラッキングモードなら自艇を追跡
        if (myBoat != null && tracking.mode.value == TrackingMode.track) {
          // 艇の矢印と実際の進行方向を画面下に固定する。
          await focusP14y(
            myBoat.lat,
            myBoat.lng,
            rowingMapBearing(myBoat.heading),
          );
        }
      });

      // ###########################
      // 船舶領域を可視化
      // ###########################
      // 全艇の船舶領域を取得
      final myBoat = navigator.myBoat.value;
      final allBoats = [
        if (myBoat != null) myBoat,
        ...navigator.otherBoats.value
      ];
      final nextRenderSnapshot = ShipDomainRenderSnapshot(
        renderedAt: DateTime.now(),
        warningTimeSeconds: navigator.warningTimeSeconds.value,
        boats: allBoats.map(BoatRenderSnapshot.fromBoat),
      );
      if (!shouldRefreshShipDomains(
        previous: shipDomainRenderSnapshot.value,
        next: nextRenderSnapshot,
      )) {
        return null;
      }
      final shapes = buildPredictionShapes(
        boats: allBoats,
        myBoatId: myBoat?.boatId,
        evalService: evalService,
        warningTimeSeconds: navigator.warningTimeSeconds.value,
        night: useNightMap,
      );
      shipDomains.value = shapes.polygons;
      stoppingDistanceLines.value = shapes.polylines;
      shipDomainRenderSnapshot.value = nextRenderSnapshot;
      return null;
    }, [
      navigator.myBoat.value,
      navigator.otherBoats.value,
      coachWatchEnabled,
      coachWatch.boatStatuses.value, // 観察者モードでも定期的に再描画する
      coachWatch.boatColors.value, // 識別色が決まったら艇印を描き直す
      observerWarnings.active.value, // 漕手に鳴った警告の札
      tracking.mode.value,
      navMap.isReady.value,
      navigator.warningTimeSeconds.value,
      inFirstPerson,
      useNightMap,
    ]);

    // ##########################
    // 開発用: 実際の安全判定形状を別レイヤーへ描画
    // ##########################
    useEffect(() {
      final myBoat = navigator.myBoat.value;
      if (!showDeveloperSafetyShapeOverlay.value ||
          !navMap.isReady.value ||
          myBoat == null) {
        if (developerSafetyShapeOverlay.value.isNotEmpty) {
          developerSafetyShapeOverlay.value = {};
        }
        return null;
      }
      developerSafetyShapeOverlay.value = safetyShapeOverlayService.build(
        boat: myBoat,
        obstacles: navigator.obstacles.value,
        warningTimeSeconds: navigator.warningTimeSeconds.value,
        // 判定器と同じ中心線を使う。中心線が無ければサービス側は従来と
        // 同じ直線予測へ縮退するため、表示だけ別の予測をしない。
        centerline: navigator.channelCenterline.value,
      );
      return null;
    }, [
      showDeveloperSafetyShapeOverlay.value,
      navMap.isReady.value,
      navigator.myBoat.value,
      navigator.obstacles.value,
      navigator.warningTimeSeconds.value,
      navigator.channelCenterline.value,
    ]);

    // ##########################
    // 障害物を描画
    // ##########################
    // 種類ごとに色と濃さを変える。すべて同じ赤で塗ると、release で約310枚に
    // なる岸の長方形が川の両側を一様に埋め、本当に避けたい流木や中州が
    // その中へ紛れる。バナーと同じ HazardPalette を参照し、
    // 「バナーは流木と言っているのに地図では岸と同じ色」を起こさない。
    // テーマ色は build で読む。useEffect の本体は初回 build の途中で走り、
    // そこで Theme.of を呼ぶと flutter_hooks の assert で落ちる(debug のみ)。
    final hazardThemeColors = context.colors;
    useEffect(() {
      final newObstacles = <Polygon>{};
      for (final obstacle in navigator.obstacles.value) {
        if (!obstacle.isVisibleOnNavigationMap) continue;
        final points = obstacle.points
            .map((point) => LatLng(point.latitude, point.longitude))
            .toList();
        final category = obstacle.kind.name;
        newObstacles.add(Polygon(
          polygonId: PolygonId(obstacle.id),
          points: points,
          // 塗りが薄い区域ほど輪郭線で形を伝える。色だけに頼らない。
          strokeWidth: HazardPalette.strokeWidthOf(category),
          strokeColor: useNightMap
              ? HazardPalette.nightStrokeColorOf(category)
              : HazardPalette.strokeColorFrom(hazardThemeColors, category),
          fillColor: useNightMap
              ? HazardPalette.nightFillColorOf(
                  category,
                  isTemporary: obstacle.isTemporary,
                )
              : HazardPalette.fillColorFrom(
                  hazardThemeColors,
                  category,
                  isTemporary: obstacle.isTemporary,
                ),
          // 実在する危険は、航路の帯と監視の航跡より必ず上に出す。
          zIndex: hazardPolygonZIndex,
        ));
      }
      obstacles.value = newObstacles;
      return null;
    }, [
      navigator.obstacles.value,
      navigator.warningTimeSeconds.value,
      useNightMap,
      hazardThemeColors,
    ]);

    // ##########################
    // Polygonsの統合
    // ##########################
    useEffect(() {
      // 重なり順は zIndex が決めるが、集合へ入れる順序も意味の順に揃えて
      // おく(実在する危険 → 予測 → 開発用)。
      final newPolygons = {
        ...shipDomains.value,
        ...obstacles.value,
        // この集合は開発者トグルがONのときだけ非空。通常地図の描画形状を
        // 安全判定用のGPS帯・低速時拡張へ置き換えない。
        ...developerSafetyShapeOverlay.value,
      };
      navMap.setPolygons(newPolygons);
      return null;
    }, [
      shipDomains.value,
      obstacles.value,
      developerSafetyShapeOverlay.value,
    ]);

    // ##########################
    // ポリラインの統合(中央線 + 航跡 + 停止距離ライン)
    // ##########################
    // 地図のポリラインは1つの集合しか持てない。中央線・航跡・停止距離ラインを
    // 別々に setPolylines すると、片方を設定した瞬間にもう片方が消える。
    useEffect(() {
      navMap.setPolylines({
        ...course.lines,
        // 越えない取り決めの線。実在する危険と航跡より下に敷く。
        ...channelDividerLines.value,
        // 場所の宣言(危険ではない)。中央線のすぐ上、危険区域より下。
        ...areaOutlineLines,
        // 過去に通った線。危険区域より下に敷く。
        if (navigator.mode.value == NavMode.observer)
          for (final trail in coachWatch.trailPolylines.value)
            trail.copyWith(zIndexParam: coachTrailZIndex),
        // これから通る予測。危険区域の上に線だけ乗せる。
        ...stoppingDistanceLines.value,
      });
      return null;
    }, [
      course.lines,
      channelDividerLines.value,
      areaOutlineLines,
      coachWatch.trailPolylines.value,
      stoppingDistanceLines.value,
      navigator.mode.value,
    ]);

    // AppBarが無いので、ステータスバー(時刻・電池)の文字色を自分で決める。
    // 放っておくと端末のテーマに従い、ダークモードでは明るい地図の上に白い
    // 文字が乗って読めなくなる。地図は通常・高コントラストなら明るく、
    // 航空写真なら暗い。地図を出していない読込・エラー表示はテーマに従う。
    final showsMap = !loading.value && initError.value == null;
    // 航行中の夜の地図は暗いので明るい文字。
    final statusBarStyle = showsMap
        ? (navMap.mapType.value == MapType.normal &&
                (!useNightMap || inFirstPerson)
            ? SystemUiOverlayStyle.dark
            : SystemUiOverlayStyle.light)
        : (Theme.of(context).brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: statusBarStyle,
      child: Scaffold(
        // 水上では地図が1pxでも広い方がよいためAppBarは置かず、マップを全画面に使う
        body: loading.value
            ? const AppLoadingView(message: '位置情報を取得しています…')
            : initError.value != null
                ? AppErrorView(
                    icon: Icons.location_off,
                    title: '起動を完了できませんでした',
                    message: initError.value!,
                    primaryLabel: '再試行',
                    onPrimary: () => initAttempt.value += 1,
                    secondaryLabel: '端末の設定を開く',
                    onSecondary: () async {
                      await Geolocator.openAppSettings();
                    },
                  )
                : Stack(alignment: Alignment.center, children: <Widget>[
                    // ################ マップ ################
                    // 自艇を画面上端から selfY の
                    // 位置へ置くためのパディングを、実際の地図の高さから
                    // 計算する。LayoutBuilder は制約をそのまま子へ渡すため、
                    // 地図の大きさは従来と変わらない。
                    LayoutBuilder(builder: (context, mapConstraints) {
                      return GoogleMap(
                        // 通常時も許可済みならOS標準の現在地アイコンを表示する。
                        // 航行中の安全判定・位置共有とは別の地図表示専用レイヤーである。
                        // 航行中はOS標準の現在地(生GPS)を出さない。Kalman推定で
                        // 描く自艇マーカーと数m ずれた青丸が並ぶと、どちらが自分の
                        // 位置なのか判断できなくなる。監視中は自艇マーカーが
                        // 無いので、こちらだけ表示する。
                        myLocationEnabled: locationPermissionGranted.value &&
                            navigator.mode.value != NavMode.navigator,
                        myLocationButtonEnabled: false,
                        initialCameraPosition: CameraPosition(
                          target: initLatLng.value!,
                          zoom: initialMapZoomLevel,
                        ),
                        mapType: navMap.mapType.value,
                        // 航空写真ではスタイルが無視されるため、通常地図のときだけ
                        // 適用する。適用に失敗しても通常表示のまま航行は続く。
                        style: useNightMap
                            ? (inFirstPerson
                                ? firstPersonMapStyle
                                : navigationNightMapStyle)
                            : highContrastMap.value &&
                                    navMap.mapType.value == MapType.normal
                                ? highContrastMapStyle
                                : null,
                        onMapCreated: (GoogleMapController controller) async {
                          navMap.setController(controller);
                        },
                        onCameraMove: inFirstPerson
                            ? (view) => lastTiltedView.value = view
                            : null,
                        onCameraMoveStarted: () {
                          // プログラムによる操作以外はジェスチャーとして扱う。
                          // ボタンでの明示解除は、ジェスチャーで上書きしない。
                          if (!tracking.progFlag.value) {
                            cancelGestureAutoRecenter();
                            if (tracking.mode.value !=
                                TrackingMode.untrackedByUser) {
                              tracking.setMode(TrackingMode.untrackedByGesture);
                            }
                          }
                        },
                        onCameraIdle: () {
                          // カメラ更新完了までフラグを維持する。開始直後に解除すると
                          // 同じアニメーションのコールバックで追跡が外れる端末がある。
                          final wasProgrammatic = tracking.progFlag.value;
                          tracking.setProgFlag(false);
                          if (!wasProgrammatic) scheduleGestureAutoRecenter();
                        },
                        markers: navMap.markers.value,
                        polygons: navMap.polygons.value,
                        polylines: navMap.polylines.value,
                        // 航行中は自艇を画面の上から
                        // selfY の位置へ置く。
                        // カメラのターゲットは、上パディング P で画面
                        // Y=(P+H)/2、下パディング Q で Y=(H-Q)/2 に来る。
                        // 比率が 0.5 より上(小さい)なら下パディングを使う。
                        //
                        // 監視中・待機中は入れない。監視者は艇を俯瞰したいので、
                        // 中心をずらす理由がない。
                        //
                        // どの状態でも、上下に同じだけステータスバーの高さを足す。
                        // 地図のコンパスはパディングの内側の右上に出るため、
                        // 足さないと時刻・電池の表示に重なる。上下同量なので
                        // カメラのターゲット位置 (P+H-Q)/2 は変わらない。
                        padding: (navigator.mode.value == NavMode.navigator
                                ? _selfBoatCameraPadding(
                                    mapConstraints.maxHeight, selfY)
                                : EdgeInsets.zero) +
                            EdgeInsets.only(
                                left:
                                    mapConstraints.maxWidth * (selfX * 2 - 1)) +
                            EdgeInsets.symmetric(
                              vertical: MediaQuery.paddingOf(context).top,
                            ),
                      );
                    }),
                    if (inFirstPerson)
                      Positioned.fill(
                        child: FirstPersonOverlay(
                          status: course.guidance?.status,
                          correctionDegrees: course.guidance?.correctionDegrees,
                          paused: course.paused,
                          selfX: selfX,
                        ),
                      ),
                    // 警告: 衝突の音が鳴っている間、その方角の画面の縁を赤く点滅させる。
                    // 大きな警告バナーは出さない(警告は音で聞かせる。2026-09-26)。
                    if (navigator.mode.value == NavMode.navigator)
                      Positioned.fill(
                        child: EdgeAlertOverlay(
                          selfX: selfX,
                          selfY: selfY,
                          alert: edgeAlertFor(
                            directive: navigator.audioDirective.value,
                            warnings: navigator.activeWarnings.value,
                            ashore: navigator.isAshore.value,
                          ),
                        ),
                      ),
                    // ################ マップ上のオーバーレイ ################
                    SafeArea(
                      child:
                          LayoutBuilder(builder: (context, overlayConstraints) {
                        final isLandscape = overlayConstraints.maxWidth >
                            overlayConstraints.maxHeight;
                        // 縦向きは上部40%以内。横向きは画面高さ自体が小さく、
                        // 30%だと計器カードの下端(距離・経過時間)が切れて
                        // しまうため広く取る。横向きのカードは幅が
                        // 380px以内なので、高さを許しても地図は右側に残る。
                        final topOverlayBudget = overlayConstraints.maxHeight *
                            (isLandscape ? 0.72 : 0.4);
                        // 航行中は、注意表示(陸上・逆走の静音・音声の不具合・
                        // GPSなどの能力低下)を計器の**下**に出す。計器の上に
                        // 積むと、出たり消えたりするたびに計器が上下して
                        // 読みにくい(2026-10-23 利用者)。計器の位置は固定し、
                        // 注意表示は地図の側へ伸びる。監視中は従来どおり上。
                        final noticesBelowInstruments =
                            navigator.mode.value == NavMode.navigator;
                        final practiceLogError =
                            practiceLogRecording.error.value;
                        final notices = <Widget>[
                          if (navigator.mode.value == NavMode.observer &&
                              practiceLogError != null)
                            PracticeLogFailureNotice(message: practiceLogError),
                          // 陸上と判定して警告音を止めている間は、
                          // その事実を必ず画面へ出す。黙って音を
                          // 止めると「鳴らないアプリ」と区別できない。
                          // 判定を誤っていると感じたら、ここから
                          // すぐ音へ戻せる。
                          if (navigator.mode.value == NavMode.navigator &&
                              navigator.isAshore.value)
                            AshoreNotice(
                              onRestoreAudio: navigator.overrideAshoreToWater,
                            ),
                          // 逆走だけを静音にした状態は、設定シートを閉じても
                          // 消さない。音以外の安全経路は継続していることを
                          // 誤解させず、次の出艇には持ち越さない。
                          if (navigator.mode.value == NavMode.navigator &&
                              !navigator.reverseGuidanceAudioEnabled.value)
                            const ReverseGuidanceAudioNotice(),
                          if (navigator.audioError.value != null)
                            Container(
                              width: double.infinity,
                              color: context.colors.danger,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                              child: Row(
                                children: [
                                  const Icon(Icons.volume_off,
                                      color: Colors.white),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      navigator.audioError.value!,
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          // 能力低下は計器カードの下に絵+短い語で(大きな
                          // 警告バナーを外したので、ここで必ず見せる)。
                          if (navigator.mode.value == NavMode.navigator)
                            NavCapabilityBadges(
                              warnings: navigator.activeWarnings.value,
                              backgroundUnconfirmed:
                                  navigator.backgroundUnconfirmed?.value ??
                                      false,
                              gpsQuality: navigator.gpsQuality.value,
                              gpsAccuracyMeters:
                                  navigator.myBoat.value?.accuracy,
                            ),
                        ];
                        return Stack(
                            alignment: Alignment.center,
                            children: <Widget>[
                              // ################ 艇情報カード(画面上部のみ) ################
                              Align(
                                alignment: isLandscape ||
                                        navigator.mode.value ==
                                            NavMode.navigator
                                    ? Alignment.topLeft
                                    : Alignment.topCenter,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: isLandscape ||
                                          navigator.mode.value ==
                                              NavMode.navigator
                                      ? CrossAxisAlignment.start
                                      : CrossAxisAlignment.center,
                                  children: [
                                    // いまが出艇前であることを示す。
                                    //
                                    // **監視中も出さない(2026-10-23)。** 監視中で
                                    // あることは、下の「監視終了」と右の「艇一覧」
                                    // 「全艇」ボタンが既に示している。
                                    //
                                    // **航行中は出さない。** 航行中は計器カード・
                                    // 警告バナーが同じ上部に
                                    // 積み上がり、水面を削る側の影響が大きい。
                                    // しかも航行中であることは、経過時間が
                                    // 進んでいることと「航行終了」ボタンが
                                    // 出ていることで既に分かる。
                                    if (phase == HomePhase.ashore)
                                      NavPhaseChip(phase: phase),
                                    // 監視者が即時に読むべき逆走・対向接近だけを
                                    // 地図上部に最大2本で表示する。既存衝突警報や
                                    // 音声経路には接続しない。
                                    if (navigator.mode.value ==
                                        NavMode.observer)
                                      ObserverPriorityBanner(
                                        snapshot:
                                            coachWatch.trafficSnapshot.value,
                                        onTapReverse: () {
                                          showBoatList.value = true;
                                          final boats = coachWatch
                                              .trafficSnapshot
                                              .value
                                              .reverseBoats;
                                          if (boats.isNotEmpty) {
                                            unawaited(focusOnWatchedBoat(
                                                boats.first.boatId));
                                          }
                                        },
                                        onTapApproaching: () {
                                          showBoatList.value = true;
                                          final groups = coachWatch
                                              .trafficSnapshot.value.groups;
                                          if (groups.isNotEmpty &&
                                              groups.first.boatIds.isNotEmpty) {
                                            unawaited(focusOnWatchedBoat(
                                                groups.first.boatIds.first));
                                          }
                                        },
                                      ),
                                    // 機能不全・停止・更新途絶は青いアイコンだけに
                                    // 退避し、タップ後の艇一覧で内容を確認する。
                                    if (navigator.mode.value ==
                                        NavMode.observer)
                                      ObserverStatusIcon(
                                        anomalies: coachWatch.anomalies.value,
                                        onTap: () => showBoatList.value = true,
                                      ),
                                    // 航行中の注意表示は計器の下へ出す(下の
                                    // `noticesBelowInstruments`)。上に積むと、
                                    // 出たり消えたりするたびに計器が上下する。
                                    if (!noticesBelowInstruments) ...notices,
                                    // 機能の紹介は上部に置く。下半分は航行
                                    // スタート・前回の設定・右下のボタンで
                                    // 混み合うため(2026-12-04 利用者)。
                                    if (!navigator.isTransitioning.value &&
                                        phase == HomePhase.ashore &&
                                        featureReel.value)
                                      FeatureReel(
                                        onOpenMenuItem: (id) =>
                                            menuActions()[id]?.onTap(),
                                      ),
                                    // 縦向きは上部40%以内、横向きは左上の小型カードにする。
                                    // 警告バナーはカードに含めず、独立した細い表示を保つ。
                                    if (navigator.mode.value ==
                                        NavMode.navigator)
                                      ConstrainedBox(
                                        constraints: BoxConstraints(
                                            maxWidth: landscapeView
                                                ? overlayConstraints.maxWidth *
                                                    .40
                                                : double.infinity,
                                            maxHeight: topOverlayBudget),
                                        child: SingleChildScrollView(
                                          child: NavigationStatusPanel(
                                            paceSeconds: livePaceSeconds(
                                                navigator.myBoat.value?.speed),
                                            distanceMeters: navigator
                                                .totalDistance.value
                                                .round(),
                                            sessionStartedAt: navigator
                                                .sessionStartedAt.value,
                                            spm: navigator.spm.value,
                                            spmMeasurementEnabled: navigator
                                                    .config
                                                    .value
                                                    ?.strokeRateEnabled ??
                                                false,
                                            compact: isLandscape,
                                            portraitCompact: !isLandscape,
                                            lowerValues: lap.values,
                                            lowerLeftIndex: lap.leftIndex,
                                            lowerRightIndex: lap.rightIndex,
                                            onLowerLeftChanged:
                                                lap.setLeftIndex,
                                            onLowerRightChanged:
                                                lap.setRightIndex,
                                            onLowerReset: lap.reset,
                                            onLowerUndo: lap.undoReset,
                                            // 準備したメニューは待機として
                                            // 出し、▶ で始められるようにする。
                                            workoutPlan: workout.plan ??
                                                workout.prepared,
                                            workoutStatus: workout.status,
                                            onWorkoutStart: workout.startNow,
                                            onWorkoutStop: workout.stop,
                                            onWorkoutUndoStop: workout.undoStop,
                                            onWorkoutDismiss: workout.dismiss,
                                          ),
                                        ),
                                      ),
                                    if (noticesBelowInstruments) ...notices,
                                    // コーチモードの艇一覧パネル(同じく上部40%以内で内部スクロール)
                                    if (navigator.mode.value ==
                                            NavMode.observer &&
                                        showBoatList.value)
                                      ConstrainedBox(
                                        constraints: BoxConstraints(
                                            maxHeight: topOverlayBudget),
                                        child: SingleChildScrollView(
                                          child: SizedBox(
                                            width: double.infinity,
                                            child: BoatListPanel(
                                              statuses: watchedBoats,
                                              boatColors:
                                                  coachWatch.boatColors.value,
                                              observerWarnings:
                                                  observerWarnings,
                                              backgroundAlerts: observerSession
                                                  .backgroundAlerts,
                                              onTapBoat: (boatId) => unawaited(
                                                focusOnWatchedBoat(boatId),
                                              ),
                                              // シートを閉じれば購読も止まる。
                                              // 開いている1隻ぶんしか受信しない。
                                              onShowStrokeTrace:
                                                  (boatId, displayName) {
                                                unawaited(
                                                  showModalBottomSheet<void>(
                                                    context: context,
                                                    isScrollControlled: true,
                                                    backgroundColor:
                                                        context.colors.card,
                                                    shape:
                                                        const RoundedRectangleBorder(
                                                      borderRadius:
                                                          BorderRadius.vertical(
                                                        top:
                                                            Radius.circular(20),
                                                      ),
                                                    ),
                                                    builder: (_) =>
                                                        StrokeTraceSheet(
                                                      boatId: boatId,
                                                      displayName: displayName,
                                                    ),
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (!kReleaseMode && showInfo.value)
                                      SizedBox(
                                          width: double.infinity,
                                          child: BoatStatusCard(
                                            myBoat: navigator.myBoat.value,
                                            config: navigator.config.value,
                                            preProcessTime:
                                                navigator.preProcessTime.value,
                                            postProcessTime:
                                                navigator.postProcessTime.value,
                                          )),
                                  ],
                                ),
                              ),
                              // ################ 左右操作ボタン類 ################
                              Container(
                                alignment: Alignment.center,
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                      vertical: landscapeView ? 4 : 48,
                                      horizontal: 17),
                                  // 左側にあった地図種別の切替タイルは
                                  // 「表示」パネルへ移した。地図の上に常時
                                  // 置くボタンを減らすほど水面が広く見える。
                                  // 一人称の横画面では終了と音量を左下、他の操作を右下に分ける。
                                  child: Align(
                                    alignment: !landscapeView &&
                                            navigator.mode.value ==
                                                NavMode.navigator
                                        ? Alignment.bottomLeft
                                        : Alignment.bottomRight,
                                    child: SingleChildScrollView(
                                      scrollDirection: landscapeView
                                          ? Axis.horizontal
                                          : Axis.vertical,
                                      reverse: true,
                                      clipBehavior: Clip.hardEdge,
                                      child: Flex(
                                        direction: landscapeView
                                            ? Axis.horizontal
                                            : Axis.vertical,
                                        spacing: landscapeView ? 10 : 0,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (!landscapeView &&
                                              (navigator.isWatching.value ||
                                                  navigator.mode.value ==
                                                      NavMode.navigator))
                                            WarningAudioVolumeMapButton(
                                              volume:
                                                  navigator.warningAudioVolume,
                                              onChanged: navigator
                                                  .setWarningAudioVolume,
                                              onLeft: navigator.mode.value ==
                                                  NavMode.navigator,
                                            ),
                                          // コーチ用: 艇一覧パネルの表示切替(監視中のみ)
                                          if (navigator.mode.value ==
                                                  NavMode.observer &&
                                              navigator.isWatching.value)
                                            Container(
                                              margin: const EdgeInsets.only(
                                                  top: 12),
                                              child: MapControlButton(
                                                icon: Icons.groups,
                                                label: '艇一覧',
                                                active: showBoatList.value,
                                                onPressed: () {
                                                  showBoatList.value =
                                                      !showBoatList.value;
                                                },
                                              ),
                                            ),
                                          // コーチ用: 全艇が収まる位置へ引く。
                                          // 監視者は陸上で端末を操作できるので、
                                          // 確認ダイアログは挟まない。
                                          if (navigator.mode.value ==
                                                  NavMode.observer &&
                                              navigator.isWatching.value)
                                            Container(
                                              margin: const EdgeInsets.only(
                                                  top: 12),
                                              child: MapControlButton(
                                                icon: Icons.fit_screen,
                                                label: '全艇',
                                                // 0隻のときは押せる見た目にしない。
                                                // 押しても何も起きない操作を
                                                // 有効に見せない。
                                                onPressed: watchedBoats.isEmpty
                                                    ? null
                                                    : fitAllWatchedBoats,
                                              ),
                                            ),
                                          // 航行用: 自艇の追跡ON/OFF
                                          if (navigator.mode.value ==
                                              NavMode.navigator)
                                            Container(
                                              margin: const EdgeInsets.only(
                                                  top: 12),
                                              child: MapControlButton(
                                                icon: Icons.navigation,
                                                // 押したときに起きることを名前にする:
                                                // 追従中は押すと止まる/止めているときは
                                                // 押すと自艇へ戻って追従する。
                                                label: tracking.mode.value ==
                                                        TrackingMode.track
                                                    ? '追従中'
                                                    : '現在位置',
                                                angle: 45,
                                                active: tracking.mode.value ==
                                                    TrackingMode.track,
                                                onPressed: () async {
                                                  if (tracking.mode.value ==
                                                      TrackingMode.track) {
                                                    // カメラの自動追従だけを解除する。
                                                    // 位置共有・警告処理は継続する。
                                                    cancelGestureAutoRecenter();
                                                    tracking.setMode(
                                                        TrackingMode
                                                            .untrackedByUser);
                                                    return;
                                                  }
                                                  cancelGestureAutoRecenter();
                                                  tracking.setMode(
                                                      TrackingMode.track);
                                                  // 現在位置をフォーカス
                                                  final myBoat =
                                                      navigator.myBoat.value;
                                                  if (myBoat != null) {
                                                    focusP14y(
                                                        myBoat.lat,
                                                        myBoat.lng,
                                                        rowingMapBearing(
                                                            navigator
                                                                    .myBoat
                                                                    .value
                                                                    ?.heading ??
                                                                0.0),
                                                        force: true);
                                                  }
                                                },
                                              ),
                                            ),
                                          // 監視用: 現在地へフォーカス
                                          if (navigator.mode.value ==
                                              NavMode.observer)
                                            Container(
                                              margin: const EdgeInsets.only(
                                                  top: 12),
                                              child: MapControlButton(
                                                icon: Icons.gps_fixed,
                                                label: '現在地',
                                                onPressed: () async {
                                                  try {
                                                    await permission
                                                        .requestLocationServicePermission();
                                                    locationPermissionGranted
                                                        .value = true;
                                                    final pos = await navigator
                                                        .getCurrentPosition(
                                                            locationAccuracy);
                                                    focusP14y(pos.latitude,
                                                        pos.longitude, 0.0,
                                                        force: true);
                                                  } catch (e) {
                                                    debugPrint('現在地の取得失敗: $e');
                                                    if (!context.mounted) {
                                                      return;
                                                    }
                                                    ScaffoldMessenger.of(
                                                            context)
                                                        .showSnackBar(SnackBar(
                                                      content: const Text(
                                                          '現在地を取得できません'),
                                                    ));
                                                  }
                                                },
                                              ),
                                            ),
                                          // 航行中のワークアウト: 登録・過去のメニューからすぐ始める
                                          if (navigator.mode.value ==
                                              NavMode.navigator)
                                            Container(
                                              margin: const EdgeInsets.only(
                                                  top: 12),
                                              child: MapControlButton(
                                                icon: Icons.timer_outlined,
                                                label: 'ワークアウト',
                                                active: workout.plan != null,
                                                onPressed: () =>
                                                    showWorkoutQuickSheet(
                                                  context,
                                                  running: workout.plan,
                                                  onStart: workout.start,
                                                  onStop: workout.dismiss,
                                                  prepared: workout.prepared,
                                                ),
                                              ),
                                            ),
                                          // その他の操作はメニューへ集約(過密・オーバーフロー回避)
                                          Container(
                                            margin:
                                                const EdgeInsets.only(top: 12),
                                            child: MapControlButton(
                                              icon: Icons.menu,
                                              label: 'メニュー',
                                              onPressed: openMapMenu,
                                            ),
                                          ),
                                          if (!landscapeView &&
                                              !navigator
                                                  .isTransitioning.value &&
                                              navigator.mode.value ==
                                                  NavMode.navigator)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                  top: 12),
                                              child: EndNavigationButton(
                                                onStop:
                                                    navigator.stopNavigation,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (landscapeView)
                                Positioned(
                                  bottom: 4,
                                  left: 17,
                                  child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: 12,
                                      children: [
                                        if (!navigator.isTransitioning.value)
                                          EndNavigationButton(
                                              onStop: navigator.stopNavigation),
                                        WarningAudioVolumeMapButton(
                                          volume: navigator.warningAudioVolume,
                                          onChanged:
                                              navigator.setWarningAudioVolume,
                                          bottomAligned: true,
                                        ),
                                      ]),
                                ),
                              // ################ ナビゲーションボタン ################
                              Container(
                                alignment: Alignment.bottomCenter,
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                      top: 48, bottom: 24, left: 17, right: 17),
                                  child: Column(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        if (navigator.isTransitioning.value)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 18, vertical: 12),
                                            decoration: BoxDecoration(
                                              color: Colors.black
                                                  .withValues(alpha: 0.7),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                    color: Colors.white,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Text(
                                                  navigator.mode.value ==
                                                          NavMode.navigator
                                                      ? '航行を終了しています…'
                                                      : '航行を準備しています…',
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        if (!navigator.isTransitioning.value &&
                                            navigator.mode.value ==
                                                NavMode.observer &&
                                            !navigator.isWatching.value)
                                          const PreviousNavSettingsLabel(),
                                        if (!navigator.isTransitioning.value &&
                                            navigator.mode.value ==
                                                NavMode.observer)
                                          RoundedButton(
                                            label: "航行スタート",
                                            icon: Icons.rowing,
                                            onPressed: () {
                                              showModalBottomSheet<void>(
                                                context: context,
                                                backgroundColor:
                                                    Colors.transparent,
                                                // 名前入力でキーボードが出ると、
                                                // 既定の高さでは入力欄が隠れる。
                                                isScrollControlled: true,
                                                // ただし画面いっぱいには開かない。
                                                // 全画面まで伸びると、シートを
                                                // 閉じるために触れる場所が画面の
                                                // 最上端しか残らず、そこからの
                                                // 下スワイプはOSの通知センターに
                                                // 取られて戻れなくなる。
                                                // 上に2割残し、その暗い部分を
                                                // タップして地図へ戻れるようにする。
                                                constraints: BoxConstraints(
                                                  maxHeight: MediaQuery.sizeOf(
                                                        context,
                                                      ).height *
                                                      0.8,
                                                ),
                                                builder: (BuildContext
                                                    sheetContext) {
                                                  return NavSettingModal(
                                                    preparedWorkout:
                                                        workout.prepared,
                                                    onWorkoutChanged:
                                                        workout.prepare,
                                                    warningAudioVolume:
                                                        navigator
                                                            .warningAudioVolume,
                                                    onWarningAudioVolumeChanged:
                                                        navigator
                                                            .setWarningAudioVolume,
                                                    onPressTestAudio: () async {
                                                      final ok = await navigator
                                                          .testAudio();
                                                      if (!context.mounted) {
                                                        return;
                                                      }
                                                      ScaffoldMessenger.of(
                                                              context)
                                                          .showSnackBar(
                                                              SnackBar(
                                                        content: Text(ok
                                                            ? '警告音を再生しました。実際に聞こえたことを確認してください。'
                                                            : '音声を再生できませんでした。端末の音量・消音設定を確認してください。'),
                                                      ));
                                                    },
                                                    onPressStartNav: (displayName,
                                                        strokeRateEnabled) async {
                                                      try {
                                                        final user =
                                                            auth.currentUser;
                                                        if (user == null) {
                                                          _returnToTeamEntry(
                                                              context);
                                                          return;
                                                        }
                                                        final accepted =
                                                            await _confirmBackgroundLocationUse(
                                                                context);
                                                        if (!accepted) return;
                                                        final notificationGranted =
                                                            await permission
                                                                .requestNavigationNotificationPermission();
                                                        // ナビゲーションを開始
                                                        final userId = user.uid;
                                                        // 最新の boatType と seatPosition を参照
                                                        final boatType = ref.read(
                                                            boatTypeProvider);
                                                        final seatPosition =
                                                            ref.read(
                                                                seatPositionProvider);
                                                        final config = NavConfig(
                                                            boatId: userId,
                                                            displayName:
                                                                displayName,
                                                            boatType: boatType,
                                                            seatPos:
                                                                seatPosition,
                                                            accuracy:
                                                                LocationAccuracy
                                                                    .bestForNavigation,
                                                            strokeRateEnabled:
                                                                strokeRateEnabled);
                                                        try {
                                                          await navigator
                                                              .startNavigation(
                                                                  config);
                                                          locationPermissionGranted
                                                              .value = true;
                                                        } catch (e) {
                                                          if (!context
                                                              .mounted) {
                                                            return;
                                                          }
                                                          showNavigationStartFailure(
                                                              e);
                                                          return;
                                                        }
                                                        if (sheetContext
                                                            .mounted) {
                                                          Navigator.of(
                                                                  sheetContext)
                                                              .pop();
                                                        }
                                                        // トラッキングモードに切り替え
                                                        tracking.setMode(
                                                            TrackingMode.track);
                                                        // 現在位置をフォーカス。
                                                        // 航行開始のこの1回だけ
                                                        // 川幅の約2倍が入る倍率へ
                                                        // 寄せる。以後の追従では
                                                        // 渡さないので、利用者が
                                                        // ピンチで変えた倍率は
                                                        // 上書きされない。
                                                        final myBoat = navigator
                                                            .myBoat.value;
                                                        if (myBoat != null) {
                                                          focusP14y(
                                                              myBoat.lat,
                                                              myBoat.lng,
                                                              rowingMapBearing(
                                                                  navigator
                                                                          .myBoat
                                                                          .value
                                                                          ?.heading ??
                                                                      0.0),
                                                              force: true,
                                                              overrideZoomLevel:
                                                                  navigationStartZoomLevel);
                                                        }
                                                        if (!notificationGranted &&
                                                            context.mounted) {
                                                          ScaffoldMessenger.of(
                                                                  context)
                                                              .showSnackBar(
                                                            const SnackBar(
                                                              content: Text(
                                                                '通知が許可されていないため、バックグラウンド航行中の持続通知が表示されません。',
                                                              ),
                                                            ),
                                                          );
                                                        }
                                                        debugPrint(
                                                            "Navigation started.");
                                                      } catch (e) {
                                                        if (!context.mounted) {
                                                          return;
                                                        }
                                                        showNavigationStartFailure(
                                                            e);
                                                      }
                                                    },
                                                  );
                                                },
                                              );
                                            },
                                          ),
                                        // 2つのスタートボタンを、色と重みと
                                        // 間隔の3つで分ける。以前は同じ面色で
                                        // 隙間なく積んでいたため、1つの帯に
                                        // 見えて押し分けられなかった。
                                        //
                                        // 航行＝主操作なので濃いプライマリで
                                        // 塗り、監視＝陸上の別役割なので、
                                        // 地図の操作ボタンと同じ淡い面色に
                                        // プライマリの文字を載せる。安全用の
                                        // 色(danger/warning/caution/ok)は
                                        // 状態を表すために取ってあるので、
                                        // ここでは使わない。
                                        if (!navigator.isTransitioning.value &&
                                            navigator.mode.value ==
                                                NavMode.observer &&
                                            !navigator.isWatching.value)
                                          SizedBox(
                                              height: context.dimens.space3),
                                        if (!navigator.isTransitioning.value &&
                                            navigator.mode.value ==
                                                NavMode.observer &&
                                            !navigator.isWatching.value)
                                          RoundedButton(
                                            label: '監視スタート',
                                            icon: Icons.visibility,
                                            compact: true,
                                            color: context
                                                .colors.mapControlSurface,
                                            foregroundColor:
                                                context.colors.primary,
                                            borderColor: context.colors.primary
                                                .withValues(alpha: 0.45),
                                            onPressed: () async {
                                              try {
                                                if (auth.currentUser == null) {
                                                  _returnToTeamEntry(context);
                                                  return;
                                                }
                                                await navigator.startWatching();
                                                // 監視開始のこの1回だけ俯瞰へ引く。
                                                // 現在地が取れなければ何もしない
                                                // (監視の開始は妨げない)。
                                                try {
                                                  final pos = await navigator
                                                      .getCurrentPosition(
                                                          locationAccuracy);
                                                  await focusP14y(
                                                    pos.latitude,
                                                    pos.longitude,
                                                    0.0,
                                                    force: true,
                                                    overrideZoomLevel:
                                                        watchStartZoomLevel,
                                                  );
                                                } catch (_) {
                                                  // 位置が取れないだけ。監視は続く。
                                                }
                                              } catch (e) {
                                                debugPrint('監視開始の失敗: $e');
                                                if (!context.mounted) return;
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(SnackBar(
                                                  content:
                                                      const Text('監視を開始できません'),
                                                ));
                                              }
                                            },
                                          ),
                                        if (!navigator.isTransitioning.value &&
                                            navigator.mode.value ==
                                                NavMode.observer &&
                                            navigator.isWatching.value)
                                          RecordingDot(
                                            // 記録中であることは、括弧書きの
                                            // 文字でなく左上の赤い点で示す
                                            // (記録はほぼ常に動いている)。
                                            recording: practiceLogRecording
                                                        .log.value !=
                                                    null &&
                                                practiceLogError == null,
                                            child: RoundedButton(
                                              label: '監視終了',
                                              icon: Icons.visibility_off,
                                              // 「航行終了」と同じ見た目にそろえる。
                                              // 塗りつぶしの赤に白文字は、暗色テーマの
                                              // 明るい赤の上で読めない(約2.6:1)。
                                              color: context
                                                  .colors.mapControlSurface,
                                              foregroundColor:
                                                  context.colors.danger,
                                              borderColor: context.colors.danger
                                                  .withValues(alpha: 0.6),
                                              compact: true,
                                              onPressed: navigator.stopWatching,
                                            ),
                                          ),
                                      ]),
                                ),
                              ),
                              VoiceMapControl(
                                right:
                                    navigator.mode.value == NavMode.navigator,
                              ),
                            ]);
                      }),
                    ),
                  ]),
      ),
    );
  }
}
