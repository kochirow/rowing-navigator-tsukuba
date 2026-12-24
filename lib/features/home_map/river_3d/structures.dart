import 'dart:ui';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import '../../../models/static_obstacle_model.dart';
import '../../../utils/geo_proximity.dart';
import 'camera.dart';
import 'bridge_mesh.dart';

typedef RiverStructure = ({
  String id,
  String name,
  StaticObstacleKind kind,
  List<LatLng> points
});
typedef NearbyStructure = ({RiverStructure object, double meters});

const structureRadiusKm = 3;

List<RiverStructure> riverStructures(List<StaticObstacle> obstacles) {
  final result = <RiverStructure>[];
  for (final area in obstacles) {
    if (!area.isVisibleOnNavigationMap) continue;
    final deck = area.bridgeDeck;
    if (deck == null &&
        area.kind != StaticObstacleKind.bridgePier &&
        area.kind != StaticObstacleKind.pile) {
      continue;
    }
    final points = deck?.points ?? area.points;
    if (points.length < 3) continue;
    result.add((
      id: deck == null ? area.id : area.sourceId ?? area.id,
      name: deck?.name ?? area.name ?? area.kind.displayLabel,
      kind: area.kind,
      points: points
    ));
  }
  return result;
}

/// 現在位置から最も近い外周までの距離で抽出する。
List<NearbyStructure> structuresInRange(
    LatLng origin, List<RiverStructure> objects) {
  final nearby = <NearbyStructure>[];
  for (final object in objects) {
    final meters = minDistanceToPolygonMeters(origin, object.points);
    if (meters <= structureRadiusKm * 1000) {
      nearby.add((object: object, meters: meters));
    }
  }
  return nearby..sort((a, b) => a.meters.compareTo(b.meters));
}

/// 桁と橋脚の高さは識別用。艇に近づいた桁は透過させて水面の図形を残す。
void drawStructures(
    Canvas canvas, RiverCamera camera, List<NearbyStructure> nearby,
    {Map<String, BridgeMesh> bridges = const {}}) {
  // 橋脚は現行の登録輪郭から先に描き、橋面を上に重ねる。
  for (final decks in [false, true]) {
    for (final item in nearby.reversed) {
      final o = item.object;
      final deck = o.kind == StaticObstacleKind.bridge;
      if (deck != decks) continue;
      if (deck &&
          (bridges[o.id]?.draw(canvas, camera, o.points, item.meters) ??
              false)) {
        continue;
      }
      final pile = o.kind == StaticObstacleKind.pile;
      final points = o.points;
      final z = deck ? 5.0 : (pile ? 1.0 : 4.2);
      final base = deck ? 4.15 : 0.0;
      final floor = <Offset>[], roof = <Offset>[];
      for (final point in points) {
        final a = camera.project(point, base);
        final b = camera.project(point, z);
        if (a == null || b == null) break;
        floor.add(a);
        roof.add(b);
      }
      if (roof.length != points.length) continue;
      final light = deck
          ? const Color(0xfff0f4f6)
          : pile
              ? const Color(0xffffcd79)
              : const Color(0xffd6e2e6);
      final dark = pile ? const Color(0xffb97315) : const Color(0xff446079);
      final haze = ((item.meters - 55) / 360).clamp(0.0, .89);
      final alpha = deck
          ? (item.meters / 22).clamp(.06, 1.0)
          : pile
              ? 0.58
              : 1.0;
      final paint = Paint();
      Color tint(Color color) =>
          Color.lerp(color, const Color(0xffdce8e8), haze)!
              .withValues(alpha: alpha);
      void face(List<Offset> vertices, Color color) {
        canvas.drawPath(
            Path()..addPolygon(vertices, true),
            paint
              ..style = PaintingStyle.fill
              ..color = tint(color));
      }

      final indices = List.generate(roof.length, (i) => i);
      double mid(int i) => floor[i].dy + floor[(i + 1) % floor.length].dy;
      indices.sort((a, b) => mid(a).compareTo(mid(b)));
      for (final i in indices) {
        final j = (i + 1) % points.length;
        final pier = o.kind == StaticObstacleKind.bridgePier;
        face([floor[i], floor[j], roof[j], roof[i]],
            Color.lerp(dark, light, (i.isOdd ? 0 : .28) + (pier ? .37 : 0))!);
        if (pier && item.meters <= 180) {
          // 水際の帯と上端の縁を、登録済みの橋脚の輪郭に沿わせる。
          Offset edge(int k, double t) => Offset.lerp(floor[k], roof[k], t)!;
          face([floor[i], floor[j], edge(j, .10), edge(i, .10)],
              const Color(0xff314d60));
          face([edge(i, .89), edge(j, .89), edge(j, .97), edge(i, .97)], light);
        }
      }
      face(roof, light);
      if (item.meters > 300) continue;
      canvas.drawPath(
          Path()..addPolygon(roof, true),
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = tint(dark));
      if (deck) {
        // 長辺の高欄と側桁だけを描く。個別の支柱は登録された橋脚に限る。
        for (final i in indices) {
          final j = (i + 1) % points.length;
          if ((roof[i] - roof[j]).distance < 32) continue;
          final a = camera.project(points[i], z + .60);
          final b = camera.project(points[j], z + .60);
          if (a != null && b != null) {
            paint
              ..strokeWidth = 1.5
              ..color = tint(const Color(0xff537085));
            canvas.drawLine(a, b, paint);
            if (item.meters <= 120) {
              final count = ((a - b).distance / 15).ceil().clamp(2, 60);
              paint.strokeWidth = 1;
              for (var k = 0; k <= count; k++) {
                final t = k / count;
                canvas.drawLine(Offset.lerp(a, b, t)!,
                    Offset.lerp(roof[i], roof[j], t)!, paint);
              }
            }
          }
        }
      }
    }
  }
}
