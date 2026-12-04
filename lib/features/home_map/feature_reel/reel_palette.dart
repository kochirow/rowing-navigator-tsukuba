import 'package:flutter/painting.dart';

/// 紹介の枠の絵の色。
///
/// 明るい表示は、利用者に見てもらったモックアップの色そのまま。暗い表示は、
/// 同じ見分け(自艇＝主色・ほかの艇と警告＝だいだい・危険区域＝赤)を保ったまま、
/// 暗い面の上で読めるように明るさを入れ替えたもの。
///
/// 絵の色は安全の表示ではない(紹介の絵である)ので、`AppColors` の安全用の色
/// (danger/warning など)とは別に持つ。本物の警告と取り違えないため、
/// 艇の絵はアプリの地図の艇印(自艇＝赤)とも違う色にしてある。
class ReelPalette {
  const ReelPalette({
    required this.frame,
    required this.pri,
    required this.priSoft,
    required this.onPri,
    required this.orange,
    required this.orangeSoft,
    required this.onOrange,
    required this.hazard,
    required this.hazardSoft,
    required this.water,
    required this.waterLine,
    required this.land,
    required this.ink,
    required this.sub,
    required this.device,
    required this.screen,
    required this.phoneGlass,
    required this.watchScreen,
    required this.ok,
    required this.onOk,
    required this.surface,
    required this.line,
    required this.track,
    required this.mute,
    required this.muteStrong,
    required this.person,
    required this.bridgeDeck,
    required this.bridgeSeam,
    required this.bridgeRail,
    required this.bridgeShadow,
    required this.restTint,
    required this.restInk,
    required this.pier,
    required this.pierBase,
    required this.paceSlow,
    required this.paceMid,
    required this.paceFast,
    required this.paceNone,
    required this.sun,
    required this.fingerShadow,
    required this.fingerFill,
    required this.fingerStroke,
    required this.marker,
    required this.onMarker,
  });

  /// 枠の面。場面の切り替えで絵を薄めるときもこの色を重ねる。
  final Color frame;
  final Color pri;
  final Color priSoft;
  final Color onPri;
  final Color orange;
  final Color orangeSoft;
  final Color onOrange;
  final Color hazard;
  final Color hazardSoft;
  final Color water;
  final Color waterLine;
  final Color land;
  final Color ink;
  final Color sub;

  /// スマホの本体。
  final Color device;

  /// スマホの画面。
  final Color screen;

  /// 艇に載せた小さなスマホの画面。
  final Color phoneGlass;

  /// 岸のスマホに映る川。
  final Color watchScreen;
  final Color ok;
  final Color onOk;

  /// 計器の欄・記録の画面など、白い面。
  final Color surface;
  final Color line;

  /// 進み具合の線・時間軸の地。
  final Color track;
  final Color mute;
  final Color muteStrong;

  /// 監視の場面の、橋の上に立つ人。
  final Color person;

  /// 監視の場面の橋(上から見た路面・継ぎ目・手すり・水面に落ちる影)。
  final Color bridgeDeck;
  final Color bridgeSeam;
  final Color bridgeRail;
  final Color bridgeShadow;

  /// レスト中に画面へ重ねる色(不透明度は場面が決める)。
  final Color restTint;
  final Color restInk;
  final Color pier;
  final Color pierBase;

  /// 記録の航跡の色(ペース別)。
  final Color paceSlow;
  final Color paceMid;
  final Color paceFast;
  final Color paceNone;
  final Color sun;
  final Color fingerShadow;
  final Color fingerFill;
  final Color fingerStroke;

  /// 記録の画面の再生位置の印。
  final Color marker;
  final Color onMarker;

