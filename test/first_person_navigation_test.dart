import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/config/navigator_config.dart';
import 'package:rowing_navigator/features/home_map/first_person_navigation.dart';
import 'package:rowing_navigator/hooks/use_navigator.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/models/channel_lane.dart';
import 'package:rowing_navigator/models/navigation_warning.dart';
import 'package:rowing_navigator/models/safety_snapshot.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/services/channel_centerline.dart';
import 'package:rowing_navigator/services/channel_lane_resolver.dart';
import 'package:rowing_navigator/services/gps_health_monitor.dart';
import 'package:rowing_navigator/types/boat_type.dart';

final _line = ChannelCenterline.fromPolyline(
  const [LatLng(36, 140), LatLng(36.003, 140)],
)!;

LatLng _at(double along, double cross) =>
    _line.toLatLng(alongMeters: along, crossMeters: cross);

final _resolver = ChannelLaneResolver([
  ChannelLane(
    id: 'north',
    name: 'north',
    direction: LaneDirection.along,
    centerlineId: 'axis',
    points: [_at(0, 0), _at(300, 0), _at(300, 20), _at(0, 20)],
  ),
], centerlines: {
  'axis': _line
});

Boat _fix([Duration age = Duration.zero]) => Boat(
      boatId: 'test',
      boatType: BoatType.r_1x,
      lat: _at(120, 10).latitude,
      lng: _at(120, 10).longitude,
      heading: 0,
      speed: 4,
      accuracy: 3,
      timestamp: DateTime.now().subtract(age),
    );

NavigationWarning _warning(String category) => NavigationWarning(
      key: category,
      category: category,
      title: category,
      message: '',
      audioAsset: null,
    );

class _Navigator extends Fake implements UseNavigator {
  @override
  final myBoat = ValueNotifier<Boat?>(_fix());
  @override
  final channelLaneResolver = ValueNotifier<ChannelLaneResolver?>(_resolver);
  @override
  final obstacles = ValueNotifier<List<StaticObstacle>>([]);
  @override
  List<List<LatLng>>? guidanceExclusions = const [];
  @override
  bool hasGuidanceFix = true;
  @override
  final gpsQuality = ValueNotifier(GpsHealthQuality.good);
  @override
  final isGpsStreamRecovering = ValueNotifier(false);
  @override
  final safetyRunMode = ValueNotifier(SafetyRunMode.runningFull);
  @override
  final activeWarnings = ValueNotifier<List<NavigationWarning>>([]);
  @override
  final isAshore = ValueNotifier(false);
  @override
  final isTransitioning = ValueNotifier(false);

  late CourseDisplay display;

  Widget view({bool following = true}) => HookBuilder(builder: (_) {
        display = useFirstPersonNavigation(this, following: following);
        return const SizedBox.shrink();
      });
}

class _BrokenResolver extends Fake implements ChannelLaneResolver {
  @override
  bool get hasLinkedCenterlines => throw StateError('test');
}

