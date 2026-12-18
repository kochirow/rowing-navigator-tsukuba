import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:rowing_navigator/features/home_map/widgets/nav_setting_modal.dart';
import 'package:rowing_navigator/features/home_map/widgets/warning_audio_volume_sheet.dart';
import 'package:rowing_navigator/services/warning_audio_volume_settings_service.dart';
import 'package:rowing_navigator/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  void setView(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpModal(
    WidgetTester tester, {
    WarningAudioVolume? volume,
    Future<void> Function(double)? onChanged,
    Future<void> Function()? onTest,
  }) async {
    SharedPreferences.setMockInitialValues({});
    setView(tester);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: NavSettingModal(
              onPressStartNav: (_, __) async {},
              onPressTestAudio: onTest ?? () async {},
              warningAudioVolume: volume,
              onWarningAudioVolumeChanged: onChanged,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder verticalScrollable() => find
      .byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      )
      .first;

  testWidgets('音声確認の直上でアプリの警告音量だけを調節できる', (tester) async {
    final volume = WarningAudioVolume()..value = 0.7;
    await pumpModal(tester,
        volume: volume, onChanged: (v) async => volume.value = v);
    final slider = find.byType(Slider);
    final check = find.widgetWithText(OutlinedButton, '音声を確認する');
    await tester.scrollUntilVisible(check, 200,
        scrollable: verticalScrollable());
    await tester.pumpAndSettle();
    expect(slider.hitTestable(), findsOneWidget);
    expect(find.text('70%'), findsOneWidget);
    expect(find.textContaining('スマホ本体の音量 × 下の設定'), findsOneWidget);
    final gap = tester.getTopLeft(check).dy - tester.getBottomLeft(slider).dy;
    expect(gap, inInclusiveRange(0, 32));
    await tester.tap(find.byIcon(Icons.volume_up));
    await tester.pumpAndSettle();
    expect(find.text('0%'), findsOneWidget);
    expect(
        tester
            .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, '音声を確認する'))
            .onPressed,
        isNull);
    await tester.tap(find.byIcon(Icons.volume_off));
    await tester.pumpAndSettle();
    expect(volume.value, 0.7);
    expect(
        tester
            .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, '音声を確認する'))
            .onPressed,
        isNotNull);
    await tester.drag(slider, const Offset(-1000, 0));
    await tester.pumpAndSettle();
    expect(volume.value, 0);
    await tester.drag(slider, const Offset(1000, 0));
    await tester.pumpAndSettle();
    expect(volume.value, 1);
  });

  testWidgets('音量を渡さなければ入口を出さない', (tester) async {
    await pumpModal(tester);
    expect(find.byType(Slider), findsNothing);
  });

  for (final left in [true, false]) {
    testWidgets('地図の${left ? "左" : "右"}で消音・解除、数値から縦スライダー', (tester) async {
      setView(tester);
      final volume = WarningAudioVolume()..value = 0.8;
      await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Align(
                alignment: left ? Alignment.centerLeft : Alignment.centerRight,
                child: WarningAudioVolumeMapButton(
                    volume: volume,
                    onLeft: left,
                    onChanged: (v) async => volume.value = v)),
          )));
      await tester.tap(find.byIcon(Icons.volume_up));
      await tester.pumpAndSettle();
      expect(volume.value, 0);
      expect(find.text('消音中'), findsOneWidget);
      expect(find.byType(Slider), findsNothing);
      await tester.tap(find.byIcon(Icons.volume_off));
      await tester.pumpAndSettle();
      expect(volume.value, 0.8);
      await tester.tap(find.text('80%'));
      await tester.pumpAndSettle();
      final slider = find.byType(Slider);
      expect(slider.hitTestable(), findsOneWidget);
      await tester.drag(slider, const Offset(0, 250));
      await tester.pumpAndSettle();
      expect(volume.value, 0);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(slider, findsNothing);
      await tester.tap(find.text('消音中'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(195, 100));
      await tester.pumpAndSettle();
      expect(slider, findsNothing);
    });
  }
}
