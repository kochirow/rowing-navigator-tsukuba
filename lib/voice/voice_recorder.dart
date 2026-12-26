import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config/voice_replay_config.dart';
import 'voice_replay_store.dart';
import 'voice_session.dart';

const voiceReplayChannel = MethodChannel('rowing/voice-replay');

/// 1つの発話の録音。個別の声は、同じ人からの経路が2つ以上あると、どれで届くか
/// 分からない。全部録り、声が入っていたものだけを残す。
class _Take {
  _Take(this.talk, this.at, this.name, this.direct, this.parts);
  final int talk;
  final DateTime at;
  final String name;
  final bool direct;
  final Map<String, String> parts;
  Timer? tail;
}

/// 受信した声を発話ごとに保存する。失敗しても通話には影響させない。
class VoiceRecorder {
  VoiceRecorder(this._open);
  final Future<VoiceReplayStore> Function() _open;

  /// 保存できていないときの説明。
  final problem = ValueNotifier<String?>(null);

  VoiceReplayStore? _store;
  final _from = <String, ({String key, bool direct})>{};
  final _takes = <String, _Take>{};
  bool _disposed = false;

  Future<void> open() async {
    if (_disposed) return;
    try {
      final store = _store ?? await _open();
      if (_store == null) {
        await store.clean();
        await store.prune();
      }
      final ok = await voiceReplayChannel
          .invokeMethod<bool>('prepare', {'path': store.root.path});
      if (ok != true) return _fail();
      await store.folder.create(recursive: true);
      _store = store;
      if (!_disposed) problem.value = null;
    } catch (_) {
      _fail();
    }
  }

  void _fail() {
    if (!_disposed) problem.value = '聞き直し用の保存ができていません(空き容量を確認)';
  }

  /// [tracks] はサーバーが知らせる、音声経路と話す人の対応。[voices] は経路ごとの
  /// 音声の名前で、Android だけが使う。
  Future<void> attach(String pc, List<Object?> tracks,
      [Map<String, String> voices = const {}]) async {
    final mids = <String>[];
    for (final t in tracks.cast<Map<String, dynamic>>()) {
      final mid = t['mid'] as String;
      mids.add(mid);
      _from['$pc:$mid'] =
          (key: t['from'] as String, direct: t['direct'] == true);
    }
    await voiceReplayChannel.invokeMethod<void>('attach', {
      'pc': pc,
      'mids': mids,
      'tracks': {
        for (final mid in mids)
          if (voices[mid] case final voice?) mid: voice
      }
    });
  }

  Future<void> detach(String pc) async {
    // 話の途中で退出や再接続をしても、そこまでの声は残す。
    for (final MapEntry(:key, value: take) in _takes.entries.toList()) {
      if (take.parts.keys.any((tap) => tap.startsWith('$pc:'))) {
        unawaited(_finish(key, take));
      }
    }
    _from.removeWhere((id, _) => id.startsWith('$pc:'));
    await voiceReplayChannel.invokeMethod<void>('detach', {'pc': pc});
  }

  /// 話している人の変化に合わせて、録音を始めたり終えたりする。
  void follow(List<Speaker> people) {
    final talking = {
      for (final p in people)
        if (p.talk != null) p.key: p
    };
    for (final MapEntry(:key, value: take) in _takes.entries.toList()) {
      final now = talking[key];
      if (now?.talk == take.talk) continue;
      if (now != null) {
        // 続けて話し始めた。前の分をすぐ閉じる。
        unawaited(_finish(key, take));
      } else {
        take.tail ??= Timer(voiceReplayTail, () => _finish(key, take));
      }
    }
    for (final p in talking.values) {
      if (!_takes.containsKey(p.key)) _start(p);
    }
  }

  void _start(Speaker p) {
    final store = _store;
    if (store == null || problem.value != null) return;
    final parts = {
      for (final MapEntry(key: tap, value: from) in _from.entries)
        if (from.key == p.key && from.direct == p.direct) tap: store.temporary()
    };
    // 経路の準備がまだなら、次の知らせでもう一度試す。
    if (parts.isEmpty) return;
    _takes[p.key] = _Take(p.talk!, store.now(), p.name, p.direct, parts);
    for (final MapEntry(key: tap, value: path) in parts.entries) {
      unawaited(voiceReplayChannel
          .invokeMethod<bool>('start', {'tap': tap, 'path': path}).then((ok) {
        if (ok != true && _from.containsKey(tap)) _fail();
      }, onError: (Object _) => _fail()));
    }
  }

  Future<void> _finish(String key, _Take take) async {
    take.tail?.cancel();
    if (_takes[key] != take) return;
    _takes.remove(key);
    await Future.wait([
      for (final MapEntry(key: tap, value: path) in take.parts.entries)
        _close(take, tap, path)
    ]);
  }

  Future<void> _close(_Take take, String tap, String path) async {
    final store = _store!;
    try {
      final r = await voiceReplayChannel
          .invokeMapMethod<String, Object?>('stop', {'tap': tap});
      if (r != null && r['ok'] == true && r['heard'] == true) {
        await store.keep(path,
            at: take.at,
            length:
                Duration(milliseconds: ((r['seconds'] as num) * 1000).round()),
            direct: take.direct,
            name: take.name);
        return;
      }
      if (r != null && r['ok'] != true) _fail();
      await store.remove(path);
    } catch (_) {
      _fail();
    }
  }

  void dispose() {
    for (final MapEntry(:key, value: take) in _takes.entries.toList()) {
      unawaited(_finish(key, take));
    }
    _disposed = true;
  }
}

/// 聞き直しの再生。通話の受信・送信、警告、着信で一時停止し、自動では再開しない。
class VoiceReplayPlayer {
  VoiceReplayPlayer._() {
    voiceReplayChannel.setMethodCallHandler((call) async {
      if (call.method == 'ended') playing.value = null;
    });
  }
  static final instance = VoiceReplayPlayer._();

  /// 再生中のファイル。
  final playing = ValueNotifier<String?>(null);

  Future<bool> play(String path, double volume) async {
    playing.value = path;
    var ok = false;
    try {
      ok = await voiceReplayChannel
              .invokeMethod<bool>('play', {'path': path, 'volume': volume}) ??
          false;
    } catch (_) {
      // 下で止まった扱いにする。
    }
    if (!ok && playing.value == path) playing.value = null;
    return ok;
  }

  void pause() => _halt('pause');

  /// 消すファイルや、閉じた画面の再生を残さない。
  void unload() => _halt('unload', always: true);

  void _halt(String method, {bool always = false}) {
    if (playing.value == null && !always) return;
    playing.value = null;
    unawaited(voiceReplayChannel
        .invokeMethod<void>(method)
        .then((_) {}, onError: (Object _) {}));
  }
}
