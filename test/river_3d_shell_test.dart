import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/utils/geo_math.dart' show computeOffset;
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
    RiverShellProjection view(Size size, double zoom) => RiverShellProjection(
        type,
        RiverCamera(
            origin: const LatLng(36, 140), heading: 0, size: size, zoom: zoom));

    test('縦横と各倍率で艇首・艇尾・オールが地図上の同じ距離に重なる ${type.displayLabel}', () {
      for (final size in const [
        Size(844, 390),
        Size(390, 844),
        Size(320, 568)
      ]) {
        final regular = view(size, 1);
        final half = regular.length / 2;
        final reach = type.displayLabel.endsWith('x') ? 2.75 : 3.42;
        for (final zoom in [RiverCamera.minZoom, 1.0, RiverCamera.maxZoom]) {
          final shell = view(size, zoom);
          final camera = shell.camera;
          final center = camera.center;
          expect(shell.project(0, 0, 0), center);
          for (final (x, y) in [
            (0.0, half),
            (0.0, -half),
            (reach, .49),
            (-reach, .49)
          ]) {
            final geo = computeOffset(camera.origin, math.sqrt(x * x + y * y),
                math.atan2(-x, y) * 180 / math.pi);
            final vertex = shell.project(x, y, 0);
            expect((camera.project(geo)! - vertex).distance, lessThan(.001));
            expect(
                (vertex - center - (regular.project(x, y, 0) - center) * zoom)
                    .distance,
                lessThan(.001));
            expect(shell.depth(x, y, 0), closeTo(camera.depth(geo), .0001));
            expect(shell.bounds.inflate(.01).contains(vertex), isTrue);
          }
        }
      }
    });
    test('艇体・漕手・オールの描画を白と無彩色の陰影に統一する ${type.displayLabel}', () async {
      final recorder = PictureRecorder();
      final marker = view(const Size(844, 390), 1);
      final center = marker.camera.center;
      final canvas = Canvas(recorder)
        ..scale(2)
        ..translate(100 - center.dx, 100 - center.dy);
      drawRiverShell(canvas, marker.project, type);
      final picture = recorder.endRecording();
      final image = await picture.toImage(400, 400);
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
    test('船首と船尾が設定艇長に収まり、漕手に対応するブレードを両舷に描く ${type.displayLabel}', () {
      final config = boatConfigs.byBoatType(type);
      final halfLength = shellDimensions(type).length / 2;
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
