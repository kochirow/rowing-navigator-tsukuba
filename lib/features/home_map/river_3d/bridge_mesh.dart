import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import 'camera.dart';

/// Blender から出力した桜川の橋。平面の基準点と表示専用の高さを保持する。
class BridgeMesh {
  BridgeMesh._(this._anchors, this._origin, this._radius, this._xyz,
      this._colors, this._tones, this._quads, this._counts);

  final Int32List _anchors;
  final LatLng _origin;
  final double _radius;
  final Float32List _xyz;
  final List<Color> _colors;
  final Uint8List _tones;
  final List<Uint16List> _quads;
  final List<int> _counts;
  int get vertexCount => _tones.length;
  int get quadCount => _quads.last.length ~/ 4;
  int _level(double meters) => meters <= 110
      ? 2
      : meters <= 260
          ? 1
          : 0;
  int vertexCountAt(double meters) => _counts[_level(meters)];

  static Future<Map<String, BridgeMesh>>? _pending;
  static Map<String, BridgeMesh> _cached = const {};
  static Map<String, BridgeMesh> get cached => _cached;
  static Future<Map<String, BridgeMesh>> load() => _pending ??= _load();

  static Future<Map<String, BridgeMesh>> _load() async {
    try {
      return _cached =
          decode(await rootBundle.load('assets/data/river_bridges.mesh'));
    } catch (e) {
      debugPrint('登録輪郭で橋面を描画します。$e');
      return _cached;
    }
  }

  static Map<String, BridgeMesh> decode(ByteData data) {
    final reader = _Reader(data);
    final models = <String, BridgeMesh>{};
    if (reader.string(4) != 'RBR1') throw const FormatException('橋モデルの形式');
    final total = reader.byte();
    if (total < 1 || total > 32) throw const FormatException('橋の件数');
    for (var i = 0; i < total; i++) {
      final id = reader.string(reader.byte());
      if (!id.startsWith('bridge_') || models.containsKey(id)) {
        throw const FormatException('橋の識別子');
      }
      final anchors = Int32List(8);
      var lat = 0, lon = 0;
      for (var k = 0; k < 8; k += 2) {
        lat += anchors[k] = reader.coord();
        lon += anchors[k + 1] = reader.coord();
        if (anchors[k].abs() > 900000000 || anchors[k + 1].abs() > 1800000000) {
          throw const FormatException('橋の位置');
        }
      }
      final origin = LatLng(lat / 4e7, lon / 4e7);
      final nc = reader.byte(), nv = reader.index(), nf = reader.index();
      if (nc < 1 || nv < 4 || nv > 4096 || nf < 1 || nf > 4096) {
        throw const FormatException('橋の面数・頂点数');
      }
      final colors =
          List.generate(nc, (_) => Color(reader.coord().toUnsigned(32)));
      final xyz = Float32List(nv * 3), tones = Uint8List(nv);
      double radius2 = 0;
      for (var j = 0; j < nv; j++) {
        final x = reader.cm(), y = reader.cm(), z = reader.cm();
        xyz[3 * j] = x;
        xyz[3 * j + 1] = y;
        xyz[3 * j + 2] = z;
        radius2 = math.max(radius2, x * x + y * y);
        tones[j] = reader.byte();
        if (tones[j] >= nc || z < 0 || z > 25) {
          throw const FormatException('橋の頂点');
        }
      }
      // 頂点は粗いモデルの順に格納済み。各距離帯で使う面だけを読み込み時に選ぶ。
      final levels = List.generate(3, (_) => <int>[]);
      final counts = [0, 0, 0];
      for (var j = 0; j < nf; j++) {
        final level = reader.byte();
        if (level > 2) throw const FormatException('橋の詳細度');
        for (var k = 0; k < 4; k++) {
          final index = reader.index();
          if (index >= nv) throw const FormatException('橋の面の参照先');
          for (var d = level; d <= 2; d++) {
            levels[d].add(index);
            counts[d] = math.max(counts[d], index + 1);
          }
        }
      }
      if (counts[0] == 0 || counts[2] != nv) {
        throw const FormatException('橋の詳細度の範囲');
      }
      models[id] = BridgeMesh._(
          anchors,
          origin,
          math.sqrt(radius2) + 1,
          xyz,
          colors,
          tones,
          levels.map(Uint16List.fromList).toList(growable: false),
          counts);
    }
    if (reader.pos != data.lengthInBytes) {
      throw const FormatException('橋の末尾データ');
    }
    return Map.unmodifiable(models);
  }

