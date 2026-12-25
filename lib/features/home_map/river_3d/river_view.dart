import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../config/map_style_config.dart';
import '../../../config/risk_evaluator_config.dart';
import '../../../models/boat_model.dart';
import '../../../models/static_obstacle_model.dart';
import '../../../services/rowing_course_guidance.dart';
import '../../../services/static_obstacle_index.dart';
import '../../../theme/river_hud.dart';
import '../../../utils/geo_math.dart' show distanceMeters;
import '../widgets/first_person_overlay.dart';
import 'bridge_mesh.dart';
import 'buildings.dart';
import 'camera.dart';
import 'landscape.dart';
import 'river_traffic.dart';
import 'river_painter.dart';
import 'shell_mesh.dart';
import 'shell_zoom.dart';
import 'structures.dart';

bool showRiverScene(Size size,
        {required bool normalMap,
        required RowingCourseGuidance? guidance,
        bool neutral = false}) =>
    normalMap &&
    (guidance != null || neutral) &&
    size.shortestSide >= 320 &&
    size.longestSide >= 568;

/// GoogleMapの状態を保ち、立体表示と地図を切り替える。
class RiverView extends HookWidget {
  const RiverView(
      {super.key,
      required this.boat,
      required this.others,
      required this.guidance,
      this.neutral = false,
      this.paused,
      required this.obstacles,
      required this.divider,
      required this.predictions,
      required this.domains,
      required this.map,
      this.clock,
      this.predictionClock,
      this.warningTimeSeconds = advanceWarningLeadSeconds,
      this.onExpand});
  final Boat? boat;
  final List<Boat> others;
  final RowingCourseGuidance? guidance;
  final bool neutral;
  final String? paused;
  final List<StaticObstacle> obstacles;
  final List<LatLng> divider;
  final Set<Polyline> predictions;
  final Set<Polygon> domains;
  final Widget map;
  final DateTime Function()? clock;
  // 表示用の時計と受信データの経過時間を分け、再生時も測位時刻を使う。
  final DateTime Function()? predictionClock;
  final double warningTimeSeconds;
  final VoidCallback? onExpand;

  @override
  Widget build(BuildContext context) {
    final self = boat;
    final course = guidance;
    final active = self != null && (course != null || neutral);
    final now = (predictionClock ?? DateTime.now)();
    _useContactExpiry(active ? others : const [], now);
    final buildingLoad =
        useMemoized(() => active ? RiverBuildings.load() : null, [active]);
    final town = useFuture(buildingLoad).data ?? RiverBuildings.cached;
    final terrain = useFuture(active ? RiverLandscape.load() : null).data ??
        RiverLandscape.cached;
    final models =
        useFuture(active ? ShellMesh.load() : null).data ?? ShellMesh.cached;
    final bridges =
        useFuture(active ? BridgeMesh.load() : null).data ?? BridgeMesh.cached;
    final index = useMemoized(
        () => active
            ? StaticObstacleIndex(
                obstacles.where((o) => o.isVisibleOnNavigationMap).toList())
            : null,
        [active, obstacles]);
    final objects = useMemoized(
        () => active ? riverStructures(obstacles) : const <RiverStructure>[],
        [active, obstacles]);
    final origin = self == null ? null : LatLng(self.lat, self.lng);
    final nearby = useMemoized(
        () => index != null && origin != null
            ? index.query(origin, 250)
            : const <StaticObstacle>[],
        [index, origin]);
    final shores = useMemoized(() {
      if (index == null || origin == null) return const <StaticObstacle>[];
      return index.obstacles.where((area) {
        final segment = area.shoreline;
        return segment != null &&
            (distanceMeters(origin, segment.$1) <= structureRadiusKm * 1000 ||
                distanceMeters(origin, segment.$2) <= structureRadiusKm * 1000);
      }).toList();
    }, [index, origin]);
    final structures = useMemoized(
        () => origin == null
            ? const <NearbyStructure>[]
            : structuresInRange(origin, objects),
        [origin, objects]);
    final safe = MediaQuery.paddingOf(context);
    final sceneZoom = useState(1.0);
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth, h = box.maxHeight;
      final portrait = h >= w;
      // 縦画面は上の計器帯と下の操作列の間に、横画面は左右のパネルの間に目標を置く。
      final bounds = portrait
          ? Rect.fromLTRB(safe.left + 22, safe.top + 156, w - safe.right - 22,
              h - safe.bottom - 84)
          : Rect.fromLTRB(
              safe.left + math.max(184.0, (w - safe.horizontal) * .305) + 14,
              safe.top + 56,
              w - safe.right - 194,
              h - safe.bottom - 22);
      final camera = active
          ? RiverCamera(
              origin: origin!,
              heading: self.heading,
              zoom: sceneZoom.value,
              size: Size(w, h),
              target: course?.target,
              targetBounds: bounds)
          : null;
      final contacts = camera == null
          ? const <RiverContact>[]
          : RiverContact.visible(camera, self!, others,
              warningTimeSeconds: warningTimeSeconds, now: now);
      // すれ違い中は、相手の位置が変わっても地図ボタンの大きさを一定に保つ。
      final compact = portrait || contacts.isNotEmpty;
      return Stack(fit: StackFit.expand, children: [
        Offstage(offstage: active, child: map),
        if (active) ...[
          ShellZoom(
            value: sceneZoom,
            center: camera!.center,
            child: RepaintBoundary(
                key: const ValueKey('riverScene'),
                child: CustomPaint(
                    painter: RiverPainter(
                  boat: self,
                  camera: camera,
                  contacts: contacts,
                  trafficStyle: Theme.of(context).textTheme.labelLarge,
                  laneBounds: portrait
                      ? Rect.fromLTRB(safe.left + 8, h * .60,
                          w - safe.right - 8, bounds.bottom - 10)
                      : Rect.fromLTRB(
                          bounds.left,
                          math.max(h * .56, safe.top + 208),
                          w - safe.right - 14,
                          math.min(h * .77, bounds.bottom - 45)),
                  trafficBounds: portrait
                      ? bounds
                      : Rect.fromLTRB(
                          bounds.left,
                          bounds.top,
                          compact ? w - safe.right - 79 : bounds.right,
                          bounds.bottom - 45),
                  guidance: course,
                  divider: divider,
                  nearby: nearby,
                  shores: shores,
                  buildings: town,
                  landscape: terrain,
                  meshes: models,
                  bridges: bridges,
                  structures: structures,
                  predictions: predictions,
                  domains: domains,
                ))),
          ),
          Positioned(
              right: safe.right + 10,
              top: safe.top + (portrait ? 4 : 57),
              child: compact
                  ? Material(
                      color: RiverHud.surface,
                      shape: const CircleBorder(side: RiverHud.rim),
                      shadowColor: RiverHud.ink,
                      elevation: 3,
                      child: IconButton(
                          tooltip: "地図",
                          onPressed: onExpand,
                          icon: const Icon(Icons.map_outlined,
                              color: Colors.white)))
                  : _NearbyPanel(structures, onExpand)),
          FirstPersonOverlay(
              selfX: firstPersonLandscapeX,
              spatial: true,
              clock: clock,
              status: course?.status,
              paused: paused,
              correctionDegrees: course?.correctionDegrees),
        ]
      ]);
    });
  }
}

