import 'dart:math' as math;
import 'dart:ui';

import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

import '../../../config/map_style_config.dart';

/// 漕手が艇尾を向く局所座標。水平面の x は画面右、y は艇首側、z は水面からの高さ。
class RiverCamera {
  RiverCamera(
      {required this.origin,
      required double heading,
      required this.size,
      this.zoom = 1,
      LatLng? target,
      Rect? targetBounds})
      : _targetBounds = targetBounds ?? (Offset.zero & size).deflate(24),
        _baseHorizon = size.height >= size.width
            ? math.max(size.height * .225, (targetBounds?.top ?? 0) + 4)
            : size.height * .145,
        _right =
            Vector3(-math.cos(heading * _rad), math.sin(heading * _rad), 0),
        _ahead = Vector3(math.sin(heading * _rad), math.cos(heading * _rad), 0),
        _longitudeScale = _meter * math.cos(origin.latitude * _rad) {
    if (target != null) {
      final bounds = _targetBounds;
      final v = _meters(target);
      final x = _right.dot(v);
      final y = _ahead.dot(v);
      // 透視除算後の目標が左右の操作部と画面下端に重ならない最小距離。
      final room = x < 0 ? center.dx - bounds.left : bounds.right - center.dx;
      final scale = math.max(x.abs() / math.max(1, room),
          y * _sin / math.max(1, bounds.bottom - center.dy));
      // 低速時はカメラを近づけ、短い先読みでも艇首と矢尻の間に余白を作る。
      final vertical = y * _sin;
      final radius = math.sqrt(x * x + vertical * vertical);
      final focus = y * _cos + _baseFocal * radius / (size.height * .31);
      // 縦持ちで接近しすぎると対向レーンの艇とオールが左右に切れる。
      _distance = math.max(focus.clamp(_portrait ? 40.0 : 28.0, _distance),
          y * _cos + _baseFocal * _framingZoom * scale);
    }
  }

  final LatLng origin;
  final Size size;
  static const minZoom = .75, maxZoom = 3.5;
  // 135%まで目標点を含む従来の構図を固定し、さらに近づくときは画角を絞る。
  static const _framingZoom = 1.35;
  final Rect _targetBounds;
  final double zoom;
  final Vector3 _right, _ahead;
  final double _longitudeScale;
  static const _rad = math.pi / 180;
  static const _meter = 6378137.0 * _rad;
  // 4 m/s で6秒先の目標と、艇尾側の両岸が同時に入る距離。
  double _distance = 44.0;
  static const _near = 2.0;
  late final center = Offset(
      size.width * firstPersonLandscapeX, size.height * firstPersonSelfY);
  bool get _portrait => size.height >= size.width;
  // 縦向きでは横幅を基準に画角を決め、真横を通る対向艇も視野に入れる。
  late final _baseFocal = _portrait ? size.width * .54 : size.height * 1.25;
  final double _baseHorizon;
  // 艇・岸・構造物に同一の倍率を適用する。
  late final _focal = _baseFocal * zoom;
  late final horizontalHalfAngle =
      math.atan(math.max(center.dx, size.width - center.dx) / _focal);
  late final double horizonY = center.dy + (_baseHorizon - center.dy) * zoom;
  late final _pitch = math.atan2(center.dy - _baseHorizon, _baseFocal);
  late final _sin = math.sin(_pitch);
  late final _cos = math.cos(_pitch);

  Vector3 _meters(LatLng p) => Vector3(
      (p.longitude - origin.longitude) * _longitudeScale,
      (p.latitude - origin.latitude) * _meter,
      0);

  Offset relative(LatLng point) {
    final v = _meters(point);
    return orient(v.x, v.y);
  }

  double get distance => _distance;
  double depthAt(double forward, double height) =>
      _distance - forward * _cos - height * _sin;
  double depth(LatLng point) => depthAt(_ahead.dot(_meters(point)), 0);

  /// 自艇からの東・北方向の距離を、艇に固定した座標へ回転する。
  Offset orient(double east, double north) => Offset(
      _right.x * east + _right.y * north, _ahead.x * east + _ahead.y * north);

  /// 外接円を使い、画面の左右とカメラ背面の街区を投影前に省く。
  bool inFrustum(Offset p, double radius) {
    final depth = _distance - p.dy * _cos + radius;
    final half = math.max(center.dx, size.width - center.dx);
    return depth >= _near && p.dx.abs() <= radius + depth * half / _focal;
  }

  bool canProject(double forward, double height) =>
      depthAt(forward, height) >= _near;

  Offset? project(LatLng point, [double height = 0]) {
    final v = _meters(point);
    final forward = _ahead.dot(v);
    if (!canProject(forward, height)) return null;
    return local(_right.dot(v), forward, height);
  }

  Offset local(double right, double forward, double height) {
    final scale = _focal / math.max(_near, depthAt(forward, height));
    return center + Offset(right, forward * _sin - height * _cos) * scale;
  }

  Rect get guideBounds => _targetBounds.contains(center)
      ? _targetBounds
      : (Offset.zero & size).deflate(22);

  /// 目標点が表示範囲を越えたら、艇央から目標へ向かう半直線と枠の交点に矢尻を置く。
  ({Offset start, Offset tip, bool clipped})? arrow(LatLng target) {
    final tip = project(target);
    if (tip == null || !tip.isFinite || tip.dy <= center.dy) return null;
    final bounds = guideBounds;
    final delta = tip - center;
    var fraction = (bounds.bottom - center.dy) / delta.dy;
    if (delta.dx != 0) {
      final edge = delta.dx < 0 ? bounds.left : bounds.right;
      fraction = math.min(fraction, (edge - center.dx) / delta.dx);
    }
    if (fraction <= 0) return null;
    if (fraction >= 1) return (start: center, tip: tip, clipped: false);
    return (start: center, tip: center + delta * fraction, clipped: true);
  }
}
