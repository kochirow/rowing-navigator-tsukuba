import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;

import '../../../types/boat_type.dart';
import 'shell.dart';

typedef ShellDepth = double Function(
    double right, double forward, double height);

/// Blenderの艇と漕手を左右・高さ・艇首方向のメートル座標で保持する。
class ShellMesh {
  ShellMesh._(this._positions, this._normals, this._tones, this._triangles);

  final Float32List _positions, _normals;
  final Uint8List _tones;
  final Uint16List _triangles;
  int get vertexCount => _tones.length;
  int get triangleCount => _triangles.length ~/ 3;

  static const _files = {
    BoatType.r_1x: 'assets/data/single_scull.mesh',
    BoatType.r_4p: 'assets/data/coxed_four.mesh',
  };
  static Future<Map<BoatType, ShellMesh>>? _pending;
  static Map<BoatType, ShellMesh> _loaded = const {};
  static Map<BoatType, ShellMesh> get cached => _loaded;
  static Future<Map<BoatType, ShellMesh>> load() => _pending ??= _load();

  static Future<Map<BoatType, ShellMesh>> _load() async {
    final models = <BoatType, ShellMesh>{};
    for (final asset in _files.entries) {
      try {
        models[asset.key] = decode(await rootBundle.load(asset.value));
      } catch (e) {
        debugPrint('${asset.key.displayLabel}の簡易艇体を使用します。$e');
      }
    }
    return _loaded = Map.unmodifiable(models);
  }

  static ShellMesh decode(ByteData data) {
    const le = Endian.little;
    if (data.lengthInBytes < 12 || data.getUint32(0) != 0x52495631) {
      throw const FormatException('艇モデルの形式が異なります');
    }
    final n = data.getUint32(4, le), count = data.getUint32(8, le);
    if (n < 3 ||
        n > 65535 ||
        count == 0 ||
        data.lengthInBytes != 12 + n * 16 + count * 6) {
      throw const FormatException('艇モデルのサイズが不正です');
    }
    final pos = Float32List(n * 3), normal = Float32List(n * 3);
    final tones = Uint8List(n);
    for (var i = 0; i < n; i++) {
      final offset = 12 + i * 16;
      tones[i] = data.getUint8(offset + 12);
      for (var j = 0; j < 3; j++) {
        final v = data.getFloat32(offset + 4 * j, le);
        if (!v.isFinite || v.abs() > 10) {
          throw const FormatException('艇の頂点座標が範囲外です');
        }
        pos[3 * i + j] = v;
        normal[3 * i + j] = (data.getUint8(offset + 13 + j) - 128) / 127;
      }
    }
    final indices = Uint16List(count * 3);
    for (var i = 0; i < indices.length; i++) {
      final index = data.getUint16(12 + n * 16 + i * 2, le);
      if (index >= n) throw const FormatException('艇の面が存在しない頂点を参照しています');
      indices[i] = index;
    }
    return ShellMesh._(pos, normal, tones, indices);
  }

