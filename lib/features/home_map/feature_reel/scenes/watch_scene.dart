import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../../screens/usage_guide/watch_guide_page.dart';
import '../reel_kit.dart';
import '../reel_scene.dart';

/// 2. 監視(6.5秒)。
///
/// 川を3艇が漕ぐ。各艇のスマホから、川に架かった橋の上に立つ人のスマホへ電波の
/// 波が流れ、届くとスマホの縁と画面の点が光る。1艇で警告が鳴ると、その艇からの
/// 電波と画面の点がだいだいになり、人は川の側へ少し身を乗り出す。電波の波は
/// 1艇あたり2つまで、ゆっくり流す(3つでは騒々しかった。2026-12-03 利用者)。
///
/// 監視は橋の上からすることが多いので、人は岸ではなく橋の上に立たせ、
/// いちばん上の艇に橋の下をくぐらせる(2026-12-04 利用者決定。モックアップは
/// リポジトリの外の `使いやすさ提案_2026-12-03/監視の場面_見直し_モックアップ.html`)。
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
      '川にいる各艇のスマホから、橋の上にいる人のスマホへ位置と様子が届きます。橋の上のスマホには、全部の艇が映ります。';
  @override
  String get destinationLabel => '使い方の「監視」';
  @override
  WidgetBuilder get destinationPage => (_) => const WatchGuidePage();

  /// 艇が漕ぐ範囲の右端(この右に橋がある)。
  static const double _rx = 180;
  static const _boats = [(0.15, 24.0), (0.55, 60.0), (0.30, 96.0)];

  /// 橋の左右の縁。橋の右にも水面を残し、川に架かった橋に見せる。
  static const double _bx0 = 188, _bx1 = 274;

  @override
  void paint(ReelKit k, double t) {
    final p = k.p;
    const h = reelHeight;
    k.water();
    final pos = [
      for (final b in _boats)
        (14 + fmod(b.$1 + t * 0.06, 1) * (_rx - 36), b.$2),
    ];
    // いちばん上の艇は少し速く漕ぎ、橋の下をくぐって右へ抜ける。
    pos[0] = (96 + t * 34, 24.0);
    // 橋の下に入った艇は、電波の波と点線を消す(画面の点は動き続ける)。
    final vis = [1 - seg(pos[0].$1, 176, 196), 1.0, 1.0];
    const warnI = 1;
    final warn = t > 3.0 && t < 4.8;
    const px = _rx + 16, py = 16.0, pw = 46.0, ph = 82.0;
    const rx = px + 2, ry = py + ph / 2;
    final on = seg(t, 0.4, 1.0);

    // 各艇から橋の上のスマホへの、うすい点線。
    for (var i = 0; i < pos.length; i++) {
      if (vis[i] <= 0) continue;
      final (x, y) = pos[i];
      k.group(
          alpha: on * .35 * vis[i],
          () => k.dashed(
              Path()
                ..moveTo(x - 4, y - 8)
                ..lineTo(rx, ry),
              p.sub,
              1,
              2,
              4));
    }
    for (var i = 0; i < pos.length; i++) {
      final (x, y) = pos[i];
      k.boat(x, y, p.pri,
          s: .75, phase: t * (i == 0 ? 8 : 6) + i * 2, phone: true);
      if (i == warnI && warn) {
        k.soundArcs(x - 6, y - 12, fmod(t * 1.6, 1), p.orange,
            spread: 0.7, big: .8);
      }
    }
    // 橋は艇のあとに描く(くぐる艇が橋の下に隠れる)。
    _bridge(k);

    // 電波の波。届いた瞬間の強さを recv に残し、スマホを光らせる。
    final recv = [0.0, 0.0, 0.0];
    for (var i = 0; i < pos.length; i++) {
      final sx = pos[i].$1 - 4, sy = pos[i].$2 - 8;
      final ang = math.atan2(ry - sy, rx - sx);
      final col = (i == warnI && warn) ? p.orange : p.pri;
      for (var n = 0; n < 2; n++) {
        if (t < 0.4 + n * 0.8) continue;
        final q = fmod((t - 0.4) * 0.5 + i * 0.29 + n / 2, 1);
        final x = lerpD(sx, rx, q), y = lerpD(sy, ry, q);
        final a = on * vis[i] * math.min(1, q * 5) * math.min(1, (1 - q) * 6);
        if (a <= 0) continue;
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

    // 橋の上のスマホ。画面は橋の右まで映すので、くぐった艇の点も右へ動く。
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
      final dx = scr.left +
          4 +
          clampD((x - 14) / (reelWidth + 16 - 14)) * (scr.width - 8);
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

    // 人(スマホのあとに描いて、手がスマホの縁にかかるようにする)。
    final lean = ease(seg(t, 3.0, 3.4)) * (1 - ease(seg(t, 4.6, 5.1)));
    k.watcher(_rx + 76, h - 3, lean, px + pw - 2, py + ph * 0.55, p.person);
  }

  /// 上から見た橋。水面に落ちる影・路面・継ぎ目・両側の手すり(柱つき)。
  static void _bridge(ReelKit k) {
    final p = k.p;
    const h = reelHeight;
    k.rect(_bx0 - 6, 0, 6, h, p.bridgeShadow);
    k.rect(_bx1, 0, 8, h, p.bridgeShadow);
    k.rect(_bx0, 0, _bx1 - _bx0, h, p.bridgeDeck);
    for (var y = 10.0; y < h; y += 22) {
      k.line(_bx0 + 6, y, _bx1 - 6, y, p.bridgeSeam, 1);
    }
    for (final x in const [_bx0 + 3, _bx1 - 3]) {
      k.line(x, 0, x, h, p.bridgeRail, 2.5);
      for (var y = 6.0; y < h; y += 14) {
        k.rect(x - 2.5, y, 5, 4, p.bridgeRail);
      }
    }
  }
}
