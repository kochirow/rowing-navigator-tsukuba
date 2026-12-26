import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/warning_audio_config.dart';
import '../features/home_map/widgets/map_menu_sheet.dart';
import '../features/home_map/widgets/warning_audio_volume_sheet.dart';
import '../services/team_service.dart';
import '../services/warning_audio_volume_settings_service.dart';
import '../types/boat_type.dart';
import 'pilot_build.dart';
import 'rtc_audio.dart';
import 'rtc_link.dart';
import 'voice_recorder.dart';
import 'voice_replay_screen.dart';
import 'voice_replay_store.dart';
import 'voice_session.dart';
import 'voice_sound.dart';

export 'pilot_build.dart' show voicePilotEnabled;

/// 通話が使えるビルドだけ、通話の声の音量も並べる。
Future<void> openVolumeSheet(BuildContext context,
    {required WarningAudioVolume volume,
    required Future<void> Function(double) onChanged}) async {
  if (!voicePilotEnabled) {
    return showWarningAudioVolumeSheet(context,
        volume: volume, onChanged: onChanged);
  }
  final voice = VoiceVolume.instance;
  await voice.load();
  if (!context.mounted) return;
  await showVolumeSheet(context,
      warning: volume,
      onWarningChanged: onChanged,
      voice: voice.value,
      onVoiceChanged: voice.set);
}

MapMenuAction voiceReplayMenuAction(BuildContext context, {String? section}) =>
    MapMenuAction(
        icon: Icons.history,
        title: '過去の通話の再生',
        subtitle: 'この端末で聞いた通話の声',
        section: section,
        onTap: () => openVoiceReplay(context));

class VoiceMapControl extends StatelessWidget {
  const VoiceMapControl(
      {super.key,
      required this.navigating,
      required this.watching,
      required this.boatType});

  /// 航行か監視を始めると通話に入り、終えると退出する。
  final bool navigating, watching;
  final BoatType? boatType;
  @override
  Widget build(BuildContext context) {
    if (!voicePilotEnabled) return const SizedBox.shrink();
    final m = TeamService.activeMembership;
    if (m == null) return const SizedBox.shrink();
    return Align(
        alignment: navigating ? Alignment.bottomRight : Alignment.bottomLeft,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 116),
            child: _Panel(
                key: ValueKey((m.userId, m.teamId)),
                uid: m.userId,
                team: m.teamId,
                active: navigating || watching,
                boat: navigating
                    ? boatType?.displayLabel ?? ''
                    : watching
                        ? '監視'
                        : '')));
  }
}

