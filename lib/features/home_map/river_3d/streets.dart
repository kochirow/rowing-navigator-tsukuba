import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'camera.dart';

/// 地理院の道路中心線から生成した景観用の道路面。96 m区画内はcm単位。
class RiverStreets {
  RiverStreets._(this._west, this._south, this._sx, this._sy, this._tiles);

  final double _west, _south, _sx, _sy;
  final List<_StreetTile> _tiles;
  static const _grid = 96;
  static const _radius = 69.0;

  static RiverStreets decode(ByteData data) {
    const le = Endian.little;
    const error = FormatException('沿岸道路のデータに誤りがあります');
    if (data.lengthInBytes < 40 ||
        data.getUint32(0) != 0x52535431 ||
        data.getUint16(36, le) != _grid) {
      throw error;
    }
    final west = data.getFloat64(4, le), south = data.getFloat64(12, le);
    final sx = data.getFloat64(20, le), sy = data.getFloat64(28, le);
    final n = data.getUint16(38, le);
    if (!(west.abs() <= 180 && south.abs() <= 90) ||
        !(sx > 89000 && sx < 91000 && sy > 111000 && sy < 112000) ||
        n == 0 ||
        40 + n * 18 > data.lengthInBytes) {
      throw error;
    }
    var at = 40;
    final tiles = <_StreetTile>[];
    for (int i = 0; i < n; i++) {
      if (at + 4 > data.lengthInBytes) throw error;
      final x = (data.getUint8(at) * _grid).toDouble();
      final y = (data.getUint8(at + 1) * _grid).toDouble();
      final count = data.getUint16(at + 2, le);
      if (count == 0) throw error;
      at += 4;
      final rings = <List<Offset>>[];
      for (int k = 0; k < count; k++) {
        if (at + 2 > data.lengthInBytes) throw error;
        final size = data.getUint16(at, le);
        at += 2;
        if (size < 3 || at + size * 4 > data.lengthInBytes) throw error;
        rings.add(List<Offset>.generate(size, (_) {
          final dx = data.getUint16(at, le), dy = data.getUint16(at + 2, le);
          if (dx > _grid * 100 || dy > _grid * 100) throw error;
          at += 4;
          return Offset(x + dx / 100, y + dy / 100);
        }, growable: false));
      }
      tiles.add(_StreetTile(Offset(x + _grid / 2, y + _grid / 2), rings));
    }
    if (at != data.lengthInBytes) throw error;
    return RiverStreets._(west, south, sx, sy, tiles);
  }

  /// 実際の陸面にクリップした範囲で、近景の街区だけを一括で塗る。
  void paint(
      Canvas canvas, RiverCamera camera, double Function(Offset) groundAt) {
    final x = (camera.origin.longitude - _west) * _sx;
    final y = (camera.origin.latitude - _south) * _sy;
    final sx = math.cos(camera.origin.latitude * math.pi / 180) * _sy / _sx;
    Offset local(Offset p) => camera.orient((p.dx - x) * sx, p.dy - y);
    const reach = 260 + _radius;
    Path? path;
    for (final tile in _tiles) {
      final dx = tile.center.dx - x, dy = tile.center.dy - y;
      if (dx * dx + dy * dy > reach * reach ||
          !camera.inFrustum(local(tile.center), _radius)) {
        continue;
      }
      path ??= Path()..fillType = PathFillType.evenOdd;
      for (final ring in tile.rings) {
        _append(path, camera, ring, local, groundAt);
      }
    }
    if (path == null) return;
    final paint = Paint()
      ..shader = Gradient.linear(
          camera.local(0, -260, 0),
          camera.center,
          const [Color(0x00e9ebe7), Color(0xc9e9ebe7), Color(0xfff2f0e9)],
          const [0, .33, 1]);
    canvas.drawPath(path, paint);
  }

  static void _append(Path path, RiverCamera camera, List<Offset> ring,
      Offset Function(Offset) local, double Function(Offset) groundAt) {
    const near = 3.0;
    var first = true;
    void vertex(Offset p, double z) {
      final q = camera.local(p.dx, p.dy, z);
      if (first) {
        path.moveTo(q.dx, q.dy);
        first = false;
      } else {
        path.lineTo(q.dx, q.dy);
      }
    }

    var a = local(ring.last);
    var h = groundAt(a), d = camera.depthAt(a.dy, h);
    for (final v in ring) {
      final b = local(v);
      final z = groundAt(b), next = camera.depthAt(b.dy, z);
      if ((d < near) != (next < near)) {
        final t = (near - d) / (next - d);
        vertex(Offset.lerp(a, b, t)!, h + (z - h) * t);
      }
      if (next >= near) vertex(b, z);
      a = b;
      h = z;
      d = next;
    }
    if (!first) path.close();
  }
}

class _StreetTile {
  _StreetTile(this.center, this.rings);
  final Offset center;
  final List<List<Offset>> rings;
}
