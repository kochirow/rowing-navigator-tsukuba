import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/config/boat_config.dart';
import 'package:rowing_navigator/features/home_map/river_3d/scull_marker.dart';
import 'package:rowing_navigator/features/home_map/river_3d/shell.dart';
import 'package:rowing_navigator/types/boat_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('1×の透過画像は艇央に重なり、両舷のオールが枠内に収まる', () async {
    final marker = (await ScullMarker.load())!;
    expect(await ScullMarker.load(), same(marker));
    expect(marker.width, marker.height);
    final data = (await marker.toByteData(format: ImageByteFormat.rawRgba))!;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final w = marker.width;
    var left = w, right = 0, top = w, bottom = 0, bright = 0, colored = 0;
    for (int i = 0; i < bytes.length; i += 4) {
      if (bytes[i + 3] < 192) continue;
      final x = (i ~/ 4) % w, y = i ~/ (4 * w);
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
      if ((bytes[i] - bytes[i + 1]).abs() > 3 ||
          (bytes[i] - bytes[i + 2]).abs() > 3) {
        colored++;
      }
      if (bytes[i] >= 225) bright++;
    }
    expect(bytes[4 * ((w ~/ 2) * w + w ~/ 2) + 3], greaterThan(200));
    expect(bright, greaterThan(w * w * .006));
    expect(colored, 0);
    expect(left, inInclusiveRange(2, w * .2));
    expect(right, inInclusiveRange(w * .8, w - 3));
    expect(top, inInclusiveRange(w * .13, w * .24));
    expect(bottom, inInclusiveRange(w * .76, w * .87));
  });
  for (final type in BoatType.values) {
    test('艇体・漕手・オールの描画を白と無彩色の陰影に統一する ${type.displayLabel}', () async {
      final recorder = PictureRecorder();
      final marker = RiverShellProjection(type, 390, const Offset(100, 100));
      ScullMarker.draw(Canvas(recorder), marker, type, null);
      final picture = recorder.endRecording();
      final image = await picture.toImage(200, 200);
      picture.dispose();
      final data = await image.toByteData(format: ImageByteFormat.rawRgba);
      image.dispose();
      final bytes =
          data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      var colored = 0, white = 0;
      for (var i = 0; i < bytes.length; i += 4) {
        if (bytes[i + 3] == 0) continue;
        if (bytes[i] != bytes[i + 1] || bytes[i] != bytes[i + 2]) colored++;
        if (bytes[i] >= 235) white++;
      }
      expect(colored, 0);
      expect(white, greaterThan(200));
    });
    test('自艇の中心を固定し、画面高に応じて船体とオールを拡大する ${type.displayLabel}', () {
      final config = boatConfigs.byBoatType(type);
      final half = config.shipDomainParams.shipBodyParam.h / 2;
      for (final h in [320.0, 390.0, 430.0]) {
        final center = Offset(422, h * .53);
        final marker = RiverShellProjection(type, h, center);
        expect(marker.project(0, 0, 0), center);
        final bow = marker.project(0, half, 0);
        final stern = marker.project(0, -half, 0);
        expect((bow.dy - stern.dy) / h, inInclusiveRange(.19, .33));
        expect(bow.dy - center.dy, lessThan(h * .18));
        final span = type.displayLabel.endsWith('x') ? 2.75 : 3.42;
        final width =
            marker.project(span, 0, 0).dx - marker.project(-span, 0, 0).dx;
        expect(width / h, inInclusiveRange(.26, .42));
      }
    });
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
