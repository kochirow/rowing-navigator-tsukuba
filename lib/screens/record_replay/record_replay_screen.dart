import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/session_model.dart';
import '../../services/gpx_export_service.dart';
import '../../services/preset_obstacle_service.dart';
import '../../services/session_store_service.dart';
import '../../theme/record_palette.dart';
import '../../types/boat_type.dart';
import '../../widgets/practice_review_launcher.dart';
import '../../widgets/share_origin.dart';
import 'bout_direction.dart';
import 'replay_analysis.dart';
import 'replay_controller.dart';
import 'replay_format.dart';
import 'widgets/detail_sections.dart';
import '../../widgets/session_diagnostic_share_flow.dart';
import 'widgets/metric_chart.dart';
import 'widgets/answer_overlay.dart';
import 'widgets/record_tools.dart';
import 'widgets/replay_map.dart';
import 'widgets/replay_timeline.dart';
import 'widgets/selection_card.dart';
import 'widgets/set_cards.dart';
import 'widgets/set_table.dart';

// # 練習記録リプレイ（記録の詳細画面）
//
// 地図・時間軸・数値・グラフが「時刻1つ・区間1つ」を共有する（設計書 芯1）。
// 上段（地図・再生・時間軸・その瞬間の値）は固定し、下段だけスクロールする。
// 表示専用で、安全経路には何も戻さない。航行中はメニューに出ない（home_map_screen）。
// 仕様: docs/design_notes/2026-09-24_練習記録リプレイ_全面再設計.md

class RecordReplayScreen extends HookWidget {
  final Session session;
  final GpxExportService? exportService;
  final SessionStoreService? sessionStore;

  /// テストで地図（プラットフォームビュー）の代わりに置く部品。
  @visibleForTesting
  final Widget Function(Widget overlay)? mapBuilderForTest;

  const RecordReplayScreen({
    super.key,
    required this.session,
    this.exportService,
    this.sessionStore,
    this.mapBuilderForTest,
  });

