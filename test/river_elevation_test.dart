import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/river_3d/banks.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/elevation.dart';
import 'package:rowing_navigator/features/home_map/river_3d/landscape.dart';

// 南西から東へ、次の行は北。
ByteData _fixture(List<int> near) {
  final data = ByteData(4 + 2 * 44)..setUint32(0, 0x52454c31);
  var k = 4;
  for (final heights in [
    near,
    [80, 80, 80, 80]
  ]) {
    data.setUint16(k, 2, Endian.little);
    data.setUint16(k + 2, 2, Endian.little);
    k += 4;
    for (final value in [140.0, 36.0, .001, .001]) {
      data.setFloat64(k, value, Endian.little);
      k += 8;
    }
    for (final height in heights) {
      data.setInt16(k, height, Endian.little);
      k += 2;
    }
  }
  return data;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('標高は格子の四隅から補間し、欠損時には有効点、広域格子の順に使う', () {
    const p = LatLng(36.0005, 140.0005);
    const absent = -32768;
    double sample(List<int> values) =>
        RiverElevation.decode(_fixture(values)).meters(p)!;
    expect(sample([10, 20, 30, 40]), closeTo(2.5, .0001));
    expect(sample([10, 20, 30, absent]), closeTo(2, .0001));
    expect(sample(List.filled(4, absent)), 8);
    final e = RiverElevation.decode(_fixture([10, 20, 30, 40]));
    expect(e.meters(const LatLng(36.001, 140.001)), closeTo(4, .001));
    expect(e.meters(const LatLng(35, 139)), isNull);
    expect(() => RiverElevation.decode(ByteData(5)), throwsFormatException);
    expect(() => RiverElevation.decode(_fixture([0, 0, 0, 0])..setUint16(4, 0)),
        throwsFormatException);
    expect(
        () => RiverElevation.decode(
            _fixture([0, 0, 0, 0])..setFloat64(24, double.nan, Endian.little)),
        throwsFormatException);
  });
  test('同梱標高で筑波山側の稜線を描き、画面が回っても同じ地点の地盤高を保つ', () async {
    final data = await rootBundle.load('assets/data/river_elevation.bin');
    final terrain = await RiverLandscape.load();
    final e = terrain!.elevation!;
    expect(data.lengthInBytes, lessThan(400000));
    const origin = LatLng(36.0807, 140.185);
    const hill = LatLng(36.2251126, 140.0985688);
    expect(e.meters(hill), inInclusiveRange(750, 900));
    const size = Size(844, 390);
    for (final heading in [0.0, 90.0, 151.0, 264.0]) {
      final camera = RiverCamera(origin: origin, heading: heading, size: size);
      final ground = e.groundFor(camera);
      const p = LatLng(36.071, 140.179);
      expect(ground(camera.relative(p)),
          closeTo((e.meters(p)! - 1).clamp(bankTopMeters, 1000), .01));
      expect(ground(Offset.zero), greaterThanOrEqualTo(bankTopMeters));
    }
    final camera = RiverCamera(origin: origin, heading: 154, size: size);
    final recorder = PictureRecorder();
    e.paintRidges(Canvas(recorder), camera);
    final pic = recorder.endRecording();
    final image = await pic.toImage(844, 390);
    final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    final target = camera.project(hill, 819)!;
    int alpha(int x, int y) => bytes.getUint8((y * 844 + x) * 4 + 3);
    expect(
        alpha(target.dx.round(), camera.horizonY.floor() - 12), greaterThan(0));
    expect(alpha(420, camera.horizonY.ceil() + 3), 0);
    image.dispose();
    pic.dispose();
  });
}
