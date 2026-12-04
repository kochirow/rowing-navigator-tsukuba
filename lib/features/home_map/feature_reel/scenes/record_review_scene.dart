import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../../map_menu_layout.dart';
import '../reel_kit.dart';
import '../reel_scene.dart';

/// 6. 記録の振り返り(10秒)。
///
/// いまの記録の画面の並び(地図・答えの数字・セットの札・時間軸)を小さくしたもの。
/// 1. 時間軸を光の線がなぞり、地図に航跡が描かれていく。セットを見つけるたびに
///    「UT」「AT」「ハイレート」の札が出る(指なしで出ることで、自動で見つかると伝える)
/// 2. 指が「ハイレート」の札を押すと、その航跡だけが太くなり、右の欄が替わる
/// 3. 指が地図の航跡を押すと、艇の印(再生位置)がそこへ飛ぶ
/// 4. 指が時間軸を長押ししてなぞると、なぞった幅が航跡で太くなり、その区間の
///    ペースと長さが出る
/// どれも記録の画面の実際の動き(`replay_map.dart` の地図を押すと再生位置が飛ぶ、
/// `replay_timeline.dart` の長押ししてなぞると区間になる、`set_cards.dart`)に合わせてある。
class RecordReviewScene extends ReelScene {
  const RecordReviewScene();

  @override
  String get title => '記録の振り返り';
  @override
  double get duration => 10;
  @override
  double get stillTime => 3.6;
  @override
  String get description =>
      '練習のあと、記録の画面で振り返れます。UT・AT・ハイレートのセットは自動で見つかり、押すとその平均ペースが出ます。航跡や時間軸から区間を選んで、そのタイムを見ることもできます。';
  @override
  String get destinationLabel => '練習記録';
  @override
  MapMenuItemId get destinationMenuItem => MapMenuItemId.practiceRecords;

  // 航跡: 往きは上の筋、右で転回して、帰りは下の筋。u(0〜1)は時間軸の位置と同じ。
  static const _x0 = 18.0, _x1 = 146.0, _y1 = 28.0, _y2 = 50.0, _r = 11.0;
  static const _l1 = _x1 - _x0;
  static const _arcLen = math.pi * _r;
  static const _tot = _l1 * 2 + _arcLen;

  static const _ut = (0.06, 0.36), _at = (0.40, 0.60);
  static const _hr = [(0.66, 0.71), (0.73, 0.78), (0.80, 0.86), (0.88, 0.94)];

  // 時間軸。
  static const _tx0 = 10.0, _tx1 = 278.0, _ty = 104.0;
  static double _ux(double u) => _tx0 + (_tx1 - _tx0) * u;

  static ({double x, double y, double a}) _pt(double u) {
    final s = clampD(u) * _tot;
    if (s < _l1) return (x: _x0 + s, y: _y1, a: 0);
    if (s < _l1 + _arcLen) {
      final a = (s - _l1) / _r;
      return (
        x: _x1 + _r * math.cos(-math.pi / 2 + a),
        y: (_y1 + _y2) / 2 + _r * math.sin(-math.pi / 2 + a),
        a: a,
      );
    }
    return (x: _x1 - (s - _l1 - _arcLen), y: _y2, a: math.pi);
  }

  static bool _in(double u, (double, double) r) => u >= r.$1 && u <= r.$2;

  Color _colAt(ReelKit k, double u) {
    final p = k.p;
    if (_hr.any((r) => _in(u, r))) return p.paceFast;
    if (_in(u, _at)) return p.paceMid;
    if (_in(u, _ut)) return p.paceSlow;
    return p.paceNone;
  }

  /// 航跡を u0〜u1 だけ、ペースの色で描く。
  void _track(ReelKit k, double u0, double u1, double width) {
    const step = .006;
    for (var u = u0; u < u1 - 1e-9; u += step) {
      final e = math.min(u1, u + step);
      final a = _pt(u), b = _pt(e);
      k.line(a.x, a.y, b.x, b.y, _colAt(k, (u + e) / 2), width,
          cap: StrokeCap.round);
    }
  }

