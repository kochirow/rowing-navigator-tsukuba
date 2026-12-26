import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../config/voice_replay_config.dart';

typedef VoiceReplay = ({
  String path,
  DateTime at,
  Duration length,
  bool direct,
  String name,
});

/// 受信した声の置き場所。1発話1ファイルで、一覧に必要なことはすべてファイル名に
/// 持つ。索引を別に持たないので、途中で落ちても一覧と中身が食い違わない。
class VoiceReplayStore {
  VoiceReplayStore(this.root, String team, String uid,
      {this.now = DateTime.now})
      : folder = Directory(
            '${root.path}/${sha256.convert(utf8.encode('$team/$uid'))}');

  static Future<VoiceReplayStore> open(String team, String uid) async {
    final base = await getApplicationSupportDirectory();
    return VoiceReplayStore(Directory('${base.path}/voice_replay'), team, uid);
  }

  final Directory root;

  /// アカウントとチームごとに分ける。
  final Directory folder;
  final DateTime Function() now;
  int _next = 0;

  /// 録音中のファイル。名前が決まるまでは一覧に出ない。
  String temporary() =>
      '${folder.path}/${now().microsecondsSinceEpoch}_${_next++}.part';

  Future<void> keep(String temporary,
      {required DateTime at,
      required Duration length,
      required bool direct,
      required String name}) async {
    // 日本語は名前で使える長さが短いので、長すぎる名前は切る。
    final short = String.fromCharCodes(name.runes.take(30));
    final label = base64Url.encode(utf8.encode(short)).replaceAll('=', '');
    await File(temporary).rename('${folder.path}/${at.millisecondsSinceEpoch}'
        '.${length.inMilliseconds}.${direct ? 'me' : 'all'}.$label.aac');
    await prune();
  }

  static VoiceReplay? _read(String path) {
    final parts = path.split('/').last.split('.');
    if (parts.length != 5 || parts.last != 'aac') return null;
    final at = int.tryParse(parts[0]);
    final length = int.tryParse(parts[1]);
    if (at == null || length == null) return null;
    try {
      return (
        path: path,
        at: DateTime.fromMillisecondsSinceEpoch(at),
        length: Duration(milliseconds: length),
        direct: parts[2] == 'me',
        name: utf8.decode(base64Url.decode(base64Url.normalize(parts[3]))),
      );
    } on FormatException {
      return null;
    }
  }

  bool expired(VoiceReplay r) => now().difference(r.at) >= voiceReplayKeep;

  /// 新しい順。期限切れは消してから返す。
  Future<List<VoiceReplay>> list() async {
    await prune();
    if (!await folder.exists()) return [];
    return [
      await for (final f in folder.list())
        if (_read(f.path) case final r?) r
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  /// 期限と容量は、端末に残る全チーム分の合計で守る。
  Future<void> prune() async {
    if (!await root.exists()) return;
    final all = <({VoiceReplay replay, int size})>[];
    var total = 0;
    await for (final f in root.list(recursive: true)) {
      final replay = f is File ? _read(f.path) : null;
      if (replay == null) continue;
      if (expired(replay)) {
        await remove(replay.path);
        continue;
      }
      final size = (await f.stat()).size;
      if (size < 0) continue;
      total += size;
      all.add((replay: replay, size: size));
    }
    all.sort((a, b) => a.replay.at.compareTo(b.replay.at));
    for (final old in all) {
      if (total <= voiceReplayMaxBytes) break;
      await remove(old.replay.path);
      total -= old.size;
    }
  }

  /// 前回の録音中に終了した分を片付ける。録音を始める前にだけ呼ぶ。
  Future<void> clean() async {
    if (!await root.exists()) return;
    final left = [
      await for (final f in root.list(recursive: true))
        if (f.path.endsWith('.part')) f.path
    ];
    for (final path in left) {
      await remove(path);
    }
  }

  Future<void> remove(String path) async {
    try {
      await File(path).delete();
    } on PathNotFoundException {
      // すでに無い。
    }
  }

  Future<void> removeAll() async {
    for (final r in await list()) {
      await remove(r.path);
    }
  }
}
