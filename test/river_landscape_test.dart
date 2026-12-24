import 'dart:convert';
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/landscape.dart';
import 'package:rowing_navigator/utils/geo_math.dart' show computeOffset;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RiverLandscape terrain;
  setUpAll(() async => terrain = (await RiverLandscape.load())!);

  test('全航路・係留・転回・港と3本の中心線から全方向に500m以上収録する', () async {
    final source = jsonDecode(await rootBundle.loadString(
        'assets/data/sakuragawa_obstacles.json')) as Map<String, dynamic>;
    expect(RiverLandscape.cached, same(terrain));
    expect(await RiverLandscape.load(), same(terrain));
    expect(terrain.landCount, 330);
    expect(terrain.bridgeCount, 26);
    expect(terrain.workCount, 68);
    var count = 0;
    for (final key in const [
      'navigableWaters',
      'channelCenterlines',
      'mooringAreas',
      'harborAreas',
      'turningAreas'
    ]) {
      for (final area in source[key]) {
        for (final p in area['points']) {
          count++;
          final fix = LatLng(p['lat'], p['lng']);
          for (final bearing in [0.0, 90.0, 180.0, 270.0]) {
            final edge = computeOffset(fix, 500, bearing);
            expect(
                terrain.extent.contains(Offset(edge.longitude, edge.latitude)),
                isTrue,
                reason: '${area["name"]} の $fix から $bearing 度');
          }
        }
      }
    }
    expect(count, 181);
  });

  test('地図上の陸面だけを塗り、桜川と霞ヶ浦の水面を空ける', () async {
    for (final (p, land) in const [
      (LatLng(36.0768958, 140.1936893), false),
      (LatLng(36.07645, 140.19368), true),
      (LatLng(36.08242, 140.22071), false),
      (LatLng(36.0899, 140.1771), true),
      (LatLng(35, 139), false),
    ]) {
      final camera =
          RiverCamera(origin: p, heading: 0, size: const Size(400, 400));
      final recorder = PictureRecorder();
      terrain.paintLand(Canvas(recorder), camera);
      final picture = recorder.endRecording();
      final image = await picture.toImage(400, 400);
      final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      final at = camera.center;
      final alpha =
          bytes.getUint8(4 * (at.dy.round() * 400 + at.dx.round()) + 3);
      image.dispose();
      picture.dispose();
      expect(alpha, land ? 255 : 0, reason: '$p');
    }
  });

  test('補足の橋とマリーナの工作物の両方が描画される', () async {
    for (final (p, z) in const [
      (LatLng(36.0714683, 140.2033404), 5.0),
      (LatLng(36.080783, 140.214608), 1.0),
    ]) {
      final camera =
          RiverCamera(origin: p, heading: 0, size: const Size(640, 320));
      final recorder = PictureRecorder();
      terrain.paintStructures(Canvas(recorder), camera);
      final pic = recorder.endRecording();
      final image = await pic.toImage(640, 320);
      final rgba = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      final at = camera.project(p, z)!;
      final alpha =
          rgba.getUint8(4 * (at.dy.round() * 640 + at.dx.round()) + 3);
      image.dispose();
      pic.dispose();
      expect(alpha, greaterThan(0), reason: '$p');
    }
  });

  test('形式違いと範囲外の頂点を読み込み時に拒否する', () {
    final invalid = {
      'version': 1,
      'bounds': [140, 36, 141, 37],
      'land': [
        [
          [
            [140, 36],
            [140, 37],
            [142, 36]
          ]
        ]
      ],
      'bridges': [],
      'works': []
    };
    expect(() => RiverLandscape.decode(jsonEncode(invalid)),
        throwsFormatException);
    invalid['version'] = 2;
    expect(() => RiverLandscape.decode(jsonEncode(invalid)),
        throwsFormatException);
  });
}