  /// 各頂点を岸・水面と同じ局所座標に移し、面の奥行き順に一括描画する。
  void draw(
      Canvas canvas, ShellProjector project, ShellDepth depth, Offset axis) {
    final screen = Float32List(vertexCount * 2);
    final tones = Int32List(vertexCount);
    final depths = Float32List(vertexCount);
    var far = double.negativeInfinity, near = double.infinity;
    var bow = 0.0, stern = 0.0;
    var left = double.infinity, top = double.infinity;
    var right = double.negativeInfinity, bottom = double.negativeInfinity;
    // 画面左上からの柔らかい光。艇の回転に合わせて法線も回転する。
    final lx = -.48 * axis.dy - .27 * axis.dx;
    final lz = -.48 * axis.dx + .27 * axis.dy;
    for (var i = 0; i < vertexCount; i++) {
      final j = i * 3;
      final x = _positions[j],
          up = _positions[j + 1].clamp(0.0, double.infinity),
          forward = _positions[j + 2];
      if (forward > bow) bow = forward;
      if (forward < stern) stern = forward;
      final d = depth(x, forward, up);
      if (d < 2 || !d.isFinite) return;
      if (d < near) near = d;
      if (d > far) far = d;
      depths[i] = d;
      final p = project(x, forward, up);
      if (p.dx < left) left = p.dx;
      if (p.dx > right) right = p.dx;
      if (p.dy < top) top = p.dy;
      if (p.dy > bottom) bottom = p.dy;
      screen[2 * i] = p.dx;
      screen[2 * i + 1] = p.dy;
      final light =
          lx * _normals[j] + .835 * _normals[j + 1] + lz * _normals[j + 2];
      final shade = (_tones[i] * (.73 + .33 * light)).round().clamp(0, 255);
      tones[i] = 0xff000000 | (0x010101 * shade);
    }
    final bounds = Rect.fromLTRB(left.floorToDouble(), top.floorToDouble(),
            right.ceilToDouble(), bottom.ceilToDouble())
        .inflate(1);
    if (!bounds.isFinite ||
        bounds.isEmpty ||
        !bounds.overlaps(canvas.getLocalClipBounds())) {
      return;
    }
    // 水面との接線を同じカメラで描き、白い甲板と水面の境を残す。
    final width = (bow - stern) > 10 ? .245 : .164;
    final contact = Path()
      ..addPolygon([
        for (final sign in [-1, 1])
          for (var k = -10; k <= 10; k++)
            project(sign * width * (1 - k * k / 100),
                (bow + stern) / 2 + sign * k * (bow - stern) / 20, 0),
      ], true);
    canvas.drawPath(
        contact,
        Paint()
          ..color = const Color(0x76091e2f)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeJoin = StrokeJoin.round);
    final triangles = Vertices.raw(VertexMode.triangles, screen,
        colors: tones, indices: _farToNear(screen, depths, near, far));
    try {
      // 水面の背景と分けて艇だけを高解像度で描き、細いシャフトの欠けを抑える。
      const samples = 4;
      if (bounds.longestSide > 256) {
        canvas.drawVertices(triangles, BlendMode.dst, Paint());
        return;
      }
      final recorder = PictureRecorder();
      Canvas(recorder)
        ..scale(samples.toDouble())
        ..translate(-bounds.left, -bounds.top)
        ..drawVertices(triangles, BlendMode.dst, Paint());
      final picture = recorder.endRecording();
      try {
        final image = picture.toImageSync(
            bounds.width.toInt() * samples, bounds.height.toInt() * samples);
        try {
          canvas.drawImageRect(
              image,
              Rect.fromLTWH(
                  0, 0, image.width.toDouble(), image.height.toDouble()),
              bounds,
              Paint()..filterQuality = FilterQuality.medium);
        } finally {
          image.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      triangles.dispose();
    }
  }

  /// 三角形の重心を奥から手前へ並べる。深度を2048区間に分け線形時間で処理する。
  Uint16List _farToNear(
      Float32List xy, Float32List d, double near, double far) {
    const levels = 2048;
    final bins = Uint32List(levels);
    final keys = Uint16List(triangleCount);
    final factor =
        (levels - 1) / (3 * (far - near).clamp(.001, double.infinity));
    for (var t = 0; t < keys.length; t++) {
      final j = t * 3;
      final a = 2 * _triangles[j],
          b = 2 * _triangles[j + 1],
          c = 2 * _triangles[j + 2];
      // 画面は下向きが正。背面を除き、薄い部品の裏面が上に出るのを防ぐ。
      if ((xy[b] - xy[a]) * (xy[c + 1] - xy[a + 1]) >=
          (xy[c] - xy[a]) * (xy[b + 1] - xy[a + 1])) {
        keys[t] = levels;
        continue;
      }
      final sum =
          d[_triangles[j]] + d[_triangles[j + 1]] + d[_triangles[j + 2]];
      final k = ((3 * far - sum) * factor).round().clamp(0, levels - 1);
      keys[t] = k;
      bins[k] += 3;
    }
    var offset = 0;
    for (var k = 0; k < levels; k++) {
      final size = bins[k];
      bins[k] = offset;
      offset += size;
    }
    final ordered = Uint16List(offset);
    for (var t = 0; t < keys.length; t++) {
      final k = keys[t];
      if (k == levels) continue;
      final j = 3 * t, p = bins[k];
      ordered[p] = _triangles[j];
      ordered[p + 1] = _triangles[j + 1];
      ordered[p + 2] = _triangles[j + 2];
      bins[k] += 3;
    }
    return ordered;
  }
}
