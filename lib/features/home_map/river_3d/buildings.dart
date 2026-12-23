import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'banks.dart' show bankTopMeters;
import 'camera.dart';
import 'structures.dart' show structureRadiusKm;

const _north = 111319.49079327358;
final _east = _north * math.cos(36.08 * math.pi / 180);
const _tileSize = 128.0;
// 街区の半対角線に、原点と自艇位置の経度縮尺の差を見込む。
const _tileRadius = 92.0;
const _range = structureRadiusKm * 1000.0;

typedef RiverBuilding = ({
  Offset center,
  Offset along,
  Offset across,
  double height,
  bool pitched,
  double distance,
});

/// 岸の建物は景観専用。元の輪郭から作った矩形を端末内で読み込む。
class RiverBuildings {
  RiverBuildings._(this._data, this._tiles);
  final ByteData _data;
  final List<_Tile> _tiles;
  static Future<RiverBuildings>? _pending;
  static RiverBuildings? _cached;
  static RiverBuildings? get cached => _cached;
  static Future<RiverBuildings> load() =>
      _pending ??= _load().then((town) => _cached = town);

  static Future<RiverBuildings> _load() async {
    try {
      final data = await rootBundle.load('assets/data/river_buildings.bin');
      return await compute(decode, data, debugLabel: 'river buildings');
    } catch (error) {
      debugPrint('沿岸建物の読み込みを省略しました。$error');
      return RiverBuildings._(ByteData(0), const []);
    }
  }

  int get count => _tiles.fold(0, (total, tile) => total + tile.all.length);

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
    for (final tile in _tiles) {
      final dx = (tile.x - x) * scale, dy = tile.y - y;
      final d2 = dx * dx + dy * dy;
      if (d2 > (_range + _tileRadius) * (_range + _tileRadius) ||
          !camera.inFrustum(camera.orient(dx, dy), _tileRadius + tile.radius)) {
        continue;
      }
      final candidates = d2 < 320 * 320
          ? tile.all
          : d2 < 1000 * 1000
              ? tile.mid.values
              : [tile.far];
      for (final i in candidates) {
        final east = (_data.getInt16(i, Endian.little) / 4 - x) * scale;
        final north = _data.getInt16(i + 2, Endian.little) / 4 - y;
        final meters2 = east * east + north * north;
        if (meters2 > _range * _range) continue;
        final length = _data.getUint16(i + 4, Endian.little) / 10;
        final width = _data.getUint16(i + 6, Endian.little) / 10;
        final center = camera.orient(east, north);
        if (!camera.inFrustum(center, length * .71)) continue;
        final a = _data.getUint16(i + 8, Endian.little) * math.pi / 18000;
        final c = math.cos(a), s = math.sin(a);
        final along = camera.orient(c * scale, s) * (length / 2);
        final across = camera.orient(-s * scale, c) * (width / 2);
        final h = _data.getUint16(i + 10, Endian.little) / 10;
        final area = length * width;
        final height = h > 0
            ? math.min(h, 25.0)
            : area < 200
                ? 6.5
                : area < 800
                    ? 8.0
                    : 12.0;
        if (!camera.canProject(center.dy + along.dy.abs() + across.dy.abs(),
            height + bankTopMeters)) {
          continue;
        }
        result.add((
          center: center,
          along: along,
          across: across,
          height: height,
          pitched: area < 200 && height > 1.7,
          distance: math.sqrt(meters2)
        ));
      }
    }
    return result..sort((a, b) => a.center.dy.compareTo(b.center.dy));
  }
}

class _Tile {
  _Tile(this.x, this.y);
  final double x, y;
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
