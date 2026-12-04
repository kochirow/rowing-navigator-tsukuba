import 'package:flutter/painting.dart';

import '../../map_menu_layout.dart';
import '../reel_kit.dart';
import '../reel_scene.dart';

/// 5. 障害物の調整・追加(6.5秒)。
///
/// 橋脚の横に、少しずれた大きな四角(登録されている障害物)。指で長押しして
/// (輪が一周)、四角を橋脚の上へ動かすとチェックの印。何もない所を押すと、
/// 小さな点線の円(その日だけの臨時の区域)が太陽の印つきで広がる。
/// 登録済み＝大きな四角、臨時＝小さな円で違いを見せる(2026-12-03 利用者)。
class HazardEditScene extends ReelScene {
  const HazardEditScene();

  @override
  String get title => '障害物の調整・追加';
  @override
  double get duration => 6.5;
  @override
  double get stillTime => 5.0;
  @override
  String get description =>
      '登録されている障害物の位置は、指で動かして直せます。その日だけの臨時の障害物も、押した所に足せます。';
  @override
  String get destinationLabel => '危険区域の追加・編集';
  @override
  MapMenuItemId get destinationMenuItem => MapMenuItemId.addHazard;

  static const _tx = 222.0, _ty = 66.0;

  @override
  void paint(ReelKit k, double t) {
    final p = k.p;
    k.water();
    k.rect(92, 0, 14, reelHeight, p.pier);
    k.rrFill(88, 52, 22, 16, 6, p.pierBase);

    final mv = ease(seg(t, 1.6, 2.7));
    final cx = lerpD(150, 99, mv), cy = lerpD(36, 60, mv);
    final snap = 1 + pulse(t, 2.7, 3.05) * 0.08;
    final rw = 66 * snap, rh = 48 * snap;
    k.rrFill(cx - rw / 2, cy - rh / 2, rw, rh, 5, p.hazardSoft);
    k.rrStroke(cx - rw / 2, cy - rh / 2, rw, rh, 5, p.hazard, 2.2);
    k.check(
        cx + rw / 2, cy - rh / 2, seg(t, 2.8, 3.1) * (1 - seg(t, 3.8, 4.1)));

    final nc = seg(t, 4.35, 5.0);
    if (nc > 0) {
      final r = 13 * back(nc);
      if (r > 0) {
        k.circle(_tx, _ty, r, p.hazardSoft);
        k.dashed(
            Path()
              ..addOval(
                  Rect.fromCircle(center: const Offset(_tx, _ty), radius: r)),
            p.hazard,
            2,
            4,
            3);
      }
      k.sun(_tx + 15, _ty - 15, 3.5, seg(t, 4.8, 5.1));
    }

    double fx = 0, fy = 0, press = 0, fa = 1, hold = 0;
    if (t < 0.6) {
      fa = 0;
    } else if (t < 1.6) {
      fx = cx + 6;
      fy = cy + 6;
      fa = seg(t, 0.6, 0.9);
      press = seg(t, 0.9, 1.1);
      hold = seg(t, 1.0, 1.55);
    } else if (t < 2.8) {
      fx = cx + 6;
      fy = cy + 6;
      press = 1;
      hold = 1;
    } else if (t < 4.1) {
      final m = ease(seg(t, 3.1, 4.0));
      fx = lerpD(105, _tx, m);
      fy = lerpD(66, _ty + 2, m);
      press = 1 - seg(t, 2.8, 3.0);
    } else if (t < 4.6) {
      fx = _tx;
      fy = _ty + 2;
      press = seg(t, 4.1, 4.3) - seg(t, 4.35, 4.6);
    } else if (t < 5.4) {
      fx = _tx;
      fy = _ty + 2;
      fa = 1 - seg(t, 4.8, 5.3);
    } else {
      fa = 0;
    }
    if (fa > 0) k.finger(fx, fy, press: press, alpha: fa, hold: hold);
  }
}
