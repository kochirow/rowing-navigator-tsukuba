import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../../screens/usage_guide/watch_guide_page.dart';
import '../reel_kit.dart';
import '../reel_scene.dart';

/// 2. 監視(6.5秒)。
///
/// 川を3艇が漕ぐ。各艇のスマホから岸の人のスマホへ電波の波が流れ、届くと
/// 岸のスマホの縁と画面の点が光る。1艇で警告が鳴ると、その艇からの電波と
/// 画面の点がだいだいになる。電波の波は1艇あたり2つまで、ゆっくり流す
/// (3つでは騒々しかった。2026-12-03 利用者)。
class WatchScene extends ReelScene {
  const WatchScene();

  @override
  String get title => '監視';
  @override
  double get duration => 6.5;
  @override
  double get stillTime => 3.6;
  @override
  String get description =>
      '川にいる各艇のスマホから、岸にいる人のスマホへ位置と様子が届きます。岸のスマホには、全部の艇が映ります。';
  @override
  String get destinationLabel => '使い方の「監視」';
  @override
  WidgetBuilder get destinationPage => (_) => const WatchGuidePage();

  static const double _rx = 180;
  static const _boats = [(0.15, 24.0), (0.55, 60.0), (0.30, 96.0)];

  @override
  void paint(ReelKit k, double t) {
    final p = k.p;
    const h = reelHeight;
    k.water(x1: _rx);
    k.rect(_rx, 0, reelWidth - _rx, h, p.land);
    final pos = [
      for (final b in _boats)
        (14 + fmod(b.$1 + t * 0.06, 1) * (_rx - 36), b.$2),
    ];
    const warnI = 1;
    final warn = t > 3.0 && t < 4.8;
    const px = _rx + 16, py = 16.0, pw = 46.0, ph = 82.0;
    const rx = px + 2, ry = py + ph / 2;
    final on = seg(t, 0.4, 1.0);

    // 各艇から岸のスマホへの、うすい点線。
    k.group(alpha: on * .35, () {
      for (final (x, y) in pos) {
        k.dashed(
            Path()
              ..moveTo(x - 4, y - 8)
              ..lineTo(rx, ry),
            p.sub,
            1,
            2,
            4);
      }
    });
    for (var i = 0; i < pos.length; i++) {
      final (x, y) = pos[i];
      k.boat(x, y, p.pri, s: .75, phase: t * 6 + i * 2, phone: true);
      if (i == warnI && warn) {
        k.soundArcs(x - 6, y - 12, fmod(t * 1.6, 1), p.orange,
            spread: 0.7, big: .8);
      }
    }

    // 電波の波。届いた瞬間の強さを recv に残し、岸のスマホを光らせる。
    final recv = [0.0, 0.0, 0.0];
    for (var i = 0; i < pos.length; i++) {
      final sx = pos[i].$1 - 4, sy = pos[i].$2 - 8;
      final ang = math.atan2(ry - sy, rx - sx);
      final col = (i == warnI && warn) ? p.orange : p.pri;
      for (var n = 0; n < 2; n++) {
        if (t < 0.4 + n * 0.8) continue;
        final q = fmod((t - 0.4) * 0.5 + i * 0.29 + n / 2, 1);
        final x = lerpD(sx, rx, q), y = lerpD(sy, ry, q);
        final a = on * math.min(1, q * 5) * math.min(1, (1 - q) * 6);
        k.group(alpha: a, () {
          for (final r in const [3.5, 7.0]) {
            k.arc(x - math.cos(ang) * 6, y - math.sin(ang) * 6, r, ang - 0.75,
                ang + 0.75, col, 2,
                cap: StrokeCap.round);
          }
        });
        if (q > 0.9) recv[i] = math.max(recv[i], (q - 0.9) / 0.1);
      }
    }

    // 岸の人と、手に持ったスマホ。
    k.person(_rx + 74, h - 26, p.person);
    k.line(_rx + 70, h - 24, px + pw - 4, py + ph - 12, p.person, 4,
        cap: StrokeCap.round);
    final scr = k.phoneBody(px, py, pw, ph);
    k.rect(scr.left, scr.top, scr.width, scr.height, p.watchScreen);
    final glow = recv.reduce(math.max);
    if (glow > 0) {
      k.group(
          alpha: glow * .5,
          () => k.rrStroke(px - 2, py - 2, pw + 4, ph + 4, 9, p.pri, 2));
    }
    final sa = seg(t, 0.9, 1.5);
    for (var i = 0; i < pos.length; i++) {
      final (x, y) = pos[i];
      final dx = scr.left + 4 + (x - 14) / (_rx - 36) * (scr.width - 8);
      final dy = scr.top + 6 + (y - 20) / 80 * (scr.height - 12);
      final w = i == warnI && warn;
      k.group(alpha: sa, () {
        k.circle(dx, dy, 3.2 + recv[i] * 1.2, w ? p.orange : p.ok);
        if (w) {
          final q = fmod(t - 3.0, 0.6) / 0.6;
          k.group(alpha: 1 - q, () => k.ring(dx, dy, 3 + q * 8, p.orange, 1.5));
        }
      });
    }
  }
}
