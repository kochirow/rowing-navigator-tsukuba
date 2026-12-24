import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/first_person_navigation.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/models/message_model.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/services/channel_lane_resolver.dart';
import 'package:rowing_navigator/services/compact_position_joiner.dart';
import 'package:rowing_navigator/services/dynamic_obstacle_service.dart';
import 'package:rowing_navigator/services/other_boat_track_store.dart';
import 'package:rowing_navigator/services/preset_obstacle_service.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/types/boat_type.dart';
import 'package:rowing_navigator/utils/geo_math.dart';
import 'package:shared_preferences/shared_preferences.dart';

class RiverPassFrame {
  const RiverPassFrame._(
      this.now, this.boat, this.others, this.obstacles, this.guidance);

  final DateTime now;
  final Boat boat;
  final List<Boat> others;
  final List<StaticObstacle> obstacles;
  final RowingCourseGuidance guidance;
}

/// 銭亀橋の下流側ですれ違う往路1×と復路4+を、前後の間隔が1m変わるごとに記録する。
class RiverPassFixture {
  RiverPassFixture._(this._resolver, this._obstacles, this._excluded);

  static const _singleOrigin = LatLng(36.07698413787287, 140.1937302905954);
  static const _fourOrigin = LatLng(36.07680749445402, 140.19364836167);
  static const _first = -8, _last = 18;
  final ChannelLaneResolver _resolver;
  final List<StaticObstacle> _obstacles;
  List<StaticObstacle> get obstacles => _obstacles;
  final List<List<LatLng>> _excluded;
  final _received = <int, List<Boat>>{};

  static Future<RiverPassFixture> load() async {
    SharedPreferences.setMockInitialValues({});
    final service = PresetObstacleService(
        includeTestZones: false,
        useLocalDangerZoneSettings: false,
        useLocalFixedObstacleCalibrations: false);
    final obstacles = await service.loadPresets();
    final resolver = ChannelLaneResolver(await service.loadChannelLanes(),
        centerlines: await service.loadChannelCenterlines());
    final excluded = courseExclusions([
      for (final a in await service.loadMooringAreas()) a.points,
      for (final a in await service.loadHarborAreas()) a.points,
      for (final a in await service.loadTurningAreas()) a.points,
      for (final a in await service.loadAshoreAreas()) a.points,
    ], obstacles);
    return RiverPassFixture._(resolver, obstacles, excluded).._receivePass();
  }

  void _receivePass() {
    final start = DateTime.utc(2026, 12, 23);
    var now = start;
    final joiner = CompactPositionJoiner();
    final store = OtherBoatTrackStore(
        estimatedServerNow: () => now,
        monotonicNow: () => now.difference(start));
    final service = DynamicObstacleService();
    const singleSpeed = 4.0, fourSpeed = 4.4;
    const singleHeading = 290.548718741997, fourHeading = singleHeading - 180;
    int millis(int step) => (1000 * step / (singleSpeed + fourSpeed)).round();
    final passingMs = millis(-_first);
    for (var aft = _first; aft <= _last; aft++) {
      final step = aft - _first;
      final ms = millis(step);
      now = start.add(Duration(milliseconds: ms));
      // 真横に並ぶ瞬間を基準に、送信時刻と同じミリ秒精度で両艇を進める。
      final seconds = (ms - passingMs) / 1000;
      final single =
          computeOffset(_singleOrigin, singleSpeed * seconds, singleHeading);
      final four = computeOffset(_fourOrigin, fourSpeed * seconds, fourHeading);
      final messages = [
        Message(
            boatId: 'self',
            displayName: '桜川',
            boatType: BoatType.r_1x,
            sessionId: 'demo-1x',
            sequence: step + 1,
            lat: single.latitude,
            lng: single.longitude,
            heading: singleHeading,
            speed: singleSpeed,
            timestamp: now,
            accuracy: 2),
        Message(
            boatId: 'club-four',
            displayName: '筑波',
            boatType: BoatType.r_4p,
            sessionId: 'demo-4p',
            sequence: step + 1,
            lat: four.latitude,
            lng: four.longitude,
            heading: fourHeading,
            speed: fourSpeed,
            timestamp: now,
            accuracy: 2),
      ];
      // 同一チームの2艇。位置だけを更新し、初回に届いた艇種と名前を使い続ける。
      final stamp = now.millisecondsSinceEpoch;
      for (final msg in messages) {
        final id = msg.boatId;
        if (step == 0) {
          joiner.putProfile(id, msg.toRtdbProfileJson(updatedAt: stamp));
        }
        joiner.putPosition(id, msg.toCompactRtdbJson(serverUpdatedAt: stamp));
        final result = store.ingestJson(joiner.takeExpanded(id)!);
        if (!result.accepted) {
          throw StateError('$id aft=$aft: ${result.status}');
        }
      }
      final snapshot = service.summarize([
        for (final track in store.snapshots())
          Message.fromRtdbJson(
              Map<String, dynamic>.from(track.message.toJson())),
      ], now: now);
      _received[aft] = snapshot['boats'] as List<Boat>;
    }
  }

  /// [aft] は1×の艇尾側を正とする前後の距離（m）。両視点で同じ受信時点を使う。
  RiverPassFrame frame(
      {required int aft, bool returning = false, double headingOffset = 0}) {
    RangeError.checkValueInInterval(aft, _first, _last, 'aft');
    final boats = _received[aft]!;
    final id = returning ? 'club-four' : 'self';
    final own = boats.singleWhere((b) => b.boatId == id);
    final others = boats.where((b) => b.boatId != id).toList(growable: false);
    final boat = headingOffset == 0
        ? own
        : Boat(
            boatId: id,
            displayName: own.displayName,
            boatType: own.boatType,
            lat: own.lat,
            lng: own.lng,
            heading: (own.heading + headingOffset) % 360,
            speed: own.speed,
            timestamp: own.timestamp,
            accuracy: own.accuracy,
            sessionId: own.sessionId,
            serverUpdatedAt: own.serverUpdatedAt);
    final frame = atFix(boat, others: others);
    if (frame == null) {
      throw StateError('案内範囲外 $id aft=$aft headingOffset=$headingOffset');
    }
    return frame;
  }

  /// 模擬測位で本体の案内判定を通す。対象区間外は画面を作らずに返す。
  RiverPassFrame? atFix(Boat boat, {List<Boat> others = const []}) {
    final now = boat.timestamp.toUtc();
    final guidance = RowingCourseGuidance.resolve(
        boat: boat,
        laneResolver: _resolver,
        now: now,
        available: true,
        excludedAreas: _excluded);
    if (guidance == null) return null;
    return RiverPassFrame._(now, boat, others, _obstacles, guidance);
  }
}
