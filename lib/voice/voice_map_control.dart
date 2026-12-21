import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/team_service.dart';
import 'pilot_api.dart';
import 'rtc_link.dart';
import 'voice_session.dart';

class VoiceMapControl extends StatelessWidget {
  const VoiceMapControl({super.key, required this.right});
  final bool right;
  @override
  Widget build(BuildContext context) {
    if (!kDebugMode ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.iOS ||
        !pilotUrl.startsWith('https://')) {
      return const SizedBox.shrink();
    }
    final m = TeamService.activeMembership;
    if (m == null) return const SizedBox.shrink();
    return Align(
        alignment: right ? Alignment.bottomRight : Alignment.bottomLeft,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 116),
            child: _Panel(
                key: ValueKey((m.userId, m.teamId)),
                uid: m.userId,
                team: m.teamId)));
  }
}

class _Panel extends StatefulWidget {
  const _Panel({super.key, required this.uid, required this.team});
  final String uid, team;
  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> with WidgetsBindingObserver {
  late final session = VoiceSession(
      (failed) => RtcLink(widget.uid, widget.team, failed),
      () => unawaited(HapticFeedback.mediumImpact()));
  static const channel = MethodChannel('rowing/voice-interruption');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'interrupted' && session.joined) {
        session.leave('音声中断・再参加');
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    session.visible(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    channel.setMethodCallHandler(null);
    session.dispose();
    super.dispose();
  }

  void roster() {
    if (session.sending) return;
    showModalBottomSheet<void>(
        context: context,
        builder: (context) => SafeArea(
            child: ListenableBuilder(
                listenable: session,
                builder: (context, _) => ListView(shrinkWrap: true, children: [
                      ListTile(
                          title: const Text('全体通話・陸上試験'),
                          subtitle: Text(session.notice ?? session.status),
                          trailing: TextButton(
                              onPressed: () {
                                session.leave();
                                Navigator.pop(context);
                              },
                              child: const Text('退出'))),
                      for (final p in session.people)
                        ListTile(
                            key: ValueKey((p.key, p.talk)),
                            title: Text(p.name),
                            subtitle: Text(p.talk == null ? '参加中' : '送信中'),
                            trailing: p.talk == null
                                ? null
                                : TextButton(
                                    onPressed: null,
                                    onLongPress: () => session.stopOther(p),
                                    child: const Text('長押しで今回の送信を停止'))),
                    ]))));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final speakers = session.people
            .where((p) => p.talk != null)
            .map((p) => p.name)
            .join('・');
        final label = session.sending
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
                            onPressed: session.join,
                            child: Text(session.status))
                      else ...[
                        FilledButton(
                            onPressed: roster,
                            style: FilledButton.styleFrom(
                                padding: const EdgeInsets.all(6)),
                            child: Text(
                                session.notice ??
                                    (speakers.isEmpty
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
                                    color: session.sending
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
