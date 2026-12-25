import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/features/home_map/widgets/nav_widgets.dart';
import 'package:rowing_navigator/features/home_map/widgets/navigation_status_panel.dart';
import 'package:rowing_navigator/models/workout_plan.dart';
import 'package:rowing_navigator/services/warning_audio_volume_settings_service.dart';
import 'package:rowing_navigator/theme/app_theme.dart';

void main() {
  for (final size in [
    const Size(320, 568),
    const Size(360, 720),
    const Size(380, 720),
    const Size(390, 844),
    const Size(568, 320),
  ]) {
    testWidgets('縦横で計器と操作部を分離し、水面のスワイプを通す $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final portrait = size.width < size.height;
      final safe = !portrait
          ? EdgeInsets.zero
          : size.width == 380
              ? const EdgeInsets.fromLTRB(20, 47, 20, 34)
              : const EdgeInsets.only(top: 47, bottom: 34);
      final volume = WarningAudioVolume()..value = .8;
      var page = 0, resets = 0, pans = 0, taps = 0;
      await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: MediaQuery(
              data: MediaQueryData(
                  size: size,
                  padding: safe,
                  viewPadding: safe,
                  textScaler: TextScaler.linear(size.width == 360 ? 2 : 1)),
              child: Scaffold(
                  body: SafeArea(child: LayoutBuilder(builder: (_, box) {
                return Stack(fit: StackFit.expand, children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (_) => pans++,
                    onTap: () => taps++,
                  ),
                  Align(
                      alignment: Alignment.topLeft,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        if (portrait) const SizedBox(height: 56),
                        ConstrainedBox(
                            constraints: BoxConstraints(
                                maxWidth: portrait
                                    ? double.infinity
                                    : box.maxWidth * .305,
                                maxHeight:
                                    box.maxHeight * (portrait ? .4 : .72)),
                            child: SingleChildScrollView(
                                child: NavigationStatusPanel(
                              spatial: true,
                              portraitCompact: portrait,
                              compact: !portrait,
                              paceSeconds: 125,
                              distanceMeters: 19452,
                              sessionStartedAt: null,
                              spm: 20,
                              spmMeasurementEnabled: true,
                              onLowerLeftChanged: (value) => page = value,
                              onLowerReset: () => resets++,
                              onLowerUndo: () => resets--,
                            ))),
                      ])),
                  MapActionControls(
                    navigating: true,
                    split: true,
                    spatial: true,
                    watching: false,
                    following: true,
                    showingBoats: false,
                    workoutRunning: false,
                    volume: WarningAudioVolumeMapButton(
                        spatial: true,
                        volume: volume,
                        onChanged: (v) async => volume.value = v,
                        bottomAligned: true),
                    end:
                        EndNavigationButton(spatial: true, onStop: () async {}),
                    toggleBoatList: () {},
                    fitAll: null,
                    toggleTracking: () {},
                    locate: () {},
                    openWorkout: () {},
                    openMenu: () {},
                  ),
                ]);
              }))))));

      expect(tester.takeException(), isNull);
      if (portrait) {
        final card = tester.getRect(
            find.byKey(const ValueKey('nav-status-card-portrait-compact')));
        expect(card.top, greaterThanOrEqualTo(safe.top + 56));
        expect(card.bottom, lessThanOrEqualTo(safe.top + 152));
        await tester.tapAt(Offset(size.width - 28, safe.top + 28));
        expect(taps, 1);
      }
      final controlRects = [
        find.byType(EndNavigationButton),
        find.byType(WarningAudioVolumeMapButton),
        find.byKey(const ValueKey('riverControls')),
      ].map(tester.getRect).toList();
      for (final (i, rect) in controlRects.indexed) {
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(size.width));
        if (i > 0) expect(rect.left, greaterThan(controlRects[i - 1].right));
      }
      for (final finder in [
        find.byIcon(Icons.stop_circle_outlined),
        find.byIcon(Icons.volume_up),
        find.byIcon(Icons.tune),
        find.byTooltip('追従中'),
        find.byTooltip('ワークアウト'),
        find.byTooltip('メニュー'),
      ]) {
        expect(finder.hitTestable(), findsOneWidget);
      }
      await tester.dragFrom(size.center(Offset.zero), const Offset(0, -45));
      await tester.pumpAndSettle();
      expect(pans, 1);
      await tester.drag(
          find.byKey(const ValueKey('nav-lower-left')), const Offset(0, -53));
      await tester.pumpAndSettle();
      expect(page, 1);
      expect(pans, 1);
      await tester.tap(find.byIcon(Icons.restart_alt_rounded));
      await tester.pumpAndSettle();
      expect(resets, 1);
      await tester.tap(find.text('元に戻す'));
      await tester.pumpAndSettle();
      expect(resets, 0);
      await tester.tap(find.text('80%'));
      await tester.pumpAndSettle();
      final slider = tester.getRect(find.byType(Slider).hitTestable());
      expect(slider.top, greaterThanOrEqualTo(safe.top));
      expect(slider.right, lessThanOrEqualTo(size.width));
      if (portrait) expect(slider.bottom, lessThan(controlRects[2].top));
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('ワークアウト待機中も縦持ちの計器の高さと操作を保つ', (tester) async {
    var started = false, dismissed = false;
    await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: SizedBox(
                width: 320,
                child: NavigationStatusPanel(
                  paceSeconds: 125,
                  distanceMeters: 4500,
                  sessionStartedAt: null,
                  spm: 20,
                  spmMeasurementEnabled: true,
                  portraitCompact: true,
                  spatial: true,
                  workoutPlan: const WorkoutPlan(
                      workUnit: WorkUnit.distance,
                      workValue: 4500,
                      reps: 3,
                      restUnit: RestUnit.time,
                      restValue: 300),
                  onWorkoutStart: () => started = true,
                  onWorkoutDismiss: () => dismissed = true,
                )))));
    expect(
        tester
            .getSize(
                find.byKey(const ValueKey('nav-status-card-portrait-compact')))
            .height,
        lessThanOrEqualTo(96));
    await tester.tap(find.byKey(const ValueKey('workout-main-cell')));
    await tester.tap(find.byKey(const ValueKey('workout-dismiss')));
    expect(started && dismissed, isTrue);
    expect(tester.takeException(), isNull);
  });
}
