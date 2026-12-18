import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';
import '../../../hooks/use_coach_watch.dart';
import '../../../hooks/use_observer_background_alerts.dart';
import '../../../hooks/use_observer_warning_alerts.dart';
import '../../../services/observer_background_alert_policy.dart';
import '../../../widgets/app_state_views.dart';

/// コーチ(観察者)モードで表示する艇一覧パネル。
/// 各艇の艇種・艇速・レート・電池残量・最終更新・異常を一覧できる。
///
/// 強調度は**異常の重さに合わせる**。
/// - 長時間停止(沈の疑い) → 行ごと赤系で強調し、岸から一目で気づける
/// - 更新途絶([BoatAnomaly.isRoutine]) → 控えめ。停止中送信10秒 + 画面OFF +
///   通信ジッタで日常的に起こるため、赤枠で出すと一覧が常時赤くなり
///   本当にまずい艇が埋もれる(DESIGN_PRINCIPLES 原則4)
///
/// **どの種類でも情報は減らさない。** ラベル・継続時間・最終更新秒数は
/// 常に出す(原則1)。変えるのは目立たせ方だけ。
class BoatListPanel extends StatelessWidget {
  final List<BoatStatus> statuses;

  /// 行をタップしたときに、その艇へ地図を寄せるための通知。
  ///
  /// 監視者は陸上で端末を操作できるため確認ダイアログは挟まない。
  /// null のときは行をタップできない(従来の表示専用パネル)。
  final void Function(String boatId)? onTapBoat;

  /// その艇の1ストロークの艇速変化を開く。
  ///
  /// **行タップ(地図を寄せる)とは別のボタンにする。** 一覧で艇を探して
  /// 地図を追う操作のほうが頻度が高く、そこにグラフが割り込むと邪魔になる。
  /// グラフを見たい人だけがボタンを押す(設計原則2)。
  final void Function(String boatId, String displayName)? onShowStrokeTrace;

  /// 艇IDごとの識別色(地図の航跡・艇印と同じ)。
  ///
  /// 一覧と地図を色で対応づけるためだけに使う。渡さなくても一覧は成立する。
  final Map<String, Color> boatColors;

  /// いま漕手に音が鳴っている警告(受信した `w` から作る)と、
  /// 「警告をバイブで知らせる」の切替。null なら、どちらも出さない。
  ///
  /// **表示専用。** 監視端末自身の対向・逆走の判定(`ObserverPriorityBanner`)
  /// とは別物で、行の中に「警告：…」として出す。艇が `w` を送らない古い版でも
  /// 「安全」とは表示しない(何も出さないだけ)。
  final UseObserverWarningAlerts? observerWarnings;

  /// 画面を消している間(背面)に通知で知らせる種類の切り替え(R3)。
  /// null なら出さない。通知は音を鳴らさない。
  final UseObserverBackgroundAlerts? backgroundAlerts;

  const BoatListPanel({
    super.key,
    required this.statuses,
    this.onTapBoat,
    this.onShowStrokeTrace,
    this.boatColors = const {},
    this.observerWarnings,
    this.backgroundAlerts,
  });

  static String _durationLabel(Duration d) {
    final seconds = d.inSeconds < 0 ? 0 : d.inSeconds;
    if (seconds < 60) return '$seconds秒';
    return '${seconds ~/ 60}分${seconds % 60}秒';
  }