// 測位の更新が止まった場合も、予測の期限と表示の期限で再描画する。
void _useContactExpiry(List<Boat> boats, DateTime now) {
  final tick = useState(0);
  DateTime? next;
  for (final boat in boats) {
    final received = boat.serverUpdatedAt ?? boat.timestamp;
    for (final delay in const [
      Duration(seconds: boatPredictionTimeoutSeconds),
      Duration(seconds: boatStaleTimeoutSeconds, milliseconds: 1),
    ]) {
      final expiry = received.add(delay);
      if (expiry.isAfter(now) && (next == null || expiry.isBefore(next))) {
        next = expiry;
      }
    }
  }
  final due = next;
  useEffect(() {
    if (due == null) return null;
    final timer = Timer(due.difference(now), () => tick.value++);
    return timer.cancel;
  }, [due, tick.value]);
}

class _NearbyPanel extends StatelessWidget {
  const _NearbyPanel(this.structures, this.onExpand);
  final List<NearbyStructure> structures;
  final VoidCallback? onExpand;

  @override
  Widget build(BuildContext context) {
    final bridges = structures
        .where((s) => s.object.kind == StaticObstacleKind.bridge)
        .take(2);
    return Material(
      color: RiverHud.surface,
      shape: RiverHud.panel,
      shadowColor: RiverHud.ink,
      clipBehavior: Clip.antiAlias,
      elevation: 3,
      child: SizedBox(
          width: 156,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (bridges.isNotEmpty) ...[
              const Padding(
                  padding: EdgeInsets.fromLTRB(12, 11, 12, 5),
                  child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('$structureRadiusKm km圏の橋   ·   直線距離',
                          style: TextStyle(
                              color: RiverHud.label,
                              fontSize: 11,
                              fontWeight: FontWeight.w600)))),
              for (final b in bridges)
                Padding(
                    padding: const EdgeInsets.fromLTRB(12, 3, 12, 4),
                    child: Row(children: [
                      Expanded(
                          child: Text(b.object.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600))),
                      Text('${b.meters.round()} m',
                          style: const TextStyle(
                              color: RiverHud.accent,
                              fontFeatures: [FontFeature.tabularFigures()],
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                    ])),
              const SizedBox(height: 6),
              const Divider(color: Colors.white24, height: 1),
            ],
            InkWell(
                onTap: onExpand,
                child: const SizedBox(
                    height: 48,
                    child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.map_outlined,
                              color: Colors.white, size: 21),
                          SizedBox(width: 8),
                          Text('地図',
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white)),
                          SizedBox(width: 12),
                          Icon(Icons.open_in_full_rounded,
                              color: Colors.white70, size: 16)
                        ])))
          ])),
    );
  }
}