  @override
  Widget build(BuildContext context) {
    final p = RecordPalette.of(context);
    final current = useState(session);
    // 解析は開いたときに1回だけ（航跡は評価の保存では変わらない）。
    final analysis =
        useMemoized(() => ReplayAnalysis.compute(session), [session.id]);
    final controller =
        useMemoized(() => ReplayController(analysis), [analysis]);
    useEffect(() => controller.dispose, [controller]);
    useListenable(controller);
    useEffect(() {
      PresetObstacleService().loadChannelCenterlines().then((lines) {
        controller.setDirections(BoutDirectionResolver(
            {for (final e in lines.entries) e.key: e.value.vertices}));
      }).catchError((Object error) {
        // 向きが出ないだけで、記録の表示は続ける。
        debugPrint('Record replay: directions unavailable: $error');
      });
      return null;
    }, [controller]);
    final exporter =
        useMemoized(() => exportService ?? GpxExportService(), [exportService]);
    final store = useMemoized(
        () => sessionStore ?? SessionStoreService(), [sessionStore]);
    final scroll = useScrollController();
    final media = MediaQuery.of(context);
    // 地図は画面の端まで敷き、下端に答えの数字を重ねる(旧版の迫力×視線の順番)。
    final mapHeight =
        (media.size.height * 0.44).clamp(280.0, 420.0) + media.padding.top;

    void scrollToTop() => scroll.animateTo(0,
        duration: const Duration(milliseconds: 300), curve: Curves.easeOut);

    // 診断ログの共有は、見出しのボタンと下の共有カードのどちらからでも1本ずつ。
    final sharingDiagnostics = useState(false);
    final diagnosticsFlowOpen = useRef(false);
    Future<void> shareDiagnostics(Rect origin) async {
      if (diagnosticsFlowOpen.value) return;
      diagnosticsFlowOpen.value = true;
      try {
        final updated = await shareSessionDiagnostics(context,
            session: current.value,
            exporter: exporter,
            store: store,
            origin: origin, onBusyChanged: (v) {
          if (context.mounted) sharingDiagnostics.value = v;
        });
        if (updated != null) current.value = updated;
      } finally {
        diagnosticsFlowOpen.value = false;
      }
    }

    Future<void> shareText(Rect origin) async {
      final c = controller;
      final st = c.selectionStats;
      final s = current.value;
      final head =
          '${s.startedAt.month}/${s.startedAt.day} ${_boatLabel(s.boatTypeName)}';
      final set = c.selectedSet;
      final String text;
      if (set != null) {
        final unit = set.intensity.unit;
        text =
            '$head ${set.index + 1}セット目 ${set.intensity.label} ${set.bouts.length}$unit\n'
            '平均 ${fmtPace(st.paceSecPer500)}/500m SR${st.averageSpm?.round() ?? '--'}'
            ' DPS ${st.averageDps?.toStringAsFixed(1) ?? '--'}m'
            '${set.bouts.length > 1 ? '\n各$unit: ${set.bouts.map((b) => fmtPace(b.stats.paceSecPer500)).join(' / ')}' : ''}';
      } else {
        final laps = c.analysis.analyzer
            .laps(c.selection)
            .where((l) => !l.isPartial)
            .map((l) => fmtDuration(l.range.duration))
            .join(' / ');
        text =
            '$head ${fmtDuration(c.selection.start)}〜${fmtDuration(c.selection.end)}\n'
            '${st.distance.round()}m 平均 ${fmtPace(st.paceSecPer500)}/500m'
            ' SR${st.averageSpm?.round() ?? '--'} DPS ${st.averageDps?.toStringAsFixed(1) ?? '--'}m'
            '${laps.isEmpty ? '' : '\n250mラップ: $laps'}';
      }
      // 起点(押したボタンの位置)が無いと、iPad と iOS 26 以降では
      // 共有シートが出ず、押しても何も起きなかった(2026-10-28)。
      try {
        await SharePlus.instance
            .share(ShareParams(text: text, sharePositionOrigin: origin));
      } catch (_) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('共有シートを開けませんでした。')));
      }
    }

    final s = current.value;
    final header = SafeArea(
      bottom: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(4, 4, 14, 26),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              p.background.withValues(alpha: 0.85),
              p.background.withValues(alpha: 0)
            ],
          ),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          IconButton(
            tooltip: '戻る',
            icon: Icon(Icons.arrow_back, color: p.text),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_dateLabel(s.startedAt),
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: p.textSub)),
                    Text('${_boatLabel(s.boatTypeName)} ・ ${s.seatPosLabel}',
                        style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: p.text)),
                    Text(
                      '${fmtDistance(analysis.track.totalDistance)} ・ '
                      '${fmtDuration(analysis.track.duration)} ・ ${analysis.sets.length}セット',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: p.textSub),
                    ),
                    const SizedBox(height: 8),
                    // 自分の記録はその日の練習の一部なので、同じ日の全艇の動きへ切り替えられる
                    // (2026-12-08 利用者)。全員の記録は Web ページなので、アプリ内のブラウザで開く。
                    // 幅の狭い端末(320pt)では、ログを送るボタンに場所を譲って縮める。
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: _ScopeSwitch(
                        palette: p,
                        onTeam: () =>
                            openPracticeReview(context, day: s.startedAt),
                      ),
                    ),
                  ]),
            ),
          ),
          // スクロールしなくても届く場所に置く(ログの回収が最優先のため)。
          Builder(
            builder: (b) => Padding(
              padding: const EdgeInsets.only(top: 4),
              child: TextButton.icon(
                key: const Key('record-replay-send-log'),
                style: TextButton.styleFrom(
                  foregroundColor: p.text,
                  backgroundColor: p.surface.withValues(alpha: 0.9),
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: StadiumBorder(side: BorderSide(color: p.line)),
                ),
                icon: sharingDiagnostics.value
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(
                        s.isDiagnosticsShared
                            ? Icons.mark_email_read_outlined
                            : Icons.outgoing_mail,
                        size: 18),
                label: Text(s.isDiagnosticsShared ? '送信済み' : 'ログを送る',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700)),
                onPressed: sharingDiagnostics.value
                    ? null
                    : () => shareDiagnostics(shareOriginOf(b)),
              ),
            ),
          ),
        ]),
      ),
    );

    return Scaffold(
      backgroundColor: p.background,
      body: Column(children: [
        SizedBox(
          height: mapHeight,
          child: mapBuilderForTest?.call(header) ??
              ReplayMap(
                controller: controller,
                overlay: header,
                bottomOverlay: AnswerOverlay(controller: controller),
              ),
        ),
        _Player(controller: controller, palette: p),
        // 再生位置の値は、動かしたときだけ地図の下端(答えの上)に出す。
        ReplayTimeline(controller: controller),
        Expanded(
          child: ListView(
            key: const Key('record-replay-scroll'),
            controller: scroll,
            padding: EdgeInsets.only(bottom: 40 + media.padding.bottom),
            children: [
              if (!s.isComplete)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                  child: Text(
                    '航行が正常終了しなかったため、最後のチェックポイントまでを復旧した記録です。',
                    style: TextStyle(fontSize: 12, color: p.metricSpm),
                  ),
                ),
              SetCards(controller: controller),
              SelectionCard(controller: controller, onShare: shareText),
              MetricChartCard(controller: controller),
              DetailSections(controller: controller),
              SetTable(controller: controller, onRowTap: scrollToTop),
              FastestEfforts(controller: controller, onTap: scrollToTop),
              FusionReportCard(controller: controller),
              RecordTools(
                session: s,
                onSessionChanged: (v) => current.value = v,
                exporter: exporter,
                store: store,
                onShareDiagnostics: shareDiagnostics,
                sharingDiagnostics: sharingDiagnostics.value,
                onSeekTo: (t) {
                  controller.seek(t);
                  scrollToTop();
                },
              ),
            ],
          ),
        ),
      ]),
    );
  }

  static String _dateLabel(DateTime t) {
    const wd = ['月', '火', '水', '木', '金', '土', '日'];
    return '${t.year}年${t.month}月${t.day}日(${wd[t.weekday - 1]}) '
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  static String _boatLabel(String name) => boatTypeDisplayLabel(name);
}

