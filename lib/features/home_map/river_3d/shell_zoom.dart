import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../theme/river_hud.dart';
import 'camera.dart';

/// 自艇の周囲で受けた操作を、3D画面全体の表示倍率に反映する。
class ShellZoom extends StatefulWidget {
  const ShellZoom({
    super.key,
    required this.center,
    required this.value,
    required this.child,
  });

  final Offset center;
  final ValueNotifier<double> value;
  final Widget child;

  @override
  State<ShellZoom> createState() => _ShellZoomState();
}

class _ShellZoomState extends State<ShellZoom> {
  static const _min = RiverCamera.minZoom, _max = RiverCamera.maxZoom;
  double _start = 1;
  Timer? _hide;
  bool _show = false;

  void _change(double next) {
    if (!next.isFinite) return;
    widget.value.value = next.clamp(_min, _max);
    if (!_show) setState(() => _show = true);
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 1000), () {
      setState(() => _show = false);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final center = widget.center;
    final radius =
        math.min(144.0, MediaQuery.sizeOf(context).shortestSide * .34);
    final zoom = widget.value.value;
    String percent(double v) => '${(v.clamp(_min, _max) * 100).round()}%';
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      Positioned.fromRect(
        rect: Rect.fromCircle(center: center, radius: radius),
        child: Semantics(
          label: '表示倍率',
          value: percent(zoom),
          increasedValue: zoom < _max ? percent(zoom + .05) : null,
          decreasedValue: zoom > _min ? percent(zoom - .05) : null,
          hint: '上にスワイプで拡大、下で縮小。ダブルタップで標準に戻す',
          onIncrease: zoom < _max ? () => _change(zoom + .05) : null,
          onDecrease: zoom > _min ? () => _change(zoom - .05) : null,
          onTap: () => _change(1),
          child: GestureDetector(
            key: const ValueKey('shellZoom'),
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            dragStartBehavior: DragStartBehavior.down,
            onDoubleTap: () => _change(1),
            onScaleStart: (_) => _start = widget.value.value,
            onScaleUpdate: (d) {
              if (d.pointerCount >= 2) {
                _change(_start * d.scale);
              } else {
                final delta = d.focalPointDelta;
                if (delta.dy.abs() > delta.dx.abs()) {
                  _change(widget.value.value - delta.dy / 320);
                }
              }
            },
          ),
        ),
      ),
      if (_show)
        Positioned(
          top: center.dy - radius - 4,
          left: center.dx - 60,
          width: 120,
          child: IgnorePointer(
              child: DecoratedBox(
            decoration: const ShapeDecoration(
                color: RiverHud.surface, shape: RiverHud.capsule),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 9),
              child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('表示倍率 ${percent(zoom)}',
                      style: const TextStyle(
                          color: RiverHud.accent,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          fontFeatures: RiverHud.figures))),
            ),
          )),
        ),
    ]);
  }
}
