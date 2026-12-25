part of 'buildings.dart';

// 航路中心線から200mの建物を収録。自艇から120m以内だけ原形を投影する。
const _detailRange = 120.0;

class _FootprintTile {
  _FootprintTile(this.center, this.items);
  final Offset center;
  final List<_Footprint> items;
  late final radius =
      _tileRadius + items.fold(0.0, (r, b) => math.max(r, b.radius));

  /// RFT2は区画中心からの東北距離をcmで格納する。読込時にRBL1の座標へそろえる。
  static List<_FootprintTile> decode(ByteData bytes) {
    const le = Endian.little;
    const error = FormatException('沿岸建物の輪郭データに誤りがあります');
    if (bytes.lengthInBytes < 44 || bytes.getUint32(0) != 0x52465432) {
      throw error;
    }
    final count = bytes.getUint32(4, le);
    final west = (bytes.getFloat64(8, le) - 140.2) * _east;
    final south = (bytes.getFloat64(16, le) - 36.08) * _north;
    final sx = _east / bytes.getFloat64(24, le);
    final sy = _north / bytes.getFloat64(32, le);
    final grid = bytes.getUint16(40, le);
    final blocks = bytes.getUint16(42, le);
    final start = 44 + blocks * 8;
    if (!west.isFinite ||
        !south.isFinite ||
        !(sx > .99 && sx < 1.01 && sy > .99 && sy < 1.01) ||
        grid != _tileSize ||
        blocks == 0 ||
        blocks > count ||
        count > 65536 ||
        start + 17 * count > bytes.lengthInBytes) {
      throw error;
    }
    final tiles = <_FootprintTile>[];
    final seen = Uint8List(count);
    var cursor = start, total = 0;
    for (int pos = 44; pos < start; pos += 8) {
      final cx = (bytes.getUint8(pos) + .5) * grid;
      final cy = (bytes.getUint8(pos + 1) + .5) * grid;
      final center = Offset(west + cx * sx, south + cy * sy);
      final n = bytes.getUint16(pos + 2, le);
      if (n == 0 || bytes.getUint32(pos + 4, le) != cursor - start) throw error;
      final items = <_Footprint>[];
      for (int i = 0; i < n; i++) {
        if (cursor + 3 > bytes.lengthInBytes) throw error;
        final id = bytes.getUint16(cursor, le);
        final ringCount = bytes.getUint8(cursor + 2);
        if (id >= count || seen[id] != 0 || ringCount == 0) throw error;
        seen[id] = 1;
        cursor += 3;
        final rings = <List<Offset>>[];
        var area = 0.0;
        for (int j = 0; j < ringCount; j++) {
          if (cursor + 2 > bytes.lengthInBytes) throw error;
          final size = bytes.getUint16(cursor, le);
          cursor += 2;
          if (size < 3 || cursor + size * 4 > bytes.lengthInBytes) throw error;
          final ring = List<Offset>.generate(size, (k) {
            final u = bytes.getInt16(cursor, le);
            final v = bytes.getInt16(cursor + 2, le);
            cursor += 4;
            return center + Offset(u * sx / 100, v * sy / 100);
          }, growable: false);
          var twice = 0.0;
          var last = ring.last;
          for (final p in ring) {
            twice += last.dx * p.dy - last.dy * p.dx;
            last = p;
          }
          if (twice == 0 || !twice.isFinite) throw error;
          // 東北平面で外周を反時計回り、内庭を時計回りにして壁の表裏をそろえる。
          final exterior = j == 0;
          area += (exterior ? 1 : -1) * twice.abs() / (2 * sx * sy);
          rings.add((twice > 0) == exterior
              ? ring
              : ring.reversed.toList(growable: false));
        }
        if (area <= 0) throw error;
        final item = _Footprint(rings, area);
        if ((item.bounds.center - center).distance > _tileRadius) throw error;
        items.add(item);
      }
      total += n;
      tiles.add(_FootprintTile(center, items));
    }
    if (total != count || cursor != bytes.lengthInBytes) throw error;
    return tiles;
  }

  void append(RiverCamera camera, double x, double y, double scale,
      List<RiverBuilding> result, List<Rect> covers) {
    Offset local(Offset p) => camera.orient((p.dx - x) * scale, p.dy - y);
    final at = local(center);
    const reach = _detailRange + _tileRadius;
    if (at.distanceSquared > reach * reach || !camera.inFrustum(at, radius)) {
      return;
    }
    for (final item in items) {
      final b = item.bounds;
      final p = local(b.center);
      if (p.distanceSquared > _detailRange * _detailRange ||
          !camera.inFrustum(p, item.radius)) {
        continue;
      }
      final rings = [
        for (final ring in item.rings) ring.map(local).toList(growable: false)
      ];
      if (rings.first
          .any((v) => !camera.canProject(v.dy, item.height + bankTopMeters))) {
        continue;
      }
      covers.add(b);
      result.add(RiverBuilding(
        center: p,
        along: camera.orient(b.width * scale / 2, 0),
        across: camera.orient(0, b.height / 2),
        height: item.height,
        pitched: item.pitched,
        distance: p.distance,
        rings: rings,
      ));
    }
  }
}

class _Footprint {
  _Footprint(this.rings, double area) : height = _viewHeight(area) {
    final corners = rings.first;
    var box = Rect.fromPoints(corners.last, corners.first);
    for (final p in corners) {
      box = box.expandToInclude(Rect.fromPoints(p, p));
    }
    bounds = box;
    radius = .51 * math.sqrt(box.width * box.width + box.height * box.height);
    // 凹形や中庭のある棟は、輪郭内で納まる陸屋根にする。
    pitched = area < 200 && rings.length == 1 && _convexQuad(corners);
    if (pitched &&
        (corners[1] - corners[0]).distanceSquared <
            (corners[2] - corners[1]).distanceSquared) {
      // 切妻・寄棟屋根の棟を長い辺に沿わせる。
      rings[0] = [corners[1], corners[2], corners[3], corners[0]];
    }
  }

  final List<List<Offset>> rings;
  final double height;
  late final Rect bounds;
  late final double radius;
  late final bool pitched;

  static bool _convexQuad(List<Offset> p) {
    if (p.length != 4) return false;
    for (int i = 0; i < 4; i++) {
      final a = p[(i + 1) % 4] - p[i];
      final b = p[(i + 2) % 4] - p[(i + 1) % 4];
      if (a.dx * b.dy <= b.dx * a.dy) return false;
    }
    return true;
  }
}