  static const light = ReelPalette(
    frame: Color(0xF7FFFFFF),
    pri: Color(0xFF00796B),
    priSoft: Color(0x2400796B),
    onPri: Color(0xFFFFFFFF),
    orange: Color(0xFFEF8A17),
    orangeSoft: Color(0x38EF8A17),
    onOrange: Color(0xFFFFFFFF),
    hazard: Color(0xFFD9534F),
    hazardSoft: Color(0x2ED9534F),
    water: Color(0xFFDFF0F5),
    waterLine: Color(0xFFCFE7EF),
    land: Color(0xFFE4EDE0),
    ink: Color(0xFF33403F),
    sub: Color(0xFF7A8A8A),
    device: Color(0xFF3D4F4F),
    screen: Color(0xFFF2F8F7),
    phoneGlass: Color(0xFFBFE3DD),
    watchScreen: Color(0xFFCFE7EF),
    ok: Color(0xFF2E9D5B),
    onOk: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    line: Color(0xFFD6E2E2),
    track: Color(0xFFDDE7E7),
    mute: Color(0xFFC5D2D2),
    muteStrong: Color(0xFFB7C7C7),
    person: Color(0xFF455A64),
    bridgeDeck: Color(0xFFE6E1D6),
    bridgeSeam: Color(0x0D000000),
    bridgeRail: Color(0xFF8F9A9A),
    bridgeShadow: Color(0x21284650),
    restTint: Color(0xFFFFE2BA),
    restInk: Color(0xFFA85A00),
    pier: Color(0xFFC9D2D2),
    pierBase: Color(0xFF8D9A9A),
    paceSlow: Color(0xFF80CBC4),
    paceMid: Color(0xFF26A69A),
    paceFast: Color(0xFF00695C),
    paceNone: Color(0xFFC3CFCF),
    sun: Color(0xFFF6B400),
    fingerShadow: Color(0x29283232),
    fingerFill: Color(0xFFFFFFFF),
    fingerStroke: Color(0xFF33403F),
    marker: Color(0xFFEF8A17),
    onMarker: Color(0xFFFFFFFF),
  );

  static const dark = ReelPalette(
    frame: Color(0xF71B242C),
    pri: Color(0xFF35D6C8),
    priSoft: Color(0x2935D6C8),
    onPri: Color(0xFF06302B),
    orange: Color(0xFFFFA04D),
    orangeSoft: Color(0x3DFFA04D),
    onOrange: Color(0xFF2E1600),
    hazard: Color(0xFFFF6B6B),
    hazardSoft: Color(0x33FF6B6B),
    water: Color(0xFF15303A),
    waterLine: Color(0xFF1D3E4A),
    land: Color(0xFF1F2B25),
    ink: Color(0xFFE6EEEE),
    sub: Color(0xFF9AABAB),
    device: Color(0xFF61777B),
    screen: Color(0xFF1B2830),
    phoneGlass: Color(0xFF3E9A90),
    watchScreen: Color(0xFF1D3E4A),
    ok: Color(0xFF5BBF73),
    onOk: Color(0xFFFFFFFF),
    surface: Color(0xFF243039),
    line: Color(0xFF384852),
    track: Color(0xFF2E3D47),
    mute: Color(0xFF4C5D66),
    muteStrong: Color(0xFF5E717A),
    person: Color(0xFFB4C3C9),
    bridgeDeck: Color(0xFF2F383E),
    bridgeSeam: Color(0x0FFFFFFF),
    bridgeRail: Color(0xFF6A7A80),
    bridgeShadow: Color(0x40000000),
    restTint: Color(0xFF4A3216),
    restInk: Color(0xFFFFBE7A),
    pier: Color(0xFF3B484E),
    pierBase: Color(0xFF6A7A80),
    paceSlow: Color(0xFF2F7069),
    paceMid: Color(0xFF2BA99D),
    paceFast: Color(0xFF6FE6D9),
    paceNone: Color(0xFF3E4C54),
    sun: Color(0xFFF6B400),
    fingerShadow: Color(0x1FFFFFFF),
    fingerFill: Color(0xFFFFFFFF),
    fingerStroke: Color(0xFF10161B),
    marker: Color(0xFFFFA04D),
    onMarker: Color(0xFF2E1600),
  );
}
