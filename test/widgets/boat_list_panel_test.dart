import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/features/home_map/widgets/boat_list_panel.dart';
import 'package:rowing_navigator/hooks/use_coach_watch.dart';
import 'package:rowing_navigator/hooks/use_observer_warning_alerts.dart';
import 'package:rowing_navigator/services/observer_warning_notifier.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/theme/app_theme.dart';
import 'package:rowing_navigator/types/boat_type.dart';

void main() {
  Boat makeBoat(
          {int? spm, String boatId = 'boat-1234', String displayName = '後藤'}) =>
      Boat(
        boatId: boatId,
        displayName: displayName,
        boatType: BoatType.r_1x,
        lat: 36.0,
        lng: 140.0,
        heading: 180,
        speed: 2.5,
        spm: spm,
        timestamp: DateTime.utc(2026, 7, 20),
        battery: 80,
      );

  BoatAnomaly makeAnomaly(BoatAnomalyKind kind,
          {String boatId = 'boat-1234'}) =>
      BoatAnomaly(
        boatId: boatId,
        displayName: '後藤',
        kind: kind,
        // 継続時間ラベルが出る長さにする(30秒以上)。
        detectedAt: DateTime.now().subtract(const Duration(minutes: 3)),
      );

  Future<void> pumpPanel(
    WidgetTester tester,
    List<BoatStatus> statuses,
  ) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: BoatListPanel(statuses: statuses)),
    ));
  }

  /// 行の枠線色。強調していない行は枠線を持たない。
  Color? rowBorderColor(WidgetTester tester) {
    final decorations = tester
        .widgetList<Container>(find.byType(Container))
        .map((container) => container.decoration)
        .whereType<BoxDecoration>()
        .where((decoration) => decoration.border != null);
    if (decorations.isEmpty) return null;
    return (decorations.first.border! as Border).top.color;
  }

  testWidgets('地図と一覧は次のスキャン前にも同じ艇速とレートを使い、古い値を隠す', (tester) async {
    final boat = makeBoat(spm: 28);
    final live = liveCoachStatuses(
        [BoatStatus(boat: makeBoat(), ageSec: 5)], [boat], boat.timestamp);
    expect(coachMetrics(live.single.boat, live.single.ageSec),
        '3:20 /500m  28 spm');
    await pumpPanel(tester, live);
    expect(find.text('3:20 /500m  28 spm'), findsOneWidget);
    await pumpPanel(tester, [BoatStatus(boat: boat, ageSec: 13)]);
    expect(find.text('--:-- /500m  — spm'), findsOneWidget);
    await pumpPanel(tester, [BoatStatus(boat: makeBoat(), ageSec: 1)]);
    expect(find.text('3:20 /500m  — spm'), findsOneWidget);
  });
  testWidgets('狭い画面でも長い艇名と数値、電池、グラフ操作を残す', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: BoatListPanel(
          statuses: [
            BoatStatus(
                boat: makeBoat(spm: 31, displayName: '非常に長い艇名の表示テスト'),
                ageSec: 2)
          ],
          onShowStrokeTrace: (_, __) {},
        ))));
    expect(tester.takeException(), isNull);
    expect(find.text('3:20 /500m  31 spm'), findsOneWidget);
    expect(find.text('80%'), findsOneWidget);
    expect(find.byIcon(Icons.show_chart), findsOneWidget);
  });

  testWidgets('監視一覧は艇種と名前を並べて表示する', (tester) async {
    final four = Boat(
      boatId: 'boat-5678',
      displayName: '後藤',
      boatType: BoatType.r_4p,
      lat: 36.0,
      lng: 140.0,
      heading: 180,
      speed: 2.5,
      timestamp: DateTime.utc(2026, 7, 20),
    );
    await pumpPanel(tester, [BoatStatus(boat: four, ageSec: 2)]);

    expect(find.text('4+ 後藤'), findsOneWidget);
    // IDは人には読めないので、見分けが要らなければ出さない。
    expect(find.textContaining('ID '), findsNothing);
  });

  testWidgets('同じ札の艇が並ぶときだけIDで見分ける', (tester) async {
    Boat goto(String id) => Boat(
          boatId: id,
          displayName: '後藤',
          boatType: BoatType.r_1x,
          lat: 36.0,
          lng: 140.0,
          heading: 180,
          speed: 2.5,
          timestamp: DateTime.utc(2026, 7, 20),
        );
    await pumpPanel(tester, [
      BoatStatus(boat: goto('aaaa-1'), ageSec: 2),
      BoatStatus(boat: goto('bbbb-2'), ageSec: 2),
    ]);

    expect(find.text('ID aaaa'), findsOneWidget);
    expect(find.text('ID bbbb'), findsOneWidget);
  });

  testWidgets('監視一覧に名前を表示する', (tester) async {
    await pumpPanel(tester, [BoatStatus(boat: makeBoat(), ageSec: 2)]);

    expect(find.text('1x 後藤'), findsOneWidget);
  });

  testWidgets('異常が無ければ強調しない', (tester) async {
    await pumpPanel(tester, [BoatStatus(boat: makeBoat(), ageSec: 2)]);

    expect(rowBorderColor(tester), isNull);
    // 正常な行には印を出さない(異常の印を埋もれさせない)。
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(find.byIcon(Icons.warning), findsNothing);
  });

  group('強調度は異常の重さに合わせる', () {
    testWidgets('長時間停止(沈の疑い)は赤枠で強く出す', (tester) async {
      await pumpPanel(tester, [
        BoatStatus(
          boat: makeBoat(),
          ageSec: 4,
          anomaly: makeAnomaly(BoatAnomalyKind.stopped),
        ),
      ]);

      expect(rowBorderColor(tester), AppColors.light.danger);
      expect(find.byIcon(Icons.warning), findsOneWidget);
    });

    testWidgets('更新途絶は日常的なので控えめに出す', (tester) async {
      // 停止中送信10秒 + 画面OFF + ジッタで普通に起こる。赤枠で出すと
      // 一覧が常時赤くなり、本当にまずい艇が埋もれる(原則4)。
      await pumpPanel(tester, [
        BoatStatus(
          boat: makeBoat(),
          ageSec: 120,
          anomaly: makeAnomaly(BoatAnomalyKind.lost),
        ),
      ]);

      expect(rowBorderColor(tester), isNull);
      expect(find.byIcon(Icons.warning), findsNothing);
      expect(find.byIcon(Icons.cloud_off), findsOneWidget);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.cloud_off)).color,
        AppColors.light.textSecondary,
      );

      final anomalyText = tester.widget<Text>(find.textContaining('更新途絶'));
      expect(anomalyText.style?.color, AppColors.light.textSecondary);
      expect(anomalyText.style?.fontWeight, isNot(FontWeight.bold));
    });
  });

  group('強調度を下げても情報は減らさない', () {
    for (final kind in BoatAnomalyKind.values) {
      testWidgets('${kind.name}: ラベル・継続時間・最終更新秒数を残す', (tester) async {
        final anomaly = makeAnomaly(kind);
        await pumpPanel(tester, [
          BoatStatus(boat: makeBoat(), ageSec: 95, anomaly: anomaly),
        ]);

        // ラベルと「◯分前から」は同じ Text に入る。
        expect(find.textContaining(anomaly.label), findsOneWidget);
        expect(find.textContaining('分前から'), findsOneWidget);
        expect(find.text('95秒前'), findsOneWidget);
        expect(find.text('1x 後藤'), findsOneWidget);
        expect(find.text('80%'), findsOneWidget);
      });
    }
  });

  testWidgets('行をタップするとその艇のIDを返す', (tester) async {
    final tapped = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: BoatListPanel(
          statuses: [
            BoatStatus(boat: makeBoat(boatId: 'boat-a'), ageSec: 2),
            BoatStatus(boat: makeBoat(boatId: 'boat-b'), ageSec: 3),
          ],
          onTapBoat: tapped.add,
        ),
      ),
    ));

    await tester.tap(find.byType(InkWell).last);
    await tester.pump();

    expect(tapped, ['boat-b']);
  });

  testWidgets('onTapBoat が無いときは従来どおり表示専用', (tester) async {
    await pumpPanel(tester, [BoatStatus(boat: makeBoat(), ageSec: 2)]);

    expect(find.byType(InkWell), findsNothing);
  });

  testWidgets('濡れた手でも押せる高さを行が確保する', (tester) async {
    final tapped = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: BoatListPanel(
          statuses: [BoatStatus(boat: makeBoat(), ageSec: 2)],
          onTapBoat: tapped.add,
        ),
      ),
    ));

    expect(
      tester.getSize(find.byType(InkWell)).height,
      greaterThanOrEqualTo(44),
    );
  });

  group('漕手に鳴った警告(監視端末)', () {
    UseObserverWarningAlerts alerts({
      Map<String, ObserverBoatWarning> active = const {},
      bool vibration = true,
      void Function(bool)? onChanged,
    }) =>
        UseObserverWarningAlerts(
          active: ValueNotifier(active),
          notifications: ValueNotifier(const []),
          vibrationEnabled: ValueNotifier(vibration),
          setVibrationEnabled: onChanged ?? (_) {},
        );

    Future<void> pump(WidgetTester tester, UseObserverWarningAlerts w) =>
        tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: BoatListPanel(
              statuses: [
                BoatStatus(boat: makeBoat(), ageSec: 2),
                BoatStatus(
                    boat: makeBoat(boatId: 'boat-9999', displayName: '大牧'),
                    ageSec: 2),
              ],
              observerWarnings: w,
            ),
          ),
        ));

    testWidgets('音が鳴っている艇だけに種類・鳴り方・継続時間を出して強調する', (tester) async {
      await pump(
        tester,
        alerts(active: {
          'boat-1234': ObserverBoatWarning(
            boatId: 'boat-1234',
            categoryCode: 'o',
            band: ObserverWarningBand.continuous,
            since: DateTime.now().subtract(const Duration(seconds: 12)),
          ),
        }),
      );
      expect(find.textContaining('警告：他艇に注意（連続音）'), findsOneWidget);
      expect(find.textContaining('12秒'), findsOneWidget);
      // 警告の無い艇に「安全」と出さない
      expect(find.textContaining('安全'), findsNothing);
      expect(rowBorderColor(tester), isNotNull);
    });

    testWidgets('「警告をバイブで知らせる」を切り替えられる', (tester) async {
      final changes = <bool>[];
      await pump(tester, alerts(onChanged: changes.add));
      expect(find.text('警告をバイブで知らせる'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(changes, [false]);
    });

    testWidgets('監視の情報を渡さなければ切替も警告も出さない', (tester) async {
      await pumpPanel(tester, [BoatStatus(boat: makeBoat(), ageSec: 2)]);
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('警告：'), findsNothing);
    });
  });
}
