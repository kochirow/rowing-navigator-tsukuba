import 'package:flutter/widgets.dart';

import '../map_menu_layout.dart';
import 'reel_kit.dart';

/// 紹介の枠で流す1つの場面。
///
/// 場面は状態を持たない。[paint] は時刻 t(0〜[duration] 秒)だけから絵を
/// 決めるので、同じ t なら必ず同じ絵になる(テストで時刻を指定して確かめられる)。
abstract class ReelScene {
  const ReelScene();

  /// 枠の左上に出す機能名。
  String get title;

  /// 1回の長さ(秒)。
  double get duration;

  /// 端末の「動きを減らす」設定のときに出す1枚の時刻(秒)。
  /// その場面がいちばん伝わる瞬間を選んである。
  double get stillTime;

  /// 画面の読み上げに渡す説明。画面には出さない。
  String get description;

  /// 押したときに開く画面の名前(読み上げの「押すと〜を開きます」に使う)。
  String get destinationLabel;

  /// 押したときに開くメニューの項目。[destinationPage] と片方だけを持つ。
  MapMenuItemId? get destinationMenuItem => null;

  /// 押したときに開く画面(メニューの項目にない読み物など)。
  WidgetBuilder? get destinationPage => null;

  /// 時刻 [t] の絵を描く。座標は幅 [reelWidth] × 高さ [reelHeight]。
  void paint(ReelKit k, double t);
}
