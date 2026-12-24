import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import 'camera.dart';
import 'structures.dart' show structureRadiusKm;

/// 国土地理院の水域外周から生成した陸面と、水際の工作物・橋面。
/// 登録済みの警告図形とは別の景観データとして端末内で読み込む。
class RiverLandscape {
  RiverLandscape._(this.extent, this._land, this._bridges, this._works);

  final Rect extent;
  final List<_Patch> _land, _bridges, _works;
  int get landCount => _land.length;
  int get bridgeCount => _bridges.length;
  int get workCount => _works.length;

  static Future<RiverLandscape?>? _pending;
  static RiverLandscape? _cached;
  static RiverLandscape? get cached => _cached;
  static Future<RiverLandscape?> load() =>
      _pending ??= _load().then((data) => _cached = data);

  static Future<RiverLandscape?> _load() async {
    try {
      final text =
          await rootBundle.loadString('assets/data/river_landscape.json');
      return await compute(decode, text, debugLabel: 'river landscape');
    } catch (error) {
      debugPrint('登録済みの護岸と構造物を描画します。$error');
      return null;
    }
  }

  static RiverLandscape decode(String raw) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final box = (data['bounds'] as List).cast<num>();
    if (data['version'] != 1 || box.length != 4) {
      throw const FormatException('景観データの版または範囲が異なります');
    }
    final extent = Rect.fromLTRB(box[0].toDouble(), box[1].toDouble(),
        box[2].toDouble(), box[3].toDouble());
    if (extent.isEmpty || !extent.isFinite) {
      throw const FormatException('景観の範囲が空です');
    }
    List<LatLng> ring(List<dynamic> points) {
      if (points.length < 3) throw const FormatException('外形の頂点が不足しています');
      return points.map((p) {
        final x = (p[0] as num).toDouble(), y = (p[1] as num).toDouble();
        if (!extent.inflate(.000001).contains(Offset(x, y))) {
          throw const FormatException('景観に範囲外の座標があります');
        }
        return LatLng(y, x);
      }).toList(growable: false);
    }

    final land = <_Patch>[
      for (final polygon in data['land'] as List)
        _Patch([for (final r in polygon as List) ring(r)]),
    ];
    if (land.isEmpty) throw const FormatException('陸域データが空です');
    List<_Patch> structures(String key) => [
          for (final polygon in data[key] as List) _Patch([ring(polygon)])
        ];
    return RiverLandscape._(
        extent, land, structures('bridges'), structures('works'));
  }

  /// 地面を一つのパスで塗り、250m区画の継ぎ目と内側の水面を保つ。
  void paintLand(Canvas canvas, RiverCamera camera) {
    final ground = Path()..fillType = PathFillType.evenOdd;
    for (final patch in _land) {
      if (patch.visible(camera)) patch.append(ground, camera, 0);
    }
    final paint = Paint()
      ..shader = Gradient.linear(
          Offset(camera.center.dx, camera.horizonY),
          camera.center,
          const [Color(0xffdce8e8), Color(0xffb4cdbd), Color(0xff99baa7)],
          const [0, .46, 1]);
    canvas.drawPath(ground, paint);
  }

  /// 水面からの高さは景観用の仮定値。橋面と低い工作物を異なる明度で描く。
  void paintStructures(Canvas canvas, RiverCamera camera) {
    final paint = Paint();
    for (final (patches, z, color) in [
      (_works, 1.0, const Color(0xffb0c4ca)),
      (_bridges, 5.0, const Color(0xffe0e9ed)),
    ]) {
      for (final patch in patches) {
        if (!patch.visible(camera)) continue;
        final path = Path();
        patch.append(path, camera, z - 1);
        canvas.drawPath(
            path,
            paint
              ..style = PaintingStyle.fill
              ..color = const Color(0xff587785));
        path.reset();
        patch.append(path, camera, z);
        canvas.drawPath(
            path,
            paint
              ..style = PaintingStyle.fill
              ..color = color);
        canvas.drawPath(
            path,
            paint
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1
              ..color = const Color(0xff698392));
      }
    }
  }
}

/// 外接円で遠方とカメラ背面の区画を省き、見える区画だけを透視投影する。
class _Patch {
  _Patch(this.rings) {
    if (rings.isEmpty) throw const FormatException('外形が空です');
    final first = rings.first.first;
    final origin = Offset(first.longitude, first.latitude);
    var bounds = Rect.fromPoints(origin, origin);
    for (final p in rings.first.skip(1)) {
      final here = Offset(p.longitude, p.latitude);
      bounds = bounds.expandToInclude(Rect.fromPoints(here, here));
    }
    center = LatLng(bounds.center.dy, bounds.center.dx);
    // 緯度経度の双方に赤道での上限を使い、境界付近も候補に含める。
    radius = 56000 *
        math.sqrt(bounds.width * bounds.width + bounds.height * bounds.height);
  }

  final List<List<LatLng>> rings;
  late final LatLng center;
  late final double radius;

  bool visible(RiverCamera camera) {
    final at = camera.relative(center);
    final distance = structureRadiusKm * 1000 + radius;
    return at.distanceSquared <= distance * distance &&
        camera.inFrustum(at, radius);
  }

  void append(Path path, RiverCamera camera, double height) {
    const near = 3.0;
    for (final ring in rings) {
      var start = camera.relative(ring.last);
      var d = camera.depthAt(start.dy, height);
      final points = <Offset>[];
      for (final vertex in ring) {
        final end = camera.relative(vertex);
        final next = camera.depthAt(end.dy, height);
        if ((d < near) != (next < near)) {
          final edge = Offset.lerp(start, end, (near - d) / (next - d))!;
          points.add(camera.local(edge.dx, edge.dy, height));
        }
        if (next >= near) points.add(camera.local(end.dx, end.dy, height));
        start = end;
        d = next;
      }
      if (points.length >= 3) path.addPolygon(points, true);
    }
  }
}
