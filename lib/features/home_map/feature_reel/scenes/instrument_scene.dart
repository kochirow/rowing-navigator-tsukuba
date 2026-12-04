import 'package:flutter/widgets.dart';

import '../../../../screens/usage_guide/navigation_guide_page.dart';
import '../reel_kit.dart';
import '../reel_scene.dart';

/// 3. 計器表示(8.5秒)。
///
/// スマホを載せた艇へ寄っていき、画面いっぱいの計器に切り替わる。上に艇速
/// (/500m)とレート(spm)。ひと漕ぎごとに数字が更新される。下は chrono と m。
/// 指が下の左の欄を上へなぞると count に替わり、本数が2回増えるまで見せる。
/// 単位の書き方は航行中の計器(`nav_status_card.dart`・`nav_lower_drums.dart`)と同じ。
class InstrumentScene extends ReelScene {
  const InstrumentScene();

  @override
  String get title => '計器表示';
  @override
  double get duration => 8.5;
  @override
  double get stillTime => 3.6;
  @override
  String get description =>
      '艇の上のスマホに、艇速とレート、時間と距離が出ます。下の計器は上下になぞると、漕いだ本数などに替えられます。';
  @override
  String get destinationLabel => '使い方の「航行」';
  @override
  WidgetBuilder get destinationPage => (_) => const NavigationGuidePage();

  static String _clock(int sec) =>
      '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';

  static String _thousands(int v) {
    final s = v.toString();
    return s.length <= 3
        ? s
        : '${s.substring(0, s.length - 3)},${s.substring(s.length - 3)}';
  }

  @override
  void paint(ReelKit k, double t) {
    final p = k.p;
    const w = reelWidth, h = reelHeight;
    final zoom = ease(seg(t, 1.0, 2.0));
    const px = 150.0, py = 60.0;
    if (zoom < 1) {
      final s = 1 + zoom * 5;
      k.group(dx: px, dy: py, scale: s, () {
        k.group(dx: -px, dy: -py, () {
          k.water();
          k.boat(px + 10, py, p.pri, s: 1.2, phase: t * 6.5, phone: true);
        });
      });
      if (zoom > 0.6) {
        k.group(alpha: (zoom - 0.6) / 0.4, () => k.rect(0, 0, w, h, p.screen));
      }
      return;
    }

    k.rect(0, 0, w, h, p.device);
    k.rrFill(8, 8, w - 16, h - 16, 10, p.screen);
    const period = 60 / 32;
    final tt = t - 2.0;
    final si = (tt / period).floor();
    final beat = 1 - seg(fmod(tt, period), 0, 0.3);
    final pace = 125 - si;
    const rates = [32, 33, 32, 32, 33];
    final rate = rates[si % rates.length];
    const cw = (w - 48) / 2;

    void big(String val, String unit, double x, double yb, double pop) {
      k.text(val, x + cw / 2, yb,
          size: 28 + pop * 2,
          weight: FontWeight.w800,
          color: p.ink,
          align: TextAlign.center);
      k.text(unit, x + cw / 2, yb + 12,
          size: 10,
          weight: FontWeight.w600,
          color: p.sub,
          align: TextAlign.center);
    }

    big(_clock(pace), '/500m', 18, 42, beat);
    big('$rate', 'spm', 18 + cw + 12, 42, beat);
    k.line(w / 2, 18, w / 2, 54, p.line, 1);

    const cy = 62.0, ch = 42.0;
    for (var i = 0; i < 2; i++) {
      final x = 18 + i * (cw + 12);
      k.rrFill(x, cy, cw, ch, 8, p.surface);
      k.rrStroke(x, cy, cw, ch, 8, p.line, 1);
    }
    final roll = ease(seg(t, 4.4, 5.0));

    void cell(String val, String unit, double x, double dy, [double pop = 0]) {
      k.text(val, x + cw / 2, cy + 24 + dy,
          size: 18 + pop * 2,
          weight: FontWeight.w800,
          color: p.ink,
          align: TextAlign.center);
      k.text(unit, x + cw / 2, cy + 36 + dy,
          size: 9,
          weight: FontWeight.w600,
          color: p.sub,
          align: TextAlign.center);
    }

    // 下の左の欄は、なぞると上へ転がって chrono → count に替わる。
    k.clipped(k.rr(18, cy, cw, ch, 8), () {
      cell(_clock(754 + tt.floor()), 'chrono', 18, -roll * ch);
      cell('${212 + si}', 'count', 18, ch - roll * ch, roll >= 1 ? beat : 0);
    });
    cell(_thousands(2480 + (tt * 4.1).floor()), 'm', 18 + cw + 12, 0);
    final active = roll > .5 ? 3 : 1;
    for (var i = 0; i < 4; i++) {
      k.circle(23, cy + 9 + i * 8, 1.8, i == active ? p.pri : p.mute);
    }
    final fa = seg(t, 3.8, 4.1) * (1 - seg(t, 5.2, 5.5));
    if (fa > 0) {
      final fy = lerpD(cy + 36, cy + 4, ease(seg(t, 4.2, 5.0)));
      k.finger(18 + cw - 12, fy, press: .3, alpha: fa);
    }
  }
}
