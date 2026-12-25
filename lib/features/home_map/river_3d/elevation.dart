import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import 'banks.dart' show bankTopMeters;
import 'camera.dart';

const _meter = 6378137 * math.pi / 180;
const _missing = -32768;
// 景観用の基準水位。地物の標高から差し引いて水面を高さ0に置く。
const _water = 1.0;

class _Grid {
  _Grid(this.data, this.offset) {
    if (data.lengthInBytes < offset + 36) {
      throw const FormatException('標高ヘッダが不完全です');
    }
    cols = data.getUint16(offset, Endian.little);
    rows = data.getUint16(offset + 2, Endian.little);
    double value(int i) => data.getFloat64(offset + 4 + i * 8, Endian.little);
    west = value(0);
    south = value(1);
    dx = value(2);
    dy = value(3);
    if (cols < 2 ||
        rows < 2 ||
        end > data.lengthInBytes ||
        !west.isFinite ||
        !south.isFinite ||
        west.abs() > 180 ||
        south.abs() > 90 ||
        !dx.isFinite ||
        !dy.isFinite ||
        dx < .000001 ||
        dy < .000001 ||
        dx > .1 ||
        dy > .1) {
      throw const FormatException('標高の範囲または間隔が不正です');
    }
  }
  final ByteData data;
  final int offset;
  late final int cols, rows;
  late final double west, south, dx, dy;
  int get end => offset + 36 + 2 * cols * rows;
  int read(int i) => data.getInt16(offset + 36 + 2 * i, Endian.little);

  double? sample(double x, double y) {
    if (x < -1e-7 || y < -1e-7 || x > cols - 1 + 1e-7 || y > rows - 1 + 1e-7) {
      return null;
    }
    final i = x.floor().clamp(0, cols - 2);
    final j = y.floor().clamp(0, rows - 2);
    final u = (x - i).clamp(0.0, 1.0), v = (y - j).clamp(0.0, 1.0);
    final a = j * cols + i;
    var sum = 0.0, weight = 0.0;
    void add(int index, double w) {
      final z = read(index);
      if (z == _missing) return;
      sum += z * w;
      weight += w;
    }

    add(a, (1 - u) * (1 - v));
    add(a + 1, u * (1 - v));
    add(a + cols, (1 - u) * v);
    add(a + cols + 1, u * v);
    return weight < 1e-8 ? null : sum / (weight * 10);
  }

  double? at(LatLng p) =>
      sample((p.longitude - west) / dx, (p.latitude - south) / dy);
}

/// 地理院の標高格子。建物と道路は同じ地点で同じ地盤高を使う。
class RiverElevation {
  RiverElevation._(this._near, this._far);
  final _Grid _near, _far;
  _Panorama? _last;

  static RiverElevation decode(ByteData data) {
    if (data.lengthInBytes < 4 || data.getUint32(0) != 0x52454c31) {
      throw const FormatException('REL1標高データの形式が異なります');
    }
    final near = _Grid(data, 4);
    final far = _Grid(data, near.end);
    if (far.end != data.lengthInBytes) {
      throw const FormatException('標高データ長が一致しません');
    }
    return RiverElevation._(near, far);
  }

  double? meters(LatLng p) => _near.at(p) ?? _far.at(p);

  double Function(Offset) groundFor(RiverCamera camera) {
    final origin = camera.origin;
    final e = camera.orient(1, 0), n = camera.orient(0, 1);
    final ew = _meter * math.cos(origin.latitude * math.pi / 180);
    double Function(Offset p) sampler(
        _Grid grid, double Function(Offset)? fallback) {
      final x0 = (origin.longitude - grid.west) / grid.dx;
      final y0 = (origin.latitude - grid.south) / grid.dy;
      final east = e / (ew * grid.dx), north = n / (_meter * grid.dy);
      return (p) {
        final z = grid.sample(x0 + east.dx * p.dx + east.dy * p.dy,
            y0 + north.dx * p.dx + north.dy * p.dy);
        if (z == null) return fallback?.call(p) ?? bankTopMeters;
        return math.max(bankTopMeters, z - _water);
      };
    }

    return sampler(_near, sampler(_far, null));
  }

  /// 遠くの地形は方位ごとの稜線で描く。艇が回頭したら新しい視野だけを検索する。
  void paintRidges(Canvas canvas, RiverCamera camera) {
    if (camera.horizonY <= 0) return;
    final origin = camera.origin;
    if (_last == null ||
        camera.relative(_last!.origin).distanceSquared > 24 * 24) {
      _last = _Panorama(origin);
    }
    _last!.paint(canvas, camera, _near, _far);
  }
}

const _rays = 720;
const _angle = 2 * math.pi / _rays;
typedef _Summit = ({double distance, double height});

class _Panorama {
  _Panorama(this.origin);
  final LatLng origin;
  final _ridges = List<List<_Summit>?>.filled(_rays, null);

  List<_Summit> _trace(double bearing, _Grid near, _Grid far) {
    final east = math.sin(bearing) /
        (_meter * math.cos(origin.latitude * math.pi / 180));
    final north = math.cos(bearing) / _meter;
    _Summit ridge(_Grid grid, int start, int stop, int step) {
      final x0 = (origin.longitude - grid.west) / grid.dx;
      final y0 = (origin.latitude - grid.south) / grid.dy;
      final dx = east / grid.dx, dy = north / grid.dy;
      var best = -double.infinity;
      double z = 0, range = stop.toDouble();
      for (int d = start; d <= stop; d += step) {
        final x = (x0 + d * dx).round(), y = (y0 + d * dy).round();
        if (x < 0 || y < 0 || x >= grid.cols || y >= grid.rows) break;
        final alt = grid.read(y * grid.cols + x);
        if (alt == _missing) continue;
        // 地球の曲率を補正し、標準視点（水面上約14m）から仰角が最大の点を残す。
        final height = alt * .1 - _water - d * d / (2 * 6378137);
        final slope = (height - 14) / d;
        if (slope > best) {
          best = slope;
          z = height;
          range = d.toDouble();
        }
      }
      return (distance: range, height: z);
    }

    return [
      ridge(far, 10000, 25000, 200),
      ridge(far, 3000, 10000, 200),
      ridge(near, 320, 3000, 40)
    ];
  }

  void paint(Canvas canvas, RiverCamera camera, _Grid near, _Grid far) {
    final horizon = camera.horizonY;
    final direction =
        math.atan2(-camera.orient(1, 0).dy, -camera.orient(0, 1).dy);
    final paths = [Path(), Path(), Path()];
    final mid = (direction / _angle).round();
    final half = (camera.horizontalHalfAngle / _angle).ceil() + 2;
    for (int i = mid - half; i <= mid + half; i++) {
      final angle = i * _angle;
      final summits = _ridges[i % _rays] ??= _trace(angle, near, far);
      final x = math.sin(angle - direction), y = -math.cos(angle - direction);
      for (int k = 0; k < paths.length; k++) {
        final top = summits[k];
        final p = camera.local(x * top.distance, y * top.distance, top.height);
        if (i == mid - half) paths[k].moveTo(p.dx, horizon);
        paths[k].lineTo(p.dx, math.min(p.dy, horizon));
        if (i == mid + half) {
          paths[k]
            ..lineTo(p.dx, horizon)
            ..close();
        }
      }
    }
    const colors = [Color(0xffb4cbd4), Color(0xff9cbabc), Color(0xff91b1a4)];
    final paint = Paint();
    for (int k = 0; k < paths.length; k++) {
      canvas.drawPath(paths[k], paint..color = colors[k]);
    }
  }
}