  bool _matches(List<LatLng> points) {
    if (points.length != 5 || points.first != points.last) return false;
    for (var i = 0; i < 4; i++) {
      if ((points[i].latitude * 1e7).round() != _anchors[2 * i] ||
          (points[i].longitude * 1e7).round() != _anchors[2 * i + 1]) {
        return false;
      }
    }
    return true;
  }

  /// 登録位置を編集した橋は、次のモデル生成まで現在の輪郭を使う。
  bool draw(
      Canvas canvas, RiverCamera camera, List<LatLng> points, double meters) {
    if (!_matches(points)) return false;
    final o = camera.relative(_origin);
    if (!camera.inFrustum(o, _radius)) return true;
    final level = _level(meters);
    final n = _counts[level], faces = _quads[level];
    final alpha = (meters / 22).clamp(.06, 1.0);
    final haze = ((meters - 55) / 360).clamp(0.0, .89);
    final palette = [
      for (final c in _colors)
        Color.lerp(c, const Color(0xffdce8e8), haze)!
            .withValues(alpha: alpha)
            .toARGB32()
    ];
    final xy = Float32List(n * 2), tint = Int32List(n);
    // 近面をまたぐときだけ、水平方向の各辺を切り取る。
    final cuts = camera.depthAt(o.dy + _radius, 12) < 2;
    final local = cuts ? <Offset>[] : null;
    final east = camera.orient(1, 0), north = camera.orient(0, 1);
    for (var j = 0; j < n; j++) {
      final p = o + east * _xyz[3 * j] + north * _xyz[3 * j + 1];
      local?.add(p);
      final screen = camera.local(p.dx, p.dy, _xyz[3 * j + 2]);
      xy[2 * j] = screen.dx;
      xy[2 * j + 1] = screen.dy;
      tint[j] = palette[_tones[j]];
    }
    final indices = Uint16List(faces.length ~/ 4 * 6);
    var end = 0;
    for (var j = 0; j < faces.length; j += 4) {
      final a = faces[j], b = faces[j + 1], c = faces[j + 2], d = faces[j + 3];
      if (local != null) {
        bool behind(int k) => !camera.canProject(local[k].dy, _xyz[k * 3 + 2]);
        if (behind(a) || behind(b) || behind(c) || behind(d)) {
          _clip(canvas, camera, local, [a, b, c, d],
              Color(tint[a].toUnsigned(32)));
          continue;
        }
      }
      if ((xy[2 * b] - xy[2 * a]) * (xy[2 * c + 1] - xy[2 * a + 1]) >=
          (xy[2 * c] - xy[2 * a]) * (xy[2 * b + 1] - xy[2 * a + 1])) {
        continue;
      }
      indices[end++] = a;
      indices[end++] = b;
      indices[end++] = c;
      indices[end++] = a;
      indices[end++] = c;
      indices[end++] = d;
    }
    if (end > 0) {
      final v = Vertices.raw(VertexMode.triangles, xy,
          colors: tint, indices: Uint16List.sublistView(indices, 0, end));
      try {
        canvas.drawVertices(v, BlendMode.dst, Paint());
      } finally {
        v.dispose();
      }
    }
    return true;
  }

  void _clip(Canvas canvas, RiverCamera camera, List<Offset> local,
      List<int> ids, Color color) {
    final poly = <Offset>[];
    var a = ids.last;
    for (final b in ids) {
      final p = local[a], q = local[b];
      final h = _xyz[3 * a + 2], k = _xyz[3 * b + 2];
      final u = camera.depthAt(p.dy, h) - 2, v = camera.depthAt(q.dy, k) - 2;
      if ((u < 0) != (v < 0)) {
        final t = u / (u - v);
        final mid = Offset.lerp(p, q, t)!;
        poly.add(camera.local(mid.dx, mid.dy, h + (k - h) * t));
      }
      if (v >= 0) poly.add(camera.local(q.dx, q.dy, k));
      a = b;
    }
    if (poly.length >= 3) {
      final a = poly[1] - poly.first, b = poly[2] - poly.first;
      if (a.dx * b.dy < a.dy * b.dx) {
        canvas.drawPath(Path()..addPolygon(poly, true), Paint()..color = color);
      }
    }
  }
}

class _Reader {
  _Reader(this.data);
  final ByteData data;
  int pos = 0;
  int _take(int count) {
    final start = pos;
    pos += count;
    if (pos > data.lengthInBytes) throw const FormatException('橋データの中断');
    return start;
  }

  int byte() => data.getUint8(_take(1));
  int index() => data.getUint16(_take(2), Endian.little);
  int coord() => data.getInt32(_take(4), Endian.little);
  double cm() => data.getInt16(_take(2), Endian.little) / 100;
  String string(int n) =>
      ascii.decode(data.buffer.asUint8List(data.offsetInBytes + _take(n), n));
}