/// 「自分」と「部内全員」の切り替え。自分の側がこの画面で、部内全員はその日の Web ページを開く。
class _ScopeSwitch extends StatelessWidget {
  final RecordPalette palette;
  final VoidCallback onTeam;

  const _ScopeSwitch({required this.palette, required this.onTeam});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    Widget seg(String label,
        {required bool selected, VoidCallback? onTap, Key? key}) {
      return Semantics(
        selected: selected,
        button: !selected,
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            constraints: const BoxConstraints(minHeight: 32),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: selected ? p.text : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(label,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: selected ? p.background : p.text)),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: p.surface.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.line),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        seg('自分', selected: true),
        seg('部内全員',
            selected: false,
            onTap: onTeam,
            key: const Key('record-replay-team-view')),
      ]),
    );
  }
}

class _Player extends StatelessWidget {
  final ReplayController controller;
  final RecordPalette palette;
  const _Player({required this.controller, required this.palette});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final c = controller;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 2),
      child: Row(children: [
        Material(
          color: p.accent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: c.togglePlay,
            child: SizedBox.square(
              dimension: 46,
              child: Icon(c.isPlaying ? Icons.pause : Icons.play_arrow,
                  color: p.onAccent, semanticLabel: c.isPlaying ? '停止' : '再生'),
            ),
          ),
        ),
        const SizedBox(width: 10),
        // 倍速は1つのボタンで順に切り替える(操作は畳む)。
        Material(
          color: p.surfaceHigh,
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () {
              const speeds = ReplayController.playbackSpeeds;
              final i = speeds.indexOf(c.speed);
              c.setSpeed(speeds[(i + 1) % speeds.length]);
            },
            child: Container(
              height: 40,
              constraints: const BoxConstraints(minWidth: 56),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text('×${c.speed}',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: p.text)),
            ),
          ),
        ),
        const Spacer(),
        if (c.isTimelineZoomed)
          GestureDetector(
            onTap: c.resetTimeline,
            child: Text('時間軸を全体に戻す',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: p.accent)),
          ),
      ]),
    );
  }
}
