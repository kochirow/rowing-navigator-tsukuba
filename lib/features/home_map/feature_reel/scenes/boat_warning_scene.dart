import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../../map_menu_layout.dart';
import '../reel_kit.dart';
import '../reel_scene.dart';

/// 1. 艇同士の警告(6.5秒)。
///
/// 自艇の前にうすい緑の見張りの範囲。ほかの艇がその範囲に入ると範囲が
/// だいだいに変わり、**自艇と相手の艇の両方の**スマホが大きくなって音の波を出す
/// (相手もよけているので、相手の端末でも鳴っているのが自然。2026-12-03 利用者)。
/// ほかの艇は別の筋へよけ、自艇も少し反対へ寄る。十分に離れてすれ違う。
class BoatWarningScene extends ReelScene {
  const BoatWarningScene();

  @override
  String get title => '艇同士の警告';
  @override
  double get duration => 6.5;
  @override
  double get stillTime => 2.9;
  @override
  String get description => '艇どうしが近づくと、両方の艇のスマホから警告の音が鳴ります。音を聞いて、艇はよけてすれ違います。';
  @override
  String get destinationLabel => '警告の設定';
  @override
  MapMenuItemId get destinationMenuItem => MapMenuItemId.warningSettings;

  /// 自艇の前の見張りの範囲(自艇の位置が原点)。
  static final Path _zone = Path()
    ..moveTo(-26, 0)
    ..cubicTo(-26, -22, 70, -24, 82, 0)
    ..cubicTo(70, 24, -26, 22, -26, 0)
    ..close();
  static final Path _zoneDashed = dashPath(_zone, 4, 3);

  @override
  void paint(ReelKit k, double t) {
    final p = k.p;
    k.water();
    const y = 50.0;
    final ph = t * 6.5;
    final sOwn = math.sin(seg(t, 2.7, 3.6) * math.pi);
    final ax = 26 + t * 22;
    final ay = y - ease(seg(t, 2.7, 3.6)) * (1 - ease(seg(t, 5.2, 6.4))) * 6;
    final bx = 304 - t * 44;
    final by = y + ease(seg(t, 2.6, 3.5)) * 40;
    final bRot = -0.55 * math.sin(seg(t, 2.6, 3.5) * math.pi);
    final inZone = t > 2.5 && t < 3.6;
    final zc = inZone ? p.orange : p.pri;
    final zf = inZone ? p.orangeSoft : p.priSoft;
    final zp = inZone ? 1 + pulse(fmod(t - 2.5, 0.5), 0, 0.5) * 0.04 : 1.0;
    k.group(dx: ax, dy: ay, scale: zp, () {
      k.canvas.drawPath(_zone, k.fill(zf));
      k.canvas.drawPath(_zoneDashed, k.stroke(zc, 1.6));
    });

    // よけた筋を点線で少し残す。
    final trail = seg(t, 2.6, 3.6) * (1 - seg(t, 5.6, 6.4));
    if (trail > 0) {
      final from = math.max(1.8, t - 1.2);
      final to = math.min(t, 6.5);
      final path = Path();
      for (var i = 0; i <= 12; i++) {
        final tt = from + i * (to - from) / 12;
        final x = 304 - tt * 44 + 22;
        final yy = y + ease(seg(tt, 2.6, 3.5)) * 40;
        if (i == 0) {
          path.moveTo(x, yy);
        } else {
          path.lineTo(x, yy);
        }
      }
      k.group(alpha: trail * .5, () => k.dashed(path, p.orange, 1.5, 2, 4));
    }

    k.boat(bx, by, p.orange, dir: -1, phase: ph + 1, rot: bRot, phone: true);
    k.boat(ax, ay, p.pri, phase: ph, phone: true, rot: -0.18 * sOwn);

    // 自艇と相手の艇、両方のスマホが鳴る。
    final g = seg(t, 2.5, 2.8) * (1 - seg(t, 3.5, 3.8));
    if (g > 0) {
      for (final (px, py) in [(ax - 8, ay - 30), (bx + 8, by - 30)]) {
        k.group(alpha: g, () {
          k.phoneBody(px - 9, py - 14, 18, 28);
          k.speaker(px + 0.5, py, 0.7 + math.sin(t * 20) * .05, p.orange);
          k.soundArcs(px, py, fmod(t * 1.6, 1), p.orange,
              spread: 0.7, big: 1.1);
        });
      }
    }
  }
}
