import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_painter.dart';
import 'package:rowing_navigator/services/warning_audio_volume_settings_service.dart';
import '../../test/support/river_pass_fixture.dart';
import 'capture_navigation_test.dart' show preview, fonts;

void main() {
  testWidgets('銭亀橋付近での本体の描画命令記録時間', (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.runAsync(fonts);
    final data = (await tester.runAsync(RiverPassFixture.load))!;
    final volume = WarningAudioVolume()..value = .8;
    addTearDown(volume.dispose);
    const size = Size(844, 390);
    tester.view.physicalSize = size * 3;
    for (final reverse in [false, true]) {
      final frames = <RiverPainter>[];
      for (final offset in [-8, -4, 0, 4, 8, 12, 16]) {
        await tester.pumpWidget(
            preview(data.frame(aft: offset, returning: reverse), volume, size));
        await tester.pump(const Duration(milliseconds: 250));
        final paint = find.descendant(
            of: find.byKey(const ValueKey('riverScene')),
            matching: find.byType(CustomPaint));
        final p = tester.widget<CustomPaint>(paint).painter! as RiverPainter;
        expect(p.landscape, isNotNull);
        expect(p.buildings, isNotNull);
        frames.add(p);
      }
      final times = <int>[];
      final watch = Stopwatch();
      for (var i = -70; i < 350; i++) {
        final p = frames[i % frames.length];
        final rec = ui.PictureRecorder();
        final canvas = ui.Canvas(rec);
        watch.reset();
        watch.start();
        p.paint(canvas, size);
        final pic = rec.endRecording();
        watch.stop();
        if (i >= 0) times.add(watch.elapsedMicroseconds);
        pic.dispose();
      }
      times.sort();
      debugPrint(
          'RECORD reverse=$reverse us median=${times[175]} p95=${times[332]}');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
