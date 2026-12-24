import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/river_3d/banks.dart'
    show bankTopMeters;
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/streets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ByteData bytes;
  setUpAll(() async {
    bytes = await rootBundle.load('assets/data/river_streets.bin');
  });

  test('沿岸道路の形式、長さ、区画内の座標を検査する', () {
    ByteData copy() =>
        ByteData.sublistView(Uint8List.fromList(Uint8List.sublistView(bytes)));
    for (final data in [
      ByteData(39),
      copy()..setUint8(0, 0),
      copy()..setFloat64(20, double.nan, Endian.little),
      copy()..setUint16(44, 2, Endian.little),
      copy()..setUint16(46, 65535, Endian.little),
      ByteData.sublistView(bytes, 0, bytes.lengthInBytes - 1),
    ]) {
      expect(() => RiverStreets.decode(data), throwsFormatException);
    }
  });

  test('銭亀橋付近の道路を地表の高さに投影し、自艇の水面は空ける', () async {
    final roads = RiverStreets.decode(bytes);
    const origin = LatLng(36.0775881, 140.1916424);
    const street = LatLng(36.0774268, 140.1910396);
    final camera =
        RiverCamera(origin: origin, heading: 72, size: const Size(844, 390));
    for (final z in [bankTopMeters, 5.5]) {
      final recorder = PictureRecorder();
      roads.paint(Canvas(recorder), camera, (_) => z);
      final pic = recorder.endRecording();
      final image = await pic.toImage(844, 390);
      final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      int alpha(Offset p) =>
          data.getUint8(4 * (844 * p.dy.round() + p.dx.round()) + 3);
      image.dispose();
      pic.dispose();
      expect(alpha(camera.project(street, z)!), greaterThan(0));
      expect(alpha(camera.center), 0);
    }
  });
}