  static String _mss(int sec) =>
      '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';

  @override
  void paint(ReelKit k, double t) {
    final p = k.p;
    const w = reelWidth, h = reelHeight;
    k.rect(0, 0, w, h, p.surface);

    final rev = ease(seg(t, 0.5, 2.3));

    // 選んでいる区間と、右の欄の中身。
    List<(double, double)>? sel;
    var crumb = '全体', val = '2:08', sub = 'SR 22';
    var changedAt = -9.0;
    var chipOn = -1;
    const dragA = .16;
    final dragE = lerpD(.16, .32, ease(seg(t, 6.5, 7.8)));
    if (t >= 2.75 && t < 6.5) {
      sel = _hr;
      crumb = 'ハイレート';
      val = '1:42';
      sub = 'SR 36';
      changedAt = 2.75;
      chipOn = 2;
    }
    if (t >= 6.5) {
      sel = [(dragA, dragE)];
      crumb = '選んだ区間';
      final pace = 2.13 - 0.02 * seg(t, 6.5, 7.8);
      val = '2:${((pace - 2) * 100).round().toString().padLeft(2, '0')}';
      sub = '長さ ${_mss(((dragE - dragA) * 3600).round())}';
      changedAt = 6.5;
    }

    // 再生位置(艇の印)。セットを選ぶと始まりへ、地図を押すとその地点へ。
    var cu = 0.0;
    if (t >= 2.75) cu = .66;
    if (t >= 4.85) cu = .5;
    if (t >= 6.5) cu = dragE;

    // 地図。
    k.clipped(k.rr(4, 4, 172, 70, 8), () {
      k.rect(4, 4, 172, 70, p.land);
      k.rect(4, 14, 172, 50, p.water);
      if (rev > 0) {
        k.group(
            alpha: sel != null ? .32 : 1,
            () => _track(k, 0, rev, sel != null ? 2 : 2.6));
      }
      for (final r in sel ?? const <(double, double)>[]) {
        _track(k, r.$1, r.$2, 5);
      }
      if (rev > 0) {
        final b = _pt(cu);
        k.group(alpha: seg(t, 0.5, 0.8), () {
          final rp = seg(t, 4.85, 5.35);
          if (rp > 0 && rp < 1) {
            k.group(
                alpha: 1 - rp,
                () => k.ring(b.x, b.y, 5 + rp * 12, p.marker, 2));
          }
          k.group(dx: b.x, dy: b.y, rotate: b.a, () {
            k.circle(0, 0, 6, p.marker);
            k.ring(0, 0, 6, p.surface, 1.6);
            k.canvas.drawPath(
                Path()
                  ..moveTo(3.5, 0)
                  ..lineTo(-2.5, -3)
                  ..lineTo(-2.5, 3)
                  ..close(),
                k.fill(p.onMarker));
          });
        });
      }
    });

    // 右のペースの欄。
    k.rrFill(182, 4, 102, 70, 8, p.surface);
    k.rrStroke(182, 4, 102, 70, 8, p.line, 1);
    final pop = changedAt > 0 ? 1 - seg(t, changedAt, changedAt + 0.3) : 0.0;
    k.text(crumb, 233, 20,
        size: 10,
        weight: FontWeight.w700,
        color: p.sub,
        align: TextAlign.center);
    final valSize = 22 + pop * 3;
    final vw = k.textWidth(val, valSize, FontWeight.w800);
    final uw = k.textWidth('/500m', 9, FontWeight.w600);
    final vx = 233 - (vw + 3 + uw) / 2;
    k.text(val, vx, 48, size: valSize, weight: FontWeight.w800, color: p.ink);
    k.text('/500m', vx + vw + 3, 48,
        size: 9, weight: FontWeight.w600, color: p.sub);
    k.text(sub, 233, 65,
        size: 11,
        weight: FontWeight.w700,
        color: p.ink,
        align: TextAlign.center);

    // 時間軸。
    k.rrFill(_tx0, _ty, _tx1 - _tx0, 10, 5, p.track);
    final blocks = [
      (_ut, p.paceSlow),
      (_at, p.paceMid),
      for (final r in _hr) (r, p.paceFast),
    ];
    for (final (r, c) in blocks) {
      if (rev <= r.$1) continue;
      final e = math.min(r.$2, rev);
      k.rrFill(_ux(r.$1), _ty + 1, math.max(2, _ux(e) - _ux(r.$1)), 8, 3, c);
    }
    if (sel != null) {
      final a = _ux(sel.first.$1), b = _ux(sel.last.$2);
      k.rrStroke(a - 2, _ty - 3, b - a + 4, 16, 5, p.ink, 1.6);
      for (final x in [a - 2, b + 2]) {
        k.circle(x, _ty + 5, 3.2, p.surface);
        k.ring(x, _ty + 5, 3.2, p.ink, 1.6);
      }
    }
    // セットを探して時間軸をなぞる光の線。
    if (t > 0.5 && t < 2.5) {
      final sx = _ux(rev);
      k.group(alpha: 1 - seg(t, 2.3, 2.5), () {
        k.group(alpha: .18, () => k.rect(sx - 8, _ty - 4, 8, 18, p.pri));
        k.rect(sx - 1, _ty - 5, 2, 20, p.pri);
      });
    }
    if (rev > 0) k.rect(_ux(cu) - 1, _ty - 4, 2, 18, p.marker);

    // 自動で見つかったセットの札。
    final chips = [
      ('UT', (_ut.$1 + _ut.$2) / 2, _ut.$2, 30.0),
      ('AT', (_at.$1 + _at.$2) / 2, _at.$2, 30.0),
      ('ハイレート', (_hr.first.$1 + _hr.last.$2) / 2, _hr.last.$2, 60.0),
    ];
    for (var i = 0; i < chips.length; i++) {
      final (label, center, end, cw) = chips[i];
      final shown = t > 2.3 ? 1.0 : seg(rev, end, end + .05);
      if (shown <= 0) continue;
      final on = i == chipOn;
      k.group(dx: _ux(center), dy: 89, scale: back(shown), () {
        k.rrFill(-cw / 2, -8, cw, 16, 8, on ? p.pri : p.surface);
        k.rrStroke(-cw / 2, -8, cw, 16, 8, on ? p.pri : p.muteStrong, 1.2);
        k.text(label, 0, 0.5,
            size: 10,
            weight: FontWeight.w700,
            color: on ? p.onPri : p.ink,
            align: TextAlign.center,
            middle: true);
      });
    }

    // 指。
    final hc = _ux((_hr.first.$1 + _hr.last.$2) / 2);
    final mp = _pt(.5);
    double fx = 0, fy = 0, press = 0, fa = 0, hold = 0;
    if (t >= 2.0 && t < 2.95) {
      fx = hc;
      fy = 91;
      fa = seg(t, 2.0, 2.3);
      press = seg(t, 2.45, 2.6) - seg(t, 2.75, 2.9);
    } else if (t >= 2.95 && t < 5.2) {
      final m = ease(seg(t, 3.9, 4.55));
      fx = lerpD(hc, mp.x, m);
      fy = lerpD(91, mp.y, m);
      fa = 1;
      press = seg(t, 4.6, 4.75) - seg(t, 4.85, 5.0);
    } else if (t >= 5.2 && t < 8.9) {
      final m = ease(seg(t, 5.2, 5.75));
      fx = t >= 6.5 ? _ux(dragE) : lerpD(mp.x, _ux(dragA), m);
      fy = lerpD(mp.y, _ty + 5, m);
      fa = 1 - seg(t, 8.4, 8.9);
      press = seg(t, 5.8, 5.95) - seg(t, 7.85, 8.05);
      hold = t < 6.5 ? seg(t, 5.9, 6.45) : 0;
    }
    if (fa > 0) k.finger(fx, fy, press: press, alpha: fa, hold: hold);
  }
}
