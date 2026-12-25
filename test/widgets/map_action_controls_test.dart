import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/config/map_style_config.dart';
import 'package:rowing_navigator/features/home_map/widgets/nav_widgets.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/services/warning_audio_volume_settings_service.dart';
import 'package:rowing_navigator/theme/app_theme.dart';

void main() {
  testWidgets('立体表示の音量と消音は横並びで個別に操作できる', (tester) async {
    final volume = WarningAudioVolume()..value = .8;
    await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: Align(
                alignment: Alignment.bottomLeft,
                child: WarningAudioVolumeMapButton(
                    spatial: true,
                    bottomAligned: true,
                    volume: volume,
                    onChanged: (value) async => volume.value = value)))));
    final sound = find.byIcon(Icons.volume_up);
    final level = find.text('80%');
    expect(tester.getCenter(sound).dx, lessThan(tester.getCenter(level).dx));
    await tester.tap(level);
    await tester.pumpAndSettle();
    expect(find.byType(Slider).hitTestable(), findsOneWidget);
    await tester.tap(sound);
    await tester.pumpAndSettle();
    expect(volume.value, 0);
    await tester.pump(const Duration(seconds: 4));
  });
  testWidgets('立体表示では右の操作をまとめ、アイコンの操作名を残す', (tester) async {
    var toggled = false;
    await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: MapActionControls(
          navigating: true,
          watching: false,
          split: true,
          spatial: true,
          following: true,
          showingBoats: false,
          workoutRunning: false,
          toggleBoatList: () {},
          fitAll: null,
          toggleTracking: () => toggled = true,
          locate: () {},
          openWorkout: () {},
          openMenu: () {},
        ))));
    expect(find.byTooltip('ワークアウト'), findsOneWidget);
    expect(find.byIcon(Icons.my_location_rounded), findsOneWidget);
    await tester.tap(find.byTooltip('追従中'));
    expect(toggled, isTrue);
    expect(tester.getSize(find.byKey(const ValueKey('riverControls'))).width,
        lessThan(180));
  });
  for (final size in [const Size(667, 375), const Size(844, 390)]) {
    testWidgets('横画面で矢印と操作を分け、音量スライダーを画面内に収める $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final volume = WarningAudioVolume()..value = 0.8;
      final safe = size.width > 800
          ? const EdgeInsets.fromLTRB(47, 0, 47, 21)
          : EdgeInsets.zero;
      var tracked = true;
      await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Stack(fit: StackFit.expand, children: [
              const FirstPersonOverlay(
                  selfX: firstPersonLandscapeX,
                  status: CourseStatus.onCourse,
                  correctionDegrees: 0),
              Padding(
                  padding: safe,
                  child: MapActionControls(
                    navigating: true,
                    split: true,
                    watching: false,
                    following: true,
                    showingBoats: false,
                    workoutRunning: false,
                    volume: WarningAudioVolumeMapButton(
                        volume: volume,
                        onChanged: (v) async => volume.value = v,
                        bottomAligned: true),
                    end: EndNavigationButton(onStop: () async {}),
                    toggleBoatList: () {},
                    fitAll: null,
                    toggleTracking: () => tracked = false,
                    locate: () {},
                    openWorkout: () {},
                    openMenu: () {},
                  )),
            ]),
          )));
      expect(tester.takeException(), isNull);
      final arrow = tester.getRect(find.byKey(const ValueKey('courseArrow')));
      for (final finder in [
        find.byType(EndNavigationButton),
        find.byType(WarningAudioVolumeMapButton),
        find.byIcon(Icons.navigation),
        find.byIcon(Icons.timer_outlined),
        find.byIcon(Icons.menu)
      ]) {
        expect(arrow.overlaps(tester.getRect(finder)), isFalse);
      }
      await tester.tap(find.byIcon(Icons.navigation));
      await tester.pumpAndSettle();
      expect(tracked, isFalse);
      await tester.tap(find.text('80%'));
      await tester.pumpAndSettle();
      final slider = find.byType(Slider);
      expect(slider.hitTestable(), findsOneWidget);
      final rect = tester.getRect(slider);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(size.height - safe.bottom));
      expect(rect.overlaps(arrow), isFalse);
      await tester.pump(const Duration(seconds: 4));
    });
  }
}
