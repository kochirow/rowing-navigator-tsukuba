import 'package:flutter/material.dart';

/// 横画面の計器と操作部。明るい水面や岸の上で文字と輪郭の濃さをそろえる。
abstract final class RiverHud {
  static const surface = Color(0xf6101e2d);
  static const ink = Color(0xff0c2432);
  static const accent = Color(0xff70ebe3);
  static const label = Color(0xffb6cbd9);
  static const rule = Color(0x36c6dfed);
  static const rim = BorderSide(color: Color(0x44eef9ff), width: .8);
  static const capsule = StadiumBorder(side: rim);
  static const panel = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(20)), side: rim);
  static const shadows = [
    BoxShadow(color: Color(0x29041626), blurRadius: 12, offset: Offset(0, 4)),
    BoxShadow(color: Color(0x15041626), blurRadius: 3, offset: Offset(0, 1)),
  ];
  static const panelDecoration =
      ShapeDecoration(color: surface, shape: panel, shadows: shadows);
  static const divider = Divider(height: 1, thickness: 1, color: rule);
  static const figures = [FontFeature.tabularFigures()];
  static const unit = TextStyle(
      color: label, fontSize: 12, height: 1.2, fontWeight: FontWeight.w600);
}
