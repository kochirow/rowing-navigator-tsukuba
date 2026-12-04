import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/features/home_map/feature_reel/feature_reel.dart';
import 'package:rowing_navigator/features/home_map/feature_reel/reel_kit.dart';
import 'package:rowing_navigator/features/home_map/feature_reel/reel_palette.dart';
import 'package:rowing_navigator/features/home_map/map_menu_layout.dart';
import 'package:rowing_navigator/theme/app_theme.dart';

void main() {
  group('場面', () {
    test('利用者と決めた6つの機能名・順番・長さ', () {
      expect(featureReelScenes.map((s) => s.title), [
        '艇同士の警告',
        '監視',
        '計器表示',
        'ワークアウト機能',
        '障害物の調整・追加',
        '記録の振り返り',
      ]);
      expect(featureReelScenes.map((s) => s.duration),
          [6.5, 6.5, 8.5, 10, 6.5, 10]);
      for (final s in featureReelScenes) {
        expect(s.stillTime, inExclusiveRange(0, s.duration), reason: s.title);
        expect(s.description, isNotEmpty, reason: s.title);
        // 押したときの行き先は、メニューの項目か読み物のどちらか1つ。
        expect((s.destinationMenuItem == null) != (s.destinationPage == null),
            isTrue,
            reason: s.title);
      }
    });

    for (final dark in [false, true]) {
      test('どの時刻でも描ける(${dark ? '暗い' : '明るい'}表示)', () {
        final texts = ReelTextCache();
        for (final s in featureReelScenes) {
          for (var t = 0.0; t <= s.duration; t += 0.05) {
            final rec = ui.PictureRecorder();
            s.paint(
                ReelKit(Canvas(rec),
                    dark ? ReelPalette.dark : ReelPalette.light, texts),
                t);
            rec.endRecording().dispose();
          }
        }
        texts.dispose();
      });
    }

    test('文字の作り置きは上限を超えない', () {
      final texts = ReelTextCache(capacity: 4);
      for (var i = 0; i < 20; i++) {
        texts.get('$i', 12, FontWeight.w700, const Color(0xFF000000));
      }
      final first =
          texts.get('19', 12, FontWeight.w700, const Color(0xFF000000));
      expect(
          identical(first,
              texts.get('19', 12, FontWeight.w700, const Color(0xFF000000))),
          isTrue);
      texts.dispose();
    });
  });

  group('紹介の枠', () {
    final opened = <MapMenuItemId>[];
    setUp(opened.clear);
    tearDown(() => FeatureReelState.debugElapsed = null);

    // テストの時計(pump で進む)を経過時間として渡す。
    void useTestClock(WidgetTester tester) {
      final start = tester.binding.clock.now();
      FeatureReelState.debugElapsed =
          () => tester.binding.clock.now().difference(start);
    }

    Widget app(
            {bool disableAnimations = false,
            Size size = const Size(390, 844)}) =>
        MaterialApp(
          theme: buildAppTheme(),
          home: MediaQuery(
            data: MediaQueryData(
                size: size, disableAnimations: disableAnimations),
            child: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: FeatureReel(onOpenMenuItem: opened.add),
              ),
            ),
          ),
        );

    FeatureReelState state(WidgetTester tester) => tester
        .state<FeatureReelState>(find.byType(FeatureReel, skipOffstage: false));

    testWidgets('場面を順に流し、最後のあとは最初へ戻る', (tester) async {
      useTestClock(tester);
      await tester.pumpWidget(app());
      expect(find.text('艇同士の警告'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 6600));
      expect(find.text('監視'), findsOneWidget);
      expect(state(tester).sceneIndex, 1);
      // 残りの5場面(6.5+8.5+10+6.5+10 = 41.5秒)で1周する。
      for (var i = 0; i < 420; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(state(tester).sceneIndex, 0);
      expect(find.text('艇同士の警告'), findsOneWidget);
    });

    testWidgets('画面を触っている間と、離して3秒は止まる', (tester) async {
      useTestClock(tester);
      await tester.pumpWidget(app());
      await tester.pump(const Duration(seconds: 1));
      final gesture = await tester.startGesture(const Offset(20, 20));
      final before = state(tester).sceneTime;
      await tester.pump(const Duration(seconds: 2));
      expect(state(tester).sceneTime, before);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 2900));
      expect(state(tester).sceneTime, before);
      await tester.pump(const Duration(seconds: 1));
      expect(state(tester).sceneTime, greaterThan(before));
    });

    testWidgets('ほかの画面が上に開いている間はタイマーを止める', (tester) async {
      useTestClock(tester);
      await tester.pumpWidget(app());
      expect(state(tester).isRunning, isTrue);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute<void>(builder: (_) => const Text('上の画面')));
      await tester.pumpAndSettle();
      expect(state(tester).isRunning, isFalse);
      nav.pop();
      await tester.pumpAndSettle();
      expect(state(tester).isRunning, isTrue);
    });

    testWidgets('動きを減らす設定では、代表の1枚を6秒ごとに替える', (tester) async {
      useTestClock(tester);
      await tester.pumpWidget(app(disableAnimations: true));
      await tester.pump(const Duration(milliseconds: 5800));
      expect(state(tester).sceneIndex, 0);
      await tester.pump(const Duration(milliseconds: 500));
      expect(state(tester).sceneIndex, 1);
    });

    testWidgets('押すと、その場面の機能を開く', (tester) async {
      useTestClock(tester);
      await tester.pumpWidget(app());
      await tester.tap(find.byType(FeatureReel));
      expect(opened, [MapMenuItemId.warningSettings]);
    });

    testWidgets('読み上げには機能名と説明を渡す', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(app());
      expect(
        find.bySemanticsLabel(RegExp('^機能の紹介。艇同士の警告。艇どうしが近づくと')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('地図の右下のボタンと重なるときは、その上へ持ち上げる', (tester) async {
      useTestClock(tester);
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final avoid = GlobalKey();
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(375, 667)),
          child: Scaffold(
            body: Stack(children: [
              Positioned(
                right: 17,
                bottom: 60,
                child: SizedBox(key: avoid, width: 56, height: 160),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child:
                      FeatureReel(avoidKey: avoid, onOpenMenuItem: opened.add),
                ),
              ),
            ]),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      final frame = tester.getRect(find
          .descendant(
              of: find.byType(FeatureReel),
              matching: find.byType(GestureDetector))
          .first);
      final button = tester.getRect(find.byKey(avoid));
      expect(frame.bottom, lessThanOrEqualTo(button.top - 8 + 0.5));
      expect(frame.bottom, greaterThan(button.top - 8 - 1));
    });

    testWidgets('低い画面(横向きなど)では出さない', (tester) async {
      useTestClock(tester);
      await tester.pumpWidget(app(size: const Size(844, 390)));
      expect(find.text('艇同士の警告'), findsNothing);
      // 見えない間は描き直しのタイマーも動かさない。
      expect(state(tester).isRunning, isFalse);
    });
  });
}
