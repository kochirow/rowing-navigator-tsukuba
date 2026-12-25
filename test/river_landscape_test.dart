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
    expect(terrain.landCount, 324);
    expect(terrain.wetlandCount, 16);
    expect(terrain.embankmentCount, 92);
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
      // B・Cの旧中州3か所は暫定水面、学園大橋下流の中州は陸面。
      (LatLng(36.0808102, 140.1850736), false),
      (LatLng(36.0797780, 140.1862671), false),
      (LatLng(36.0789030, 140.1888124), false),
      (LatLng(36.0849885, 140.1814654), true),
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

  test('学園大橋下流で測位点または復路の目標が地図上の陸面に入ると検出する', () {
    const water = LatLng(36.08667745, 140.18060318);
    const land = LatLng(36.08664632, 140.18052974);
    expect(terrain.crossesLand(water, land), isTrue);
    expect(terrain.crossesLand(land, water), isTrue);
    expect(terrain.crossesLand(land, land), isTrue);
    expect(terrain.crossesLand(water, water), isFalse);
    expect(terrain.crossesLand(water, const LatLng(36.08673587, 140.18074098)),
        isFalse);
  });

  test('両端が水面でも中州の横断と岸への接触を検出し、内側の池を水面に保つ', () {
    final map = RiverLandscape.decode(jsonEncode({
      'version': 1,
      'bounds': [0, 0, 10, 10],
      'land': [
        [
          [
            [2, 2],
            [8, 2],
            [8, 8],
            [2, 8]
          ],
          [
            [4, 4],
            [6, 4],
            [6, 6],
            [4, 6]
          ],
        ]
      ],
      'bridges': [],
      'works': [],
    }));
    const west = LatLng(5, 1);
    const pond = LatLng(5, 5);
    expect(map.crossesLand(west, const LatLng(5, 9)), isTrue);
    expect(map.crossesLand(west, pond), isTrue);
    expect(map.crossesLand(const LatLng(8, 1), const LatLng(8, 9)), isTrue);
    expect(map.crossesLand(pond, const LatLng(5, 5.5)), isFalse);
    expect(map.crossesLand(west, const LatLng(9, 1)), isFalse);
  });

  test('湿地と未登録の護岸を塗り、登録護岸の位置には地色を残す', () async {
    for (final (p, color) in const [
      (LatLng(36.0836452, 140.2322716), Color(0xff93a68a)),
      (LatLng(36.0795930, 140.2153071), Color(0xff89a0a5)),
      (LatLng(36.0773754, 140.1930644), Color(0xffc4ccab)),
    ]) {
      final camera = RiverCamera(
          origin: p, heading: 0, zoom: 2, size: const Size(400, 400));
      final recorder = PictureRecorder();
      terrain.paintLand(Canvas(recorder), camera);
      final pic = recorder.endRecording();
      final image = await pic.toImage(400, 400);
      final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      final at = camera.center;
      final rgb =
          bytes.getUint32(4 * (at.dy.round() * 400 + at.dx.round())) >> 8;
      image.dispose();
      pic.dispose();
      expect(rgb, color.toARGB32() & 0xffffff, reason: '$p');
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