  Widget _vibrationSwitch(BuildContext context) {
    final colors = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '警告をバイブで知らせる',
          style: TextStyle(fontSize: 13, color: colors.textSecondary),
        ),
        Switch(
          value: observerWarnings!.vibrationEnabled.value,
          onChanged: observerWarnings!.setVibrationEnabled,
        ),
      ],
    );
  }

  Widget _backgroundAlertSwitches(BuildContext context) {
    final colors = context.colors;
    final alerts = backgroundAlerts!;
    final enabled = alerts.enabledKinds.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '画面を消しても通知（音なし）',
          style: TextStyle(fontSize: 13, color: colors.textSecondary),
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final kind in ObserverBackgroundAlertKind.values)
              FilterChip(
                key: Key('background-alert-${kind.name}'),
                label: Text(kind.settingsLabel),
                selected: enabled.contains(kind),
                onSelected: (on) => alerts.setEnabled(kind, on),
              ),
          ],
        ),
        if (alerts.permissionGranted.value == false)
          Text(
            '通知が許可されていません。端末の設定で許可すると届きます。',
            style: TextStyle(fontSize: 12, color: colors.textSecondary),
          ),
      ],
    );
  }

  Widget _row(BuildContext context, BoatStatus status, {required bool showId}) {
    final colors = context.colors;
    final boat = status.boat;
    final shortId =
        boat.boatId.length > 4 ? boat.boatId.substring(0, 4) : boat.boatId;
    final anomaly = status.anomaly;
    final hasAnomaly = anomaly != null;
    // 日常的に起こる異常(更新途絶)は強調しない。表示は残す。
    final isRoutineAnomaly = anomaly?.isRoutine ?? false;
    final warning = observerWarnings?.active.value[boat.boatId];
    final emphasized = (hasAnomaly && !isRoutineAnomaly) || warning != null;
    final lowBattery = boat.battery != null && boat.battery! <= 20;

    final onTapBoat = this.onTapBoat;
    final row = Container(
      // 濡れた手・グローブでも押せる高さを確保する。
      constraints: const BoxConstraints(minHeight: 44),
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      decoration: BoxDecoration(
        color: emphasized
            ? colors.danger.withValues(alpha: 0.10)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border:
            emphasized ? Border.all(color: colors.danger, width: 1.5) : null,
      ),
      child: Row(
        children: [
          // 地図の航跡・艇印と同じ識別色。一覧のどの行が地図のどの線かを
          // 名前を読み比べずに追えるようにする。色が決まっていない艇では
          // 幅だけ確保して、行の文字位置が揃うようにする。
          Container(
            width: 10,
            height: 10,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              color: boatColors[boat.boatId] ?? Colors.transparent,
              shape: BoxShape.circle,
            ),
          ),
          // 印は異常のある行だけに出す。全行に緑のチェックを並べると、
          // 異常の印が埋もれる。正常な行は幅だけ確保して文字位置を揃える。
          SizedBox(
            width: 20,
            child: hasAnomaly
                ? Icon(
                    // 更新途絶は「通信が来ていない」ことであって、艇の異常とは
                    // 限らない。警告アイコンではなく中立的な cloud_off で示す。
                    emphasized ? Icons.warning : Icons.cloud_off,
                    size: 20,
                    color: emphasized ? colors.danger : colors.textSecondary,
                  )
                : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 2,
                  children: [
                    Text(
                      boat.label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: colors.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(coachMetrics(boat, status.ageSec),
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: colors.textPrimary)),
                  ],
                ),
                const SizedBox(height: 2),
                Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (boat.battery != null)
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(
                            lowBattery
                                ? Icons.battery_alert
                                : Icons.battery_full,
                            size: 16,
                            color: lowBattery
                                ? colors.danger
                                : colors.textSecondary,
                          ),
                          Text(
                            '${boat.battery}%',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: lowBattery
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: lowBattery
                                  ? colors.danger
                                  : colors.textPrimary,
                            ),
                          ),
                        ]),
                      Text(
                        '${status.ageSec.round()}秒前',
                        style: TextStyle(
                            fontSize: 12, color: colors.textSecondary),
                      ),
                    ]),
                // IDは人には読めないので、同じ札の艇が並んで見分けが
                // 要るときだけ出す(同名は許している)。
                if (showId)
                  Text(
                    'ID $shortId',
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                if (warning != null)
                  Row(
                    children: [
                      Icon(Icons.campaign, size: 16, color: colors.danger),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          // 漕手に鳴っている音。継続時間で様子見か対応かを決める。
                          '${warning.listLabel}  '
                          '${_durationLabel(DateTime.now().difference(warning.since))}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: colors.danger,
                          ),
                        ),
                      ),
                    ],
                  ),
                if (hasAnomaly)
                  Text(
                    // 「いつから」が分からないと、様子見か即対応かを
                    // コーチが判断できない。初検知からの経過を添える。
                    // これは強調度によらず全種類で出す。
                    [
                      anomaly.label,
                      if (anomaly.continuedLabel(DateTime.now()) != null)
                        anomaly.continuedLabel(DateTime.now())!,
                    ].join('  '),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          emphasized ? FontWeight.bold : FontWeight.normal,
                      color: emphasized ? colors.danger : colors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          if (onShowStrokeTrace != null)
            IconButton(
              icon: const Icon(Icons.show_chart, size: 20),
              color: colors.primary,
              visualDensity: VisualDensity.compact,
              // 濡れた手でも押せるよう44pxを確保する。
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              tooltip: '1ストロークの艇速変化',
              onPressed: () => onShowStrokeTrace!(boat.boatId, boat.label),
            ),
        ],
      ),
    );
    if (onTapBoat == null) return row;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => onTapBoat(boat.boatId),
        borderRadius: BorderRadius.circular(10),
        child: Semantics(
          button: true,
          label: '${boat.label}。タップすると地図がこの艇の位置へ動きます',
          child: row,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final seen = <String>{};
    final duplicateLabels = <String>{
      for (final s in statuses)
        if (!seen.add(s.boat.label)) s.boat.label,
    };
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: colors.card.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (observerWarnings != null)
            Align(
              alignment: Alignment.centerRight,
              child: _vibrationSwitch(context),
            ),
          if (backgroundAlerts != null) _backgroundAlertSwitches(context),
          if (statuses.isEmpty)
            const AppEmptyView(
              icon: Icons.rowing,
              title: '航行中の艇はありません',
            )
          else ...[
            Text(
              '${statuses.length}隻',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: colors.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            ...statuses.map((status) => _row(context, status,
                showId: duplicateLabels.contains(status.boat.label))),
          ],
        ],
      ),
    );
  }
}
