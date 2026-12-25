import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/features/home_map/widgets/navigation_status_panel.dart';
import 'package:rowing_navigator/theme/app_theme.dart';
import 'package:rowing_navigator/theme/river_hud.dart';

void main() {
  for (final size in [const Size(640, 320), const Size(844, 390)]) {
    testWidgets('横画面の計器で数値とリセットが収まり、スワイプと取り消しが使える $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      var resets = 0, selected = 0;
      final now = DateTime.utc(2026, 12, 23);
      await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
              body: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxWidth: (size.width - 94) * .305,
                          maxHeight: (size.height - 21) * .72),
                      child: SingleChildScrollView(
                          child: NavigationStatusPanel(
                        compact: true,
                        spatial: true,
                        paceSeconds: 125,
                        distanceMeters: 19452,
                        spm: 20,
                        spmMeasurementEnabled: true,
                        clock: () => now,
                        sessionStartedAt:
                            now.subtract(const Duration(minutes: 73)),
                        onLowerLeftChanged: (metric) => selected = metric,
                        onLowerRightChanged: (_) {},
                        onLowerReset: () => resets++,
                        onLowerUndo: () => resets--,
                      )))))));
      final card = find.byKey(const ValueKey('nav-status-card-compact'));
      expect((tester.widget<Container>(card)).decoration,
          RiverHud.panelDecoration);
      expect(tester.getRect(card).bottom,
          lessThanOrEqualTo((size.height - 21) * .72));
      for (final metric in ['2:05', '20', 'm', 'chrono', 'RESET']) {
        expect(find.text(metric), findsOneWidget);
      }
      await tester.drag(
          find.byKey(const ValueKey('nav-lower-left')), const Offset(0, -51));
      await tester.pumpAndSettle();
      expect(selected, 1);
      await tester.tap(find.text('RESET'));
      await tester.pumpAndSettle();
      expect(resets, 1);
      await tester.tap(find.text('元に戻す'));
      await tester.pumpAndSettle();
      expect(resets, 0);
      expect(tester.takeException(), isNull);
    });
  }
}