class _Panel extends StatefulWidget {
  const _Panel(
      {super.key,
      required this.uid,
      required this.team,
      required this.active,
      required this.boat});
  final String uid, team, boat;
  final bool active;
  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> with WidgetsBindingObserver {
  final audio = RtcAudio();
  late final recorder =
      VoiceRecorder(() => VoiceReplayStore.open(widget.team, widget.uid));
  bool _consented = false;
  bool _wasJoined = false;
  Set<(String, int)> _talks = const {};
  late final VoiceSession session = VoiceSession(
      (events) => RtcLink(
          widget.uid, widget.team, audio, recorder, events, session.boat),
      audio,
      () => unawaited(HapticFeedback.mediumImpact()),
      called: () => unawaited(VoiceSound.called()));
  static const channel = MethodChannel('rowing/voice-interruption');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    session.addListener(_watch);
    warningPlayRequests.addListener(_pauseReplay);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'interrupted') {
        _pauseReplay();
        session.interrupted();
      }
      if (call.method == 'ended') session.interruptionEnded();
    });
    unawaited(hasVoiceConsent(widget.uid).then((ok) {
      if (!mounted || !ok) return;
      setState(() => _consented = true);
      _follow();
    }));
  }

  // 声の保存に同意するまでは、航行や監視を始めても自動では参加しない。
  // 説明は地図や警告に重ねず、参加ボタンを押したときに出す。
  Future<void> _join() async {
    if (!_consented) {
      if (!await askVoiceConsent(context, widget.uid) || !mounted) return;
      setState(() => _consented = true);
      if (widget.active) return _follow();
    }
    await session.join();
  }

  static void _pauseReplay() => VoiceReplayPlayer.instance.pause();

  void _watch() {
    if (session.joined && !_wasJoined) unawaited(recorder.open());
    _wasJoined = session.joined;
    recorder.follow(session.people);
    final talks = {
      for (final p in session.people)
        if (p.talk case final talk?) (p.key, talk)
    };
    if (session.sending || talks.difference(_talks).isNotEmpty) _pauseReplay();
    _talks = talks;
  }

  @override
  void didUpdateWidget(_Panel old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active || old.boat != widget.boat) _follow();
  }

  // 通話の準備が航行や監視の開始を待たせないよう、画面を描いた後に行う。
  void _follow() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          session.follow(
              active: widget.active && _consented, boat: widget.boat);
        }
      });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    session.visible(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    warningPlayRequests.removeListener(_pauseReplay);
    channel.setMethodCallHandler(null);
    session.dispose();
    recorder.dispose();
    super.dispose();
  }

  void roster() {
    if (session.sending) return;
    final sound = VoiceSound.summary();
    final chosen = <String>{};
    showModalBottomSheet<void>(
        context: context,
        builder: (context) => SafeArea(
            child: StatefulBuilder(
                builder: (context, update) => ListenableBuilder(
                    listenable: session,
                    builder: (context, _) {
                      // 退出した人は選択からも外す。
                      chosen.retainAll(session.people.map((p) => p.key));
                      return ListView(shrinkWrap: true, children: [
                        ListTile(
                            title: const Text('全体通話・陸上試験'),
                            subtitle: Text(session.notice ?? session.status),
                            trailing: TextButton(
                                onPressed: () {
                                  session.leave();
                                  Navigator.pop(context);
                                },
                                child: const Text('退出'))),
                        ListTile(
                            leading: const Icon(Icons.history),
                            title: const Text('過去の通話の再生'),
                            subtitle: ValueListenableBuilder(
                                valueListenable: recorder.problem,
                                builder: (_, problem, __) =>
                                    Text(problem ?? 'この端末で聞いた通話の声')),
                            onTap: () {
                              Navigator.pop(context);
                              openVoiceReplay(this.context);
                            }),
                        if (session.people.isNotEmpty)
                          ListTile(
                              title: FilledButton.tonal(
                                  onPressed: chosen.isEmpty
                                      ? null
                                      : () {
                                          session.choose(session.people.where(
                                              (p) => chosen.contains(p.key)));
                                          Navigator.pop(context);
                                        },
                                  child: Text(chosen.isEmpty
                                      ? '個別に話す相手を選ぶ'
                                      : '選んだ${chosen.length}人の個別ボタンを作る'))),
                        for (final p in session.people)
                          ListTile(
                              key: ValueKey((p.key, p.talk)),
                              leading: Checkbox(
                                  value: chosen.contains(p.key),
                                  onChanged: (on) => update(() => on == true
                                      ? chosen.add(p.key)
                                      : chosen.remove(p.key))),
                              title: Text(p.name),
                              subtitle: Text(p.talk == null
                                  ? '参加中'
                                  : p.direct
                                      ? '個別に送信中'
                                      : '全体に送信中'),
                              trailing: p.talk == null
                                  ? null
                                  : TextButton(
                                      onPressed: null,
                                      onLongPress: () => session.stopOther(p),
                                      child: const Text('長押しで今回の送信を停止'))),
                        ListTile(
                            subtitle: FutureBuilder(
                                future: sound,
                                builder: (_, s) => Text(s.data ?? ''))),
                      ]);
                    }))));
  }

  Widget _direct(DirectButton b) {
    final sending = session.sending && session.target?.slot == b.slot;
    final usable = session.ready && b.ready;
    final names = b.names.length == 1
        ? b.names.single
        : '${b.names.first} ほか${b.names.length - 1}人';
    return Padding(
        key: ValueKey((b.slot, b.id)),
        padding: const EdgeInsets.only(bottom: 8),
        child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => session.down(e.pointer, to: b),
            onPointerUp: (e) => session.up(e.pointer),
            onPointerCancel: (e) => session.up(e.pointer),
            child: Container(
                width: 108,
                height: 52,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: sending
                        ? Colors.deepOrange.shade900
                        : usable
                            ? Colors.teal.shade900
                            : Colors.blueGrey.shade800),
                child: Text(
                    sending
                        ? '個別に送信中 ${session.seconds}秒'
                        : usable
                            ? '個別 $names'
                            : '準備中 $names',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)))));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([session, VoiceVolume.instance.value]),
      builder: (context, _) {
        final speakers = session.people
            .where((p) => p.talk != null)
            .map((p) => p.direct ? '個別 ${p.name}' : p.name)
            .join('・');
        final everyone = session.sending && session.target == null;
        final label = everyone
            ? '送信中 ${session.seconds}秒'
            : session.people.isEmpty
                ? '相手待ち'
                : '押して全体';
        return SizedBox(
            width: 112,
            child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                    width: 112,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      if (!session.joined)
                        FilledButton(
                            onPressed: _join, child: Text(session.status))
                      else ...[
                        for (final b in session.buttons) _direct(b),
                        FilledButton(
                            onPressed: roster,
                            style: FilledButton.styleFrom(
                                padding: const EdgeInsets.all(6)),
                            child: Text(
                                session.notice ??
                                    (VoiceVolume.instance.value.value == 0
                                        ? '声を消音中'
                                        : speakers.isEmpty
                                            ? '${session.people.length + 1}人・退出'
                                            : speakers),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis)),
                        const SizedBox(height: 56),
                        Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: (e) => session.down(e.pointer),
                            onPointerUp: (e) => session.up(e.pointer),
                            onPointerCancel: (e) => session.up(e.pointer),
                            child: Container(
                                width: 108,
                                height: 108,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: everyone
                                        ? (session.seconds >= 30
                                            ? Colors.red.shade900
                                            : Colors.deepOrange.shade900)
                                        : session.ready &&
                                                session.people.isNotEmpty
                                            ? Colors.blue.shade900
                                            : Colors.blueGrey.shade800),
                                child: Text(
                                    session.ready ? label : session.status,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold))))
                      ]
                    ]))));
      });
}
