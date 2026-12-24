import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'banks.dart' show bankTopMeters;
import 'camera.dart';
import 'structures.dart' show structureRadiusKm;

part 'building_footprints.dart';

const _north = 111319.49079327358;
final _east = _north * math.cos(36.08 * math.pi / 180);
const _tileSize = 128.0;
// 街区の半対角線に、原点と自艇位置の経度縮尺の差を見込む。
const _tileRadius = 92.0;
const _range = structureRadiusKm * 1000.0;

class RiverBuilding {
  const RiverBuilding({
    required this.center,
    required this.along,
    required this.across,
    required this.height,
    required this.pitched,
    required this.distance,
    this.rings,
  });
  final Offset center, along, across;
  final double height, distance;
  final bool pitched;
  final List<List<Offset>>? rings;
}

/// 岸の建物は景観専用。近くの実形状と遠くの代表矩形を一度だけ読み込む。
class RiverBuildings {
  RiverBuildings._(this._data, this._tiles, [this._details = const []]);
  final ByteData _data;
  final List<_Tile> _tiles;
  final List<_FootprintTile> _details;
  static Future<RiverBuildings>? _pending;
  static RiverBuildings? _cached;
  static RiverBuildings? get cached => _cached;
  static Future<RiverBuildings> load() =>
      _pending ??= _load().then((town) => _cached = town);

  static Future<RiverBuildings> _load() async {
    Future<ByteData?> read(String name) async {
      try {
        return await rootBundle.load('assets/data/$name.bin');
      } catch (error) {
        debugPrint('沿岸建物の $name を省略しました。$error');
        return null;
      }
    }

    final layers =
        await Future.wait([read('river_buildings'), read('river_footprints')]);
    return compute(decodeLayers, (layers[0], layers[1]),
        debugLabel: 'river buildings');
  }

  @visibleForTesting
  static RiverBuildings decodeLayers((ByteData?, ByteData?) layers) {
    final (rectangles, footprints) = layers;
    List<_FootprintTile> details = const [];
    try {
      if (footprints != null) details = _FootprintTile.decode(footprints);
    } on FormatException catch (error) {
      debugPrint('建物の近景に代表矩形を使います。$error');
    }
    try {
      if (rectangles != null) {
        final town = decode(rectangles);
        return RiverBuildings._(town._data, town._tiles, details);
      }
    } on FormatException catch (error) {
      debugPrint('沿岸建物の代表矩形を省略しました。$error');
    }
    return RiverBuildings._(ByteData(0), const [], details);
  }

  int get count => _tiles.fold(0, (total, tile) => total + tile.all.length);
  int get footprintCount =>
      _details.fold(0, (total, tile) => total + tile.items.length);

  /// RBL1 の原点は北緯36.08度・東経140.2度。座標は25cm、寸法は10cm単位。
  static RiverBuildings decode(ByteData data) {
    if (data.lengthInBytes < 8 ||
        data.getUint32(0) != 0x52424c31 ||
        data.getUint32(4, Endian.little) * 12 + 8 != data.lengthInBytes) {
      throw const FormatException('沿岸建物の形式または件数に誤りがあります');
    }
    final tiles = <(int, int), _Tile>{};
    for (int i = 8; i < data.lengthInBytes; i += 12) {
      final x = data.getInt16(i, Endian.little) / 4;
      final y = data.getInt16(i + 2, Endian.little) / 4;
      final length = data.getUint16(i + 4, Endian.little);
      final width = data.getUint16(i + 6, Endian.little);
      if (width == 0 ||
          length < width ||
          length > 2000 ||
          data.getUint16(i + 8, Endian.little) >= 18000) {
        throw const FormatException('沿岸建物の寸法または方位に誤りがあります');
      }
      final tx = (x / _tileSize).floor(), ty = (y / _tileSize).floor();
      final tile = tiles.putIfAbsent(
          (tx, ty), () => _Tile((tx + .5) * _tileSize, (ty + .5) * _tileSize));
      final cell = (x / 32).floor() % 4 + 4 * ((y / 32).floor() % 4);
      tile.add(i, cell, length * width, length / 10);
    }
    return RiverBuildings._(data, tiles.values.toList(growable: false));
  }

