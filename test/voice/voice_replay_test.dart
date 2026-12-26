import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/config/voice_replay_config.dart';
import 'package:rowing_navigator/theme/app_theme.dart';
import 'package:rowing_navigator/voice/voice_recorder.dart';
import 'package:rowing_navigator/voice/voice_replay_screen.dart';
import 'package:rowing_navigator/voice/voice_replay_store.dart';
import 'package:rowing_navigator/voice/voice_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

Speaker person(String key, {int? talk, bool direct = false}) =>
    (key: key, name: '4+ $key', talk: talk, direct: direct);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late DateTime now;
  late VoiceReplayStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('replay');
    now = DateTime(2026, 12, 26, 9);
    store = VoiceReplayStore(root, 'team', 'me', now: () => now);
    store.folder.createSync(recursive: true);
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<void> save(VoiceReplayStore s, DateTime at,
      {String name = '後藤', bool direct = false, int bytes = 10}) async {
    s.folder.createSync(recursive: true);
    final path = s.temporary();
    File(path).openSync(mode: FileMode.write)
      ..truncateSync(bytes)
      ..closeSync();
    await s.keep(path,
        at: at,
        length: const Duration(milliseconds: 2400),
        direct: direct,
        name: name);
  }

  group('保存', () {
    test('日時・名前・宛先・長さを、新しい順に読み戻せる', () async {
      await save(store, now, name: '4+ 後藤/光.正');
      await save(store, now.add(const Duration(seconds: 5)),
          name: '監' * 80, direct: true);
      final list = await store.list();
      expect(list.map((r) => r.name), ['監' * 30, '4+ 後藤/光.正']);
      expect(list.map((r) => r.direct), [true, false]);
      expect(list.last.at, now);
      expect(list.last.length, const Duration(milliseconds: 2400));
    });

    test('31日で消える。その直前までは残る', () async {
      await save(store, now);
      now = now.add(voiceReplayKeep - const Duration(seconds: 1));
      expect(await store.list(), hasLength(1));
      now = now.add(const Duration(seconds: 1));
      expect(await store.list(), isEmpty);
      expect(store.folder.listSync(), isEmpty);
    });

    test('300MBを超えたら、別のチームの分も合わせて古い順に消す', () async {
      final other = VoiceReplayStore(root, 'other', 'me', now: () => now);
      const size = 100 * 1000 * 1000;
      await save(other, now.subtract(const Duration(days: 3)), bytes: size);
      await save(store, now.subtract(const Duration(days: 2)), bytes: size);
      await save(store, now.subtract(const Duration(days: 1)), bytes: size);
      expect(await other.list(), hasLength(1));
      await save(store, now, bytes: 1);
      expect(await other.list(), isEmpty);
      expect(await store.list(), hasLength(3));
    });

    test('アカウントとチームが違えば見えない', () async {
      await save(store, now);
      for (final s in [
        VoiceReplayStore(root, 'team', 'you', now: () => now),
        VoiceReplayStore(root, 'other', 'me', now: () => now),
      ]) {
        expect(await s.list(), isEmpty);
      }
    });

    test('録音の途中で終わった分は一覧に出ず、次の開始時に消える', () async {
      File(store.temporary()).writeAsStringSync('x');
      await save(store, now);
      expect(await store.list(), hasLength(1));
      await store.clean();
      expect(store.folder.listSync(), hasLength(1));
    });
  });

  group('録音', () {
    late VoiceRecorder recorder;
    late List<String> calls;
    late Set<String> heard;
    late bool canStart;
    late Map<String, String> open;

    setUp(() async {
      calls = [];
      heard = {'pc:1', 'pc:2', 'pc:3'};
      canStart = true;
      open = {};
      messenger.setMockMethodCallHandler(voiceReplayChannel, (call) async {
        final tap = (call.arguments as Map?)?['tap'] as String?;
        if (tap != null) calls.add('${call.method} $tap');
        switch (call.method) {
          case 'prepare':
            return true;
          case 'start':
            if (!canStart) return false;
            File(call.arguments['path'] as String).writeAsStringSync('voice');
            open[tap!] = call.arguments['path'] as String;
            return true;
          case 'stop':
            if (open.remove(tap) == null) return null;
            return {'ok': true, 'seconds': 1.5, 'heard': heard.contains(tap)};
        }
        return null;
      });
      recorder = VoiceRecorder(() async => store);
      await recorder.open();
      await recorder.attach('pc', [
        {'mid': '1', 'from': 'a', 'direct': false},
        {'mid': '2', 'from': 'a', 'direct': true},
        {'mid': '3', 'from': 'a', 'direct': true},
        {'mid': '4', 'from': 'b', 'direct': false},
      ]);
    });
    tearDown(() {
      recorder.dispose();
      messenger.setMockMethodCallHandler(voiceReplayChannel, null);
    });
    test('Android用に、経路ごとの音声の名前も渡す', () async {
      Object? sent;
      messenger.setMockMethodCallHandler(voiceReplayChannel, (call) async {
        sent = call.arguments;
        return null;
      });
      await recorder.attach('pc', [
        {'mid': '1', 'from': 'a', 'direct': false},
        {'mid': '2', 'from': 'b', 'direct': false},
      ], {
        '1': 'voice-a',
        '9': 'old'
      });
      expect(sent, {
        'pc': 'pc',
        'mids': ['1', '2'],
        'tracks': {'1': 'voice-a'}
      });
    });

    Future<void> wait([int ms = 500]) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    test('話している間だけ録り、終わりは少し待ってから閉じる', () async {
      recorder.follow([person('a'), person('b')]);
      expect(calls, isEmpty);
      recorder.follow([person('a', talk: 1), person('b')]);
      recorder.follow([person('a', talk: 1), person('b')]);
      recorder.follow([person('a'), person('b')]);
      await wait(100);
      expect(calls, ['start pc:1']);
      await wait();
      expect(calls, ['start pc:1', 'stop pc:1']);
      final saved = (await store.list()).single;
      expect((saved.name, saved.direct), ('4+ a', false));
    });

    test('続けて話しても、2人同時でも、発話ごとに分かれる', () async {
      heard.add('pc:4');
      recorder.follow([person('a', talk: 1)]);
      now = now.add(const Duration(seconds: 2));
      recorder.follow([person('a', talk: 2), person('b', talk: 1)]);
      recorder.follow([]);
      await wait();
      expect(calls.take(3), ['start pc:1', 'stop pc:1', 'start pc:1']);
      expect(await store.list(), hasLength(3));
    });

    test('個別の声は個別の経路だけから、声の入っていた分だけ残す', () async {
      heard = {'pc:1', 'pc:3'};
      recorder.follow([person('a', talk: 1, direct: true)]);
      await wait(50);
      expect(calls, ['start pc:2', 'start pc:3']);
      recorder.follow([]);
      await wait();
      expect((await store.list()).single.direct, isTrue);
      expect(store.folder.listSync(), hasLength(1));
    });

    test('話の途中で退出しても、そこまでの声が残る', () async {
      recorder.follow([person('a', talk: 1)]);
      recorder.follow([]);
      await recorder.detach('pc');
      await wait(100);
      expect(await store.list(), hasLength(1));
    });

    test('経路の準備が遅れたら、できてから録る', () async {
      recorder.follow([person('c', talk: 1)]);
      expect(calls, isEmpty);
      await recorder.attach('pc', [
        {'mid': '9', 'from': 'c', 'direct': false}
      ]);
      recorder.follow([person('c', talk: 1)]);
      expect(calls, ['start pc:9']);
    });

    test('保存できなければ止めて知らせ、次の参加でもう一度試す', () async {
      canStart = false;
      recorder.follow([person('a', talk: 1)]);
      await wait(50);
      expect(recorder.problem.value, contains('保存ができていません'));
      recorder.follow([person('b', talk: 1)]);
      expect(calls.where((c) => c.startsWith('start')), hasLength(1));
      await recorder.open();
      expect(recorder.problem.value, isNull);
    });
  });

  group('画面', () {
    late List<String> calls;
    setUp(() {
      calls = [];
      messenger.setMockMethodCallHandler(voiceReplayChannel, (call) async {
        calls.add(call.method);
        return call.method == 'play' ? true : null;
      });
    });
    tearDown(
        () => messenger.setMockMethodCallHandler(voiceReplayChannel, null));

    Future<void> settle(WidgetTester tester) async {
      // ファイルの読み書きは1段ずつしか進まないので、何度も回す。
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> show(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: VoiceReplayScreen(open: () async => store)));
      await settle(tester);
    }

    testWidgets('絞り込み、再生、一時停止、削除ができる', (tester) async {
      await tester.runAsync(() async {
        await save(store, now, name: '後藤');
        await save(store, now.add(const Duration(minutes: 1)),
            name: '田中', direct: true);
      });
      await show(tester);
      expect(find.text('12月26日(土)'), findsOneWidget);
      expect(find.text('09:00:00・全体・3秒'), findsOneWidget);
      await tester.tap(find.text('個別'));
      await tester.pump();
      expect(find.text('後藤'), findsNothing);
      await tester.tap(find.text('田中'));
      await settle(tester);
      expect(find.byIcon(Icons.pause_circle), findsOneWidget);
      VoiceReplayPlayer.instance.pause();
      await tester.pump();
      expect(find.byIcon(Icons.pause_circle), findsNothing);
      expect(calls, ['play', 'pause']);
      await tester.tap(find.byIcon(Icons.delete_outline));
      await settle(tester);
      expect(find.text('田中'), findsNothing);
      expect(store.folder.listSync(), hasLength(1));
    });

    testWidgets('開いたままでも、期限の過ぎた声は再生しない', (tester) async {
      await tester.runAsync(() => save(store, now));
      await show(tester);
      now = now.add(voiceReplayKeep);
      await tester.tap(find.text('後藤'));
      await settle(tester);
      expect(calls, isNot(contains('play')));
      expect(find.text('後藤'), findsNothing);
    });

    testWidgets('参加前の説明は、同意したときだけ覚える', (tester) async {
      SharedPreferences.setMockInitialValues({});
      late BuildContext context;
      await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Builder(builder: (c) {
            context = c;
            return const SizedBox();
          })));
      final no = askVoiceConsent(context, 'me');
      await tester.pumpAndSettle();
      expect(find.textContaining('1か月(最長31日、合計300MBまで'), findsOneWidget);
      await tester.tap(find.text('あとで'));
      await tester.pumpAndSettle();
      expect(await no, isFalse);
      expect(await hasVoiceConsent('me'), isFalse);
      final yes = askVoiceConsent(context, 'me');
      await tester.pumpAndSettle();
      await tester.tap(find.text('同意して参加'));
      await tester.pumpAndSettle();
      expect(await yes, isTrue);
      expect(await hasVoiceConsent('me'), isTrue);
      expect(await hasVoiceConsent('you'), isFalse);
    });
  });
}
