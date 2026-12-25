import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import '../../config/navigator_config.dart';
import '../../config/risk_evaluator_config.dart';
import '../../models/boat_model.dart';
import '../../services/channel_lane_resolver.dart';
import '../../services/collision_risk_evaluator_service.dart';
import '../../services/rowing_course_guidance.dart';
import '../../utils/geo_math.dart';
import '../../utils/winding_algorithm.dart';
import 'river_3d/landscape.dart';

typedef CourseFrame = ({
  RowingCourseGuidance? guidance,
  bool neutral,
  String? paused,
});

/// 測位ごとの一人称表示。前の矢印・目標座標は持ち越さない。
class CourseTracker {
  final _base = CollisionRiskEvaluatorService();
  String? _active;
  LatLng? _anchor;
  DateTime? _latest;
  ({String lane, DateTime time})? _pending;

  /// 警告や測位欠落を挟んだ2点を連続した確認に使わない。
  void interrupt() {
    _pending = null;
  }

  CourseFrame update({
    required Boat boat,
    required ChannelLaneResolver resolver,
    required DateTime now,
    required List<List<LatLng>> excluded,
    required RiverLandscape? terrain,
  }) {
    const map = (guidance: null, neutral: false, paused: '案内休止');
    final time = boat.timestamp;
    if (!resolver.hasLinkedCenterlines ||
        !RowingCourseGuidance.canUseFix(boat, now) ||
        (_latest != null && time.isBefore(_latest!))) {
      _pending = null;
      _active = null;
      return map;
    }
    _latest = time;
    final position = LatLng(boat.lat, boat.lng);
    final verdict =
        _base.evaluateReverseGuidance(boat, null, laneResolver: resolver);
    if (verdict == ReverseGuidanceOutcome.reverse ||
        excluded.any((area) => isPointInPolygon(position, area))) {
      _pending = null;
      _active = null;
      return map;
    }

    // 端部ではレーンの外まで艇が進む。直近の案内位置から投影上限の範囲に限り、
    // 景観と他艇を残す。近くの別レーンに目標を作る処理は行わない。
    final course = verdict == ReverseGuidanceOutcome.compliant
        ? RowingCourseGuidance.resolve(
            boat: boat,
            laneResolver: resolver,
            now: now,
            available: true,
            excludedAreas: excluded)
        : null;
    if (course == null ||
        (_anchor != null &&
            _active != course.lane.id &&
            !course.hasRestartRoom)) {
      _pending = null;
      _active = null;
      final anchor = _anchor;
      if (anchor == null ||
          distanceMeters(anchor, position) > maxChannelProjectionOffsetMeters) {
        return map;
      }
      return (
        guidance: null,
        neutral: true,
        paused: verdict == ReverseGuidanceOutcome.laneUndetermined
            ? 'レーン未確定'
            : '案内休止'
      );
    }

    final id = course.lane.id;
    // 横断・中断後は、時刻の異なる連続2測位で同じ行先を得たときだけ復帰する。
    // 初回の捕捉と、案内中の同一レーンでの進路修正は即時に表示する。
    if (_anchor != null && _active != id) {
      _active = null;
      final pending = _pending;
      if (pending == null ||
          pending.lane != id ||
          time.difference(pending.time) >= gnssHeadingFreshnessWindow) {
        _pending = (lane: id, time: time);
      }
      if (!time.isAfter(_pending!.time)) {
        return (guidance: null, neutral: true, paused: 'レーン確認中');
      }
    }
    _active = id;
    _anchor = position;
    _pending = null;
    if (terrain?.crossesLand(position, course.target) == true) {
      final label = course.laneLabel;
      return (
        guidance: null,
        neutral: true,
        paused: label == null ? '地形要確認' : '$label・地形要確認'
      );
    }
    return (guidance: course, neutral: false, paused: null);
  }
}
