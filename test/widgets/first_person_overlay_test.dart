import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/config/map_style_config.dart';
import 'package:rowing_navigator/features/home_map/widgets/first_person_overlay.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';

void main() {
  final arrow = find.byKey(const ValueKey('courseArrow'));
  Future<void> show(WidgetTester tester, Size size, CourseStatus? status,
      {double? degrees, String? paused, VoidCallback? onTap}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        home: Stack(fit: StackFit.expand, children: [
      GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap),
      FirstPersonOverlay(
          selfX: size.width > size.height ? firstPersonLandscapeX : .5,
          status: status,
          correctionDegrees: degrees,
          paused: paused),
    ])));
    expect(tester.takeException(), isNull);
  }

  for (final size in [
    const Size(844, 390),
    const Size(667, 375),
    const Size(390, 844)
  ]) {
    testWidgets('艇首は下、右舷は左下、左舷は右下 $size', (tester) async {
      final landscape = size.width > size.height;
      final x = size.width * (landscape ? firstPersonLandscapeX : .5);
      final y = size.height * firstPersonSelfY;
      var tapped = false;
      await show(tester, size, CourseStatus.onCourse,
          degrees: 0, onTap: () => tapped = true);
      expect(find.text('針路良好'), findsOneWidget);
      expect(find.byIcon(Icons.schedule_rounded),
          landscape ? findsOneWidget : findsNothing);
      expect(tester.getCenter(arrow).dx, closeTo(x, .01));
      expect(tester.getCenter(arrow).dy, greaterThan(y));
      await tester.tapAt(tester.getCenter(arrow));
      expect(tapped, isTrue);

      await show(tester, size, CourseStatus.correct, degrees: 30);
      expect(find.text('進路修正'), findsOneWidget);
      expect(tester.getCenter(arrow).dx, lessThan(x));
      expect(tester.getCenter(arrow).dy, greaterThan(y));
      expect(tester.widget<Transform>(arrow).transform.entry(0, 1),
          closeTo(-math.sin(math.pi / 6), .001));
      await show(tester, size, CourseStatus.caution, degrees: -30);
      expect(find.text('針路注意'), findsOneWidget);
      expect(tester.getCenter(arrow).dx, greaterThan(x));
      expect(tester.getCenter(arrow).dy, greaterThan(y));
    });
  }

  testWidgets('測位途絶・警告時に直前の矢印を残さない', (tester) async {
    const size = Size(844, 390);
    await show(tester, size, CourseStatus.correct, degrees: 15);
    await show(tester, size, null, paused: '方位待ち');
    expect(arrow, findsNothing);
    expect(find.text('方位待ち'), findsOneWidget);
    await show(tester, size, null);
    expect(arrow, findsNothing);
    expect(find.text('方位待ち'), findsNothing);
    expect(find.text('進路修正'), findsNothing);
  });
}
