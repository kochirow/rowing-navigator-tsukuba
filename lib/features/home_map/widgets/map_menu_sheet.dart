import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';

// 項目の中身のうち、ホーム画面の外で作るもの(home_map_screen.dart の import を増やさないため)。
export 'practice_review_menu_action.dart';

/// マップの操作メニュー1項目。
class MapMenuAction {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final Color? iconColor;

  /// false のとき、項目を消さずに無効表示で残す。
  ///
  /// 航行中に項目そのものが消えると、5項目が1項目に減って位置も変わるため、
  /// 「壊れた」「どこへ行った」と感じる。残したうえで理由を添えるほうが、
  /// 次に何をすれば使えるのかが分かる。
  final bool enabled;

  /// 無効な理由。`enabled` が false のときだけ [subtitle] の代わりに出す。
  final String? disabledReason;

  /// この項目が属する塊の名前。直前の項目と変わったときだけ見出しを出す。
  ///
  /// 出艇前は行き先が9つ前後になるため、平らに並べると元の混在状態に
  /// 戻ってしまう。塊に分けると、全部を読まなくても目的の物がどのあたりに
  /// あるかを当てられる。塊の順番は固定なので、覚えた位置はずれない。
  /// 航行中は6項目しかないので `null` のままにして見出しを出さない。
  final String? section;

  const MapMenuAction({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.iconColor,
    this.enabled = true,
    this.disabledReason,
    this.section,
  });
}

/// マップ右側に集約した副次操作を開くボトムシート。
///
/// 常時マップ上に並べると小型端末でオーバーフローするため、頻用しない操作
/// (チーム/記録/障害物の追加/安全設定/詳細など)はここへ集約する。項目が増えても
/// スクロールで破綻しない。
class MapMenuSheet extends StatelessWidget {
  final List<MapMenuAction> actions;
  final double heightFactor;

  const MapMenuSheet({
    super.key,
    required this.actions,
    this.heightFactor = 0.8,
  }) : assert(heightFactor > 0 && heightFactor <= 1);

  static String? _subtitleOf(MapMenuAction action) => action.enabled
      ? action.subtitle
      : (action.disabledReason ?? action.subtitle);

  /// 続いて同じ見出しを持つ項目を1つの塊にまとめる。
  static List<List<MapMenuAction>> _groups(List<MapMenuAction> actions) {
    final groups = <List<MapMenuAction>>[];
    for (final (index, action) in actions.indexed) {
      if (index == 0 || actions[index - 1].section != action.section) {
        groups.add([action]);
      } else {
        groups.last.add(action);
      }
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dimens = context.dimens;
    // 高さは中身に合わせ、[heightFactor] は上限としてだけ使う。固定高だと
    // 航行中の6項目でシートの下半分が空白になり、項目が途中で切れている
    // ように見える。項目が増えたときだけスクロールする。
    //
    // 塊は見た目でも塊にする(iOS の設定画面と同じ形)。以前は小さな灰色の
    // 見出しと背景に近い色の線だけで、13項目が1本の長い列に見えた
    // (2026-10-28)。塊ごとに角の丸い面へ入れ、見出しは面の外の左上に置く。
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * heightFactor,
      ),
      child: Material(
        color: colors.canvas,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(dimens.radiusLg),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                dimens.space3, 0, dimens.space3, dimens.space3),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // つまみ(シートであることを示す)
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: EdgeInsets.only(
                      top: dimens.space3,
                      bottom: dimens.space2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.textDisabled,
                      borderRadius: dimens.borderSm,
                    ),
                  ),
                ),
                // 見出し「メニュー」は置かない(押したボタンの名前の繰り返し)。
                for (final group in _groups(actions)) ...[
                  if (group.first.section != null)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        dimens.space3,
                        dimens.space3,
                        dimens.space3,
                        dimens.space1,
                      ),
                      child: Semantics(
                        header: true,
                        child: Text(
                          group.first.section!,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                    )
                  else
                    SizedBox(height: dimens.space2),
                  Material(
                    key: ValueKey('map-menu-group-${group.first.title}'),
                    color: colors.card,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(dimens.radiusLg),
                    ),
                    child: Column(
                      children: [
                        for (final (i, action) in group.indexed) ...[
                          // 面の中の区切りは文字の頭から引く(塊の切れ目と区別する)。
                          if (i > 0)
                            Divider(
                              height: 1,
                              thickness: 1,
                              indent: 64,
                              color: colors.canvas,
                            ),
                          _tile(context, action),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, MapMenuAction action) {
    final colors = context.colors;
    final dimens = context.dimens;
    return ListTile(
      enabled: action.enabled,
      minVerticalPadding: dimens.space3,
      leading: Icon(
        action.icon,
        color: action.enabled
            ? (action.iconColor ?? colors.primary)
            : colors.textDisabled,
        size: 26,
      ),
      title: Text(
        action.title,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.bold,
          color: action.enabled ? null : colors.textDisabled,
        ),
      ),
      subtitle: _subtitleOf(action) == null ? null : Text(_subtitleOf(action)!),
      trailing: Icon(
        action.enabled ? Icons.chevron_right : Icons.lock_outline,
        color: action.enabled ? null : colors.textDisabled,
      ),
      onTap: action.enabled
          ? () {
              Navigator.of(context).pop();
              action.onTap();
            }
          : null,
    );
  }
}
