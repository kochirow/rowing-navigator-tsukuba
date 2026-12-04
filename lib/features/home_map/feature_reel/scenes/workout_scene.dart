import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../../map_menu_layout.dart';
import '../reel_kit.dart';
import '../reel_scene.dart';

/// 4. ワークアウト機能(10秒)。
///
/// 左上に「500m × 4」。WORK の間は大きな数字が 500m → 0m と速く減り、REST の
/// 間は画面がだいだいになって 2:00 → 0:00 が減る。そのあと、また WORK。
/// 下の4本の線の上を、進み具合に合わせて艇が漕いで進む。REST の間も艇は消さず、
/// 線の切れ目でオールを止めて休んでいる(2026-12-03 利用者)。
class WorkoutScene extends ReelScene {
  const WorkoutScene();

  @override
  String get title => 'ワークアウト機能';
  @override
  double get duration => 10;
  @override
  double get stillTime => 4.6;
  @override
  String get description =>
      '500メートルを4本、間にレスト2分のようなメニューを決めておけます。漕いでいる間は残りの距離が減っていき、レストの間は残りの時間が減っていきます。';
  @override
  String get destinationLabel => 'ワークアウトの準備';
  @override
  MapMenuItemId get destinationMenuItem => MapMenuItemId.workout;

  static const _w1 = (0.6, 3.6), _r1 = (3.6, 6.2), _w2 = (6.2, 9.2);

  @override
  void paint(ReelKit k, double t) {
    final p = k.p;
    const w = reelWidth, h = reelHeight;
    final resting = t >= _r1.$1 && t < _r1.$2;
    final tint =
        seg(t, _r1.$1, _r1.$1 + 0.2) * (1 - seg(t, _r1.$2 - 0.2, _r1.$2));
    k.rect(0, 0, w, h, p.screen);
    if (tint > 0) k.group(alpha: tint, () => k.rect(0, 0, w, h, p.restTint));

    k.rrFill(12, 10, 82, 22, 11, p.pri);
    k.text('500m × 4', 53, 21.5,
        size: 12,
        weight: FontWeight.w700,
        color: p.onPri,
        align: TextAlign.center,
        middle: true);

    var tag = 'WORK', val = '500', unit = 'm';
    var col = p.pri, onCol = p.onPri;
    var pop = 0.0;
    if (t < _w1.$1) {
      // 始まる前は 500m のまま。
    } else if (t < _w1.$2) {
      val = _remain(t, _w1);
      pop = 1 - seg(t, _w1.$1, _w1.$1 + 0.3);
    } else if (t < _r1.$2) {
      tag = 'REST';
      col = p.orange;
      onCol = p.onOrange;
      unit = '';
      final s =
          math.max(0, (120 * (1 - seg(t, _r1.$1 + 0.1, _r1.$2 - 0.15))).ceil());
      val = '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
      pop = 1 - seg(t, _r1.$1, _r1.$1 + 0.3);
    } else {
      val = _remain(t, _w2);
      pop = 1 - seg(t, _w2.$1, _w2.$1 + 0.3);
    }
    k.rrFill(14, 40, 56, 22, 6, col);
    k.text(tag, 42, 51.5,
        size: 12,
        weight: FontWeight.w800,
        color: onCol,
        align: TextAlign.center,
        middle: true);
    final valSize = 34 + pop * 4;
    k.text(val, 82, 63,
        size: valSize,
        weight: FontWeight.w800,
        color: resting ? p.restInk : p.ink);
    if (unit.isNotEmpty) {
      final vw = k.textWidth(val, valSize, FontWeight.w800);
      k.text(unit, 82 + vw + 4, 63,
          size: 13, weight: FontWeight.w600, color: p.sub);
    }
    if (resting) {
      k.clockIcon(w - 36, 46, 11, p.orange);
      final q = seg(t, _r1.$1 + 0.1, _r1.$2 - 0.15);
      k.arc(w - 36, 46, 16, -math.pi / 2, -math.pi / 2 + (1 - q) * math.pi * 2,
          p.orange, 3);
    }

    // 下の4本の線と、その上を進む艇。
    const n = 4, x0 = 14.0, x1 = w - 14, y = 104.0, gap = 12.0;
    const sw = (x1 - x0 - gap * (n - 1)) / n;
    final p1 = seg(t, _w1.$1, _w1.$2 - 0.15),
        p2 = seg(t, _w2.$1, _w2.$2 - 0.15);
    final fill = [p1, p2, 0.0, 0.0];
    for (var i = 0; i < n; i++) {
      final sx = x0 + i * (sw + gap);
      k.rrFill(sx, y - 4, sw, 8, 4, p.track);
      if (fill[i] > 0) k.rrFill(sx, y - 4, sw * fill[i], 8, 4, p.pri);
      if (i < n - 1) {
        final isRest = i == 0 && resting;
        k.circle(
            sx + sw + gap / 2,
            y,
            isRest ? 3.2 + pulse(fmod(t * 2, 1), 0, 1) * 1.2 : 2.2,
            isRest ? p.orange : p.muteStrong);
      }
    }
    final double bx;
    if (t < _w1.$2) {
      bx = x0 + sw * p1;
    } else if (t < _r1.$2) {
      bx = x0 + sw + gap / 2;
    } else {
      bx = x0 + sw + gap + sw * p2;
    }
    final rowing = !resting && t >= _w1.$1 && t < _w2.$2 - 0.15;
    k.boat(bx, y - 19, p.pri, s: .75, phase: t * 8, rest: !rowing, phone: true);

    // はじめの0.5秒で、札と数字がふわっと出る(背景の上に枠の面を薄く重ねる)。
    final intro = seg(t, 0, 0.5);
    if (intro < 1) {
      k.group(alpha: 1 - intro, () => k.rect(0, 0, w, h, p.screen));
    }
  }

  static String _remain(double t, (double, double) span) =>
      '${math.max(0, (500 * (1 - seg(t, span.$1, span.$2 - 0.15))).ceil())}';
}