  /// 近景は全棟、中景は32m、遠景は128mの各区画で最大の建物を残す。
  /// 区画を地面に固定し、艇の回頭による代表棟の入れ替わりを抑える。
  List<RiverBuilding> visible(RiverCamera camera) {
    final x = (camera.origin.longitude - 140.2) * _east;
    final y = (camera.origin.latitude - 36.08) * _north;
    final scale =
        math.cos(camera.origin.latitude * math.pi / 180) * _north / _east;
    final result = <RiverBuilding>[];
    final covers = <Rect>[];
    for (final tile in _details) {
      tile.append(camera, x, y, scale, result, covers);
    }
    final covered =
        covers.isEmpty ? null : covers.reduce((a, b) => a.expandToInclude(b));
    // 135%拡大時の密度を基準に、縮小時は建物が小さく映る手前の区画から間引く。
    final lod = math.min(1.0, camera.zoom / 1.35);
    final near = 320 * lod, middle = 1000 * lod;
    for (final tile in _tiles) {
      final dx = (tile.x - x) * scale, dy = tile.y - y;
      final d2 = dx * dx + dy * dy;
      if (d2 > (_range + _tileRadius) * (_range + _tileRadius) ||
          !camera.inFrustum(camera.orient(dx, dy), _tileRadius + tile.radius)) {
        continue;
      }
      final candidates = d2 < near * near
          ? tile.all
          : d2 < middle * middle
              ? tile.mid.values
              : [tile.far];
      final checkOverlap = covered != null && covered.overlaps(tile.bounds);
      for (final i in candidates) {
        final mx = _data.getInt16(i, Endian.little) / 4;
        final my = _data.getInt16(i + 2, Endian.little) / 4;
        final east = (mx - x) * scale;
        final north = my - y;
        final meters2 = east * east + north * north;
        if (meters2 > _range * _range) continue;
        final length = _data.getUint16(i + 4, Endian.little) / 10;
        final width = _data.getUint16(i + 6, Endian.little) / 10;
        final center = camera.orient(east, north);
        if (!camera.inFrustum(center, length * .71)) continue;
        final a = _data.getUint16(i + 8, Endian.little) * math.pi / 18000;
        final c = math.cos(a), s = math.sin(a);
        if (checkOverlap) {
          // 同じ建物の中心が二つの地図でずれていても、切替距離をまたぐ重なりを除く。
          final box = Rect.fromCenter(
            center: Offset(mx, my),
            width: c.abs() * length + s.abs() * width,
            height: s.abs() * length + c.abs() * width,
          );
          if (covers.any(box.overlaps)) continue;
        }
        final along = camera.orient(c * scale, s) * (length / 2);
        final across = camera.orient(-s * scale, c) * (width / 2);
        final h = _data.getUint16(i + 10, Endian.little) / 10;
        final area = length * width;
        final height = h > 0 ? math.min(h, 25.0) : _viewHeight(area);
        if (!camera.canProject(center.dy + along.dy.abs() + across.dy.abs(),
            height + bankTopMeters)) {
          continue;
        }
        result.add(RiverBuilding(
            center: center,
            along: along,
            across: across,
            height: height,
            pitched: area < 200 && height > 1.7,
            distance: math.sqrt(meters2)));
      }
    }
    return result..sort((a, b) => a.center.dy.compareTo(b.center.dy));
  }
}

double _viewHeight(double area) => area < 200
    ? 6.5
    : area < 800
        ? 8.0
        : 12.0;

class _Tile {
  _Tile(this.x, this.y);
  final double x, y;
  late final bounds =
      Rect.fromCircle(center: Offset(x, y), radius: _tileRadius + radius);
  final all = <int>[];
  final mid = <int, int>{};
  final _areas = <int, int>{};
  int far = 0, _largest = 0;
  double radius = 0;
  void add(int i, int cell, int area, double length) {
    all.add(i);
    radius = math.max(radius, length * .71);
    if (area > (_areas[cell] ?? 0)) {
      _areas[cell] = area;
      mid[cell] = i;
    }
    if (area > _largest) {
      _largest = area;
      far = i;
    }
  }
}
