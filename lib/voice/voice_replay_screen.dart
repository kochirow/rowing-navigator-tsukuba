import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/voice_replay_config.dart';
import '../services/team_service.dart';
import '../theme/app_theme.dart';
import 'voice_recorder.dart';
import 'voice_replay_store.dart';
import 'voice_sound.dart';

String _consentKey(String uid) =>
    'voice_replay_consent_${voiceReplayConsentVersion}_$uid';

Future<bool> hasVoiceConsent(String uid) async =>
    (await SharedPreferences.getInstance()).getBool(_consentKey(uid)) ?? false;

/// 声が各自の端末に残ることを、通話に参加する前に説明して同意をもらう。
Future<bool> askVoiceConsent(BuildContext context, String uid) async {
  final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
              scrollable: true,
              title: const Text('通話の声の保存について'),
              content: Text('通話の声は、あとで聞き直せるように、受信した人の端末に保存されます。'
                  'あなたの声も、聞いた人の端末に残ります。\n\n'
                  '・保存するもの: 全体への声と、自分あての個別の声\n'
                  '・保存先: 各自の端末のアプリ内だけ(サーバーには残りません)\n'
                  '・期間: 1か月(最長${voiceReplayKeep.inDays}日、'
                  '合計${voiceReplayMaxBytes ~/ 1000000}MBまで。古い順に自動で消えます)\n'
                  '・消し方: メニューの「過去の通話の再生」から、自分の端末の分をいつでも消せます'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('あとで')),
                FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('同意して参加')),
              ]));
  if (ok != true) return false;
  await (await SharedPreferences.getInstance()).setBool(_consentKey(uid), true);
  return true;
}

Future<void> openVoiceReplay(BuildContext context) async {
  final m = TeamService.activeMembership;
  if (m == null) return;
  await Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) => VoiceReplayScreen(
              open: () => VoiceReplayStore.open(m.teamId, m.userId))));
}

class VoiceReplayScreen extends StatefulWidget {
  const VoiceReplayScreen({super.key, required this.open});
  final Future<VoiceReplayStore> Function() open;
  @override
  State<VoiceReplayScreen> createState() => _VoiceReplayScreenState();
}

class _VoiceReplayScreenState extends State<VoiceReplayScreen> {
  final player = VoiceReplayPlayer.instance;
  VoiceReplayStore? store;
  List<VoiceReplay>? all;
  bool failed = false;

  /// null はすべて、true は個別、false は全体。
  bool? direct;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    player.unload();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = store ??= await widget.open();
      final next = await s.list();
      if (mounted) setState(() => all = next);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _toggle(VoiceReplay r) async {
    if (player.playing.value == r.path) return player.pause();
    final messenger = ScaffoldMessenger.of(context);
    // 開いたままの画面でも、期限の過ぎた声は再生しない。
    if (store!.expired(r)) return _load();
    if (!await player.play(r.path, VoiceVolume.instance.value.value)) {
      messenger.showSnackBar(const SnackBar(content: Text('再生できませんでした')));
      await _load();
    }
  }

  Future<void> _remove(VoiceReplay r) async {
    if (player.playing.value == r.path) player.unload();
    await store!.remove(r.path);
    await _load();
  }

  Future<void> _removeAll() async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
                title: const Text('この端末の声をすべて消しますか?'),
                content: const Text('ほかの人の端末に残っている声は消えません。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('キャンセル')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      style: FilledButton.styleFrom(
                          backgroundColor: context.colors.danger),
                      child: const Text('すべて消す'))
                ]));
    if (ok != true) return;
    player.unload();
    await store!.removeAll();
    await _load();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _day(DateTime d) =>
      '${d.month}月${d.day}日(${'月火水木金土日'[d.weekday - 1]})';
  static String _length(Duration d) {
    final s = (d.inMilliseconds / 1000).ceil();
    return s < 60 ? '$s秒' : '${s ~/ 60}分${s % 60}秒';
  }

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final r in all ?? const <VoiceReplay>[])
        if (direct == null || r.direct == direct) r
    ];
    return Scaffold(
        appBar: AppBar(title: const Text('過去の通話の再生'), actions: [
          if (all?.isNotEmpty ?? false)
            IconButton(
                tooltip: 'すべて消す',
                onPressed: _removeAll,
                icon: const Icon(Icons.delete_sweep_outlined))
        ]),
        body: SafeArea(
            child: Column(children: [
          Padding(
              padding: const EdgeInsets.all(12),
              child: SegmentedButton<bool?>(segments: const [
                ButtonSegment(value: null, label: Text('すべて')),
                ButtonSegment(value: false, label: Text('全体')),
                ButtonSegment(value: true, label: Text('個別')),
              ], selected: {
                direct
              }, onSelectionChanged: (s) => setState(() => direct = s.single))),
          Expanded(
              child: failed
                  ? const Center(child: Text('保存した声を読み込めませんでした'))
                  : all == null
                      ? const Center(child: CircularProgressIndicator())
                      : shown.isEmpty
                          ? const Center(
                              child: Padding(
                                  padding: EdgeInsets.all(24),
                                  child: Text('通話で聞いた声が、ここに1か月残ります')))
                          : ValueListenableBuilder(
                              valueListenable: player.playing,
                              builder: (context, playing, _) =>
                                  ListView.builder(
                                      itemCount: shown.length,
                                      itemBuilder: (context, i) =>
                                          _row(shown, i, playing)))),
        ])));
  }

  Widget _row(List<VoiceReplay> shown, int i, String? playing) {
    final r = shown[i];
    final day = _day(r.at);
    final on = playing == r.path;
    return Column(
        key: ValueKey(r.path),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (i == 0 || _day(shown[i - 1].at) != day)
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child:
                    Text(day, style: Theme.of(context).textTheme.titleSmall)),
          ListTile(
              minTileHeight: 56,
              selected: on,
              onTap: () => _toggle(r),
              leading:
                  Icon(on ? Icons.pause_circle : Icons.play_circle, size: 36),
              title: Text(r.name.isEmpty ? '名前なし' : r.name),
              subtitle: Text(
                  '${_two(r.at.hour)}:${_two(r.at.minute)}:${_two(r.at.second)}'
                  '・${r.direct ? '個別' : '全体'}・${_length(r.length)}'),
              trailing: IconButton(
                  tooltip: 'この声を消す',
                  onPressed: () => _remove(r),
                  icon: const Icon(Icons.delete_outline))),
        ]);
  }
}
