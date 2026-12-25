import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../config/navigator_config.dart';
import '../../hooks/use_navigator.dart';
import '../../models/navigation_warning.dart';
import '../../models/safety_snapshot.dart';
import '../../models/static_obstacle_model.dart';
import '../../services/gps_health_monitor.dart';
import '../../services/rowing_course_guidance.dart';
import 'course_tracker.dart';
import 'first_person_map.dart';
import 'river_3d/landscape.dart';

/// 通過できる橋桁の下では橋脚の輪郭を使う。港・転回・陸上は案内の対象外。
List<List<LatLng>> courseExclusions(
  Iterable<List<LatLng>> areas,
  Iterable<StaticObstacle> obstacles,
) =>
    [
      ...areas,
      for (final obstacle in obstacles)
        if (!obstacle.kind.isEntryGuidance &&
            obstacle.kind != StaticObstacleKind.bridge &&
            obstacle.kind != StaticObstacleKind.testZone &&
            obstacle.isVisibleOnNavigationMap)
          obstacle.points,
    ];

/// 衝突・逆走などの表示と同時に進路矢印を出すと、避ける方向と混同する。
/// カーブの案内中は進路を読み取れるようにする。
bool courseWarningTakesPriority(Iterable<NavigationWarning> warnings) =>
    warnings.any((warning) => warning.category != 'curve');

typedef CourseDisplay = ({
  RowingCourseGuidance? guidance,
  bool neutral,
  Set<Polyline> lines,
  String? paused,
});

/// 既存の評価結果を読むだけの表示層。測位が止まったら最後の矢印も消す。
CourseDisplay useFirstPersonNavigation(UseNavigator navigator,
    {required bool following}) {
  final boat = navigator.myBoat.value;
  final areas = navigator.guidanceExclusions;
  final obstacles = navigator.obstacles.value;
  final resolver = navigator.channelLaneResolver.value;
  final expiredFix = useState<DateTime?>(null);
  final timestamp = boat?.timestamp;

  final priority = courseWarningTakesPriority(navigator.activeWarnings.value) ||
      navigator.isAshore.value ||
      navigator.isTransitioning.value;
  final running = navigator.safetyRunMode.value;
  final now = DateTime.now();
  final age = timestamp == null
      ? gnssHeadingFreshnessWindow
      : now.difference(timestamp);
  final live = navigator.hasGuidanceFix &&
      !age.isNegative &&
      age < gnssHeadingFreshnessWindow &&
      expiredFix.value != timestamp &&
      navigator.gpsQuality.value == GpsHealthQuality.good &&
      !navigator.isGpsStreamRecovering.value &&
      (running == SafetyRunMode.runningFull ||
          running == SafetyRunMode.runningDegraded);

  // タイマー満了後は時計の丸めや時刻補正があっても同じ測位の案内を再開しない。
  useEffect(() {
    if (!following || !live) return null;
    final timer = Timer(
        gnssHeadingFreshnessWindow - age, () => expiredFix.value = timestamp);
    return timer.cancel;
  }, [following, live, timestamp]);

  final tracker = useMemoized(CourseTracker.new, [
    following,
    resolver,
    boat?.boatId,
    running,
    navigator.isAshore.value,
    navigator.isTransitioning.value
  ]);
  final terrain = useFuture(following ? RiverLandscape.load() : null).data ??
      RiverLandscape.cached;
  return useMemoized<CourseDisplay>(() {
    if (!following || priority) {
      tracker.interrupt();
      return (guidance: null, neutral: false, lines: const {}, paused: null);
    }
    if (!live || boat == null) {
      tracker.interrupt();
      return (guidance: null, neutral: false, lines: const {}, paused: '方位待ち');
    }
    try {
      if (resolver != null && areas != null) {
        final frame = tracker.update(
            boat: boat,
            resolver: resolver,
            now: now,
            excluded: courseExclusions(areas, obstacles),
            terrain: terrain);
        final course = frame.guidance;
        return (
          guidance: course,
          neutral: frame.neutral,
          lines:
              course == null ? const {} : firstPersonRouteLines(course.route),
          paused: frame.paused
        );
      }
    } catch (error) {
      // 経路生成だけを休止し、既存の警告と他艇の描画を続ける。
      debugPrint('Course overlay paused: ${error.runtimeType}');
    }
    tracker.interrupt();
    return (guidance: null, neutral: false, lines: const {}, paused: '案内休止');
  }, [
    following,
    priority,
    live,
    boat,
    resolver,
    areas,
    obstacles,
    terrain,
    tracker
  ]);
}
