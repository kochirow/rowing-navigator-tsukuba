import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/config/boat_config.dart';
import 'package:rowing_navigator/features/home_map/river_3d/shell.dart';
import 'package:rowing_navigator/types/boat_type.dart';

void main() {
  for (final type in BoatType.values) {
    test('船首と船尾が設定艇長に収まり、漕手に対応するブレードを両舷に描く ${type.displayLabel}', () {
      final config = boatConfigs.byBoatType(type);
      final halfLength = config.shipDomainParams.shipBodyParam.h / 2;
      final blades = <(double, int)>{};
      final bowPoints = <double>{};
      double bow = 0, stern = 0, height = 0;
      Offset project(double x, double y, double z) {
        bow = math.max(bow, y);
        stern = math.min(stern, y);
        height = math.max(height, z);
        if (x.abs() > 2.3) blades.add((x.sign, (y / seatSpan).floor()));
        if (y == halfLength && z > .1) bowPoints.add(x);
        return Offset(100 + x * 10, 100 + y * 5 - z * 9);
      }

      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      drawRiverShell(canvas, project, type);
      expect(canvas.getSaveCount(), 1);
      recorder.endRecording().dispose();
      expect(bow, closeTo(halfLength, .01));
      expect(stern, closeTo(-halfLength, .01));
      expect(height, greaterThan(1));
      expect(bowPoints, {0.0});
      final count = config.seatPosList.where((s) => s.label != 'cox').length;
      expect(
          blades, hasLength(count * (type.displayLabel.endsWith('x') ? 2 : 1)));
      expect(blades.map((b) => b.$1).toSet(), {-1.0, 1.0});
    });
  }
}