void main() {
  testWidgets('横断直後の1点だけでは案内を戻さず、同じ測位の再描画も数えない', (tester) async {
    final nav = _Navigator();
    final time = DateTime.now();
    Boat crossing(int ms, double heading) => Boat(
        boatId: 'test',
        boatType: BoatType.r_1x,
        lat: _at(120, 10).latitude,
        lng: _at(120, 10).longitude,
        heading: heading,
        speed: 2,
        accuracy: 2,
        timestamp: time.subtract(Duration(milliseconds: ms)));
    Future<void> show(int ms, double heading) async {
      nav.myBoat.value = crossing(ms, heading);
      await tester.pumpWidget(nav.view());
    }

    await show(1500, 0);
    expect(nav.display.guidance, isNotNull);
    await show(1000, 90);
    expect(nav.display.guidance, isNull);
    await show(500, 0);
    expect(nav.display.guidance, isNull);
    await show(500, 0);
    expect(nav.display.lines, isEmpty);
    await show(0, 0);
    expect(nav.display.guidance, isNotNull);
  });

  testWidgets('次の測位が届かなくても時間切れで案内と帯を消し、新しい測位で再開する', (tester) async {
    final nav = _Navigator();
    await tester.pumpWidget(nav.view());
    expect(nav.display.guidance, isNotNull);
    expect(nav.display.lines, isNotEmpty);

    await tester.pump(gnssHeadingFreshnessWindow);
    expect(nav.display.guidance, isNull);
    expect(nav.display.lines, isEmpty);
    expect(nav.display.paused, '方位待ち');
    nav.myBoat.value = _fix();
    await tester.pumpWidget(nav.view());
    expect(nav.display.guidance, isNotNull);
  });

  testWidgets('境界を往復する測位と逆走警告中は反対側の案内を確定しない', (tester) async {
    final nav = _Navigator();
    nav.channelLaneResolver.value = ChannelLaneResolver([
      ..._resolver.lanes,
      ChannelLane(
          id: 'south',
          name: 'south',
          direction: LaneDirection.against,
          centerlineId: 'axis',
          points: [_at(0, 0), _at(300, 0), _at(300, -20), _at(0, -20)]),
    ], centerlines: {
      'axis': _line
    });
    final start = DateTime.now().subtract(const Duration(seconds: 2));
    var i = 0;
    Future<void> fix(double east, double heading) async {
      final p = _at(125, east);
      nav.myBoat.value = Boat(
          boatId: 'test',
          boatType: BoatType.r_1x,
          lat: p.latitude,
          lng: p.longitude,
          speed: 2,
          accuracy: 3,
          heading: heading,
          timestamp: start.add(Duration(milliseconds: 200 * i++)));
      await tester.pumpWidget(nav.view());
    }

    await fix(6, 0);
    expect(nav.display.guidance?.lane.id, 'north');
    for (final east in [-1.0, 1.0, -2.0, 1.0, -1.0]) {
      await fix(east, 180);
      expect(nav.display.lines, isEmpty);
    }
    nav.activeWarnings.value = [_warning('reverse')];
    await fix(-3, 180);
    expect(nav.display.neutral, isFalse);
    expect(nav.display.guidance, isNull);
    nav.activeWarnings.value = [];
    await fix(-4, 180);
    expect(nav.display.guidance, isNull);
    await fix(-5, 180);
    expect(nav.display.guidance?.lane.id, 'south');
  });

  testWidgets('過去の測位・補間・GPS復旧中は経路を描かない', (tester) async {
    final nav = _Navigator();
    nav.myBoat.value = _fix(gnssHeadingFreshnessWindow);
    await tester.pumpWidget(nav.view());
    expect(nav.display.lines, isEmpty);
    nav.myBoat.value = _fix();
    nav.hasGuidanceFix = false;
    await tester.pumpWidget(nav.view());
    expect(nav.display.lines, isEmpty);
    nav.hasGuidanceFix = true;
    nav.isGpsStreamRecovering.value = true;
    await tester.pumpWidget(nav.view());
    expect(nav.display.lines, isEmpty);
    nav.isGpsStreamRecovering.value = false;
    await tester.pumpWidget(nav.view());
    expect(nav.display.lines, isNotEmpty);
  });

  testWidgets('カーブ中も案内し、他の警告が同時に出たら警告を優先する', (tester) async {
    final nav = _Navigator();
    nav.activeWarnings.value = [_warning('curve')];
    await tester.pumpWidget(nav.view());
    expect(nav.display.guidance, isNotNull);
    nav.activeWarnings.value = [_warning('curve'), _warning('reverse')];
    await tester.pumpWidget(nav.view());
    expect(nav.display.guidance, isNull);
    expect(nav.display.lines, isEmpty);
    expect(nav.display.paused, isNull);
    nav.activeWarnings.value = [];
    await tester.pumpWidget(nav.view());
    expect(nav.display.guidance, isNotNull);
    await tester.pumpWidget(nav.view(following: false));
    expect(nav.display.lines, isEmpty);
  });

  testWidgets('経路の計算が失敗しても地図は描画を続け、次の更新で案内が復帰する', (tester) async {
    final nav = _Navigator();
    nav.channelLaneResolver.value = _BrokenResolver();
    await tester.pumpWidget(nav.view());
    expect(nav.display.paused, '案内休止');
    expect(nav.display.lines, isEmpty);
    nav.channelLaneResolver.value = _resolver;
    await tester.pumpWidget(nav.view());
    expect(nav.display.guidance, isNotNull);
  });
}
