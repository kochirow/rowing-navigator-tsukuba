import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/river_3d/buildings.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/townscape.dart';

const _origin = LatLng(36.08, 140.2);
RiverCamera camera(double heading, [LatLng origin = _origin]) =>
    RiverCamera(origin: origin, heading: heading, size: const Size(844, 390));

ByteData buildings(List<(int, int, int)> rows) {
  final data = ByteData(8 + 12 * rows.length)
    ..setUint32(0, 0x52424c31)
    ..setUint32(4, rows.length, Endian.little);
  var i = 8;
  for (final (east, north, length) in rows) {
    data
      ..setInt16(i, east * 4, Endian.little)
      ..setInt16(i + 2, north * 4, Endian.little)
      ..setUint16(i + 4, length * 10, Endian.little)
      ..setUint16(i + 6, 80, Endian.little);
    i += 12;
  }
  return data;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('破損したヘッダー、件数、寸法、方位を拒否する', () {
    for (final data in [
      ByteData(7),
      ByteData(8),
      buildings([])..setUint32(4, 1, Endian.little),
      buildings([(0, 0, 7)]),
      buildings([(0, 0, 12)])..setUint16(16, 18000, Endian.little),
    ]) {
      expect(() => RiverBuildings.decode(data), throwsFormatException);
    }
  });

  test('艇尾方向と3km以内の条件、回頭、長辺の向きが測位と一致する', () {
    final town = RiverBuildings.decode(buildings([
      (25, -100, 12),
      (0, 130, 10),
      (0, -3000, 12),
      (0, -3120, 10),
      (2000, -100, 10)
    ]));
    final south = town.visible(camera(0));
    expect(south.map((b) => b.center.dy), [-3000, -100]);
    expect(south.last.center.dx, closeTo(-25, .001));
    expect(south.last.along.dx, closeTo(-6, .001));
    expect(south.last.across.dy, closeTo(4, .001));
    expect(south.last.height, 6.5);
    expect(town.visible(camera(180)).single.distance, closeTo(130, .001));
    expect(town.visible(camera(360)).length, south.length);
  });

  test('近景は全棟、中景と遠景は区画内で最大の棟を表示する', () {
    final town = RiverBuildings.decode(buildings([
      (1, -90, 9),
      (12, -90, 10),
      (1, -490, 10),
      (12, -490, 20),
      (45, -490, 12),
      (1, -1300, 15),
      (65, -1300, 25),
    ]));
    final visible = town.visible(camera(0));
    expect(visible.map((b) => (b.along.distance * 2).round()).toList()..sort(),
        [9, 10, 12, 20, 25]);
  });

  test('近景の切妻屋根と大型建物の壁を描き、手前の水面は透過する', () async {
    final recorder = PictureRecorder();
    final cam = camera(0);
    final town =
        RiverBuildings.decode(buildings([(-25, -80, 10), (20, -90, 30)]));
    drawTownscape(Canvas(recorder), cam, town);
    final picture = recorder.endRecording();
    final image = await picture.toImage(844, 390);
    final pixels = (await image.toByteData())!;
    int alpha(Offset p) =>
        pixels.getUint8((844 * p.dy.round() + p.dx.round()) * 4 + 3);
    for (final b in town.visible(cam)) {
      expect(alpha(cam.local(b.center.dx, b.center.dy, 5)), 255);
    }
    expect(alpha(cam.center), 0);
    image.dispose();
    picture.dispose();
  });

  test('同梱データを共有し、桜川上流・河口・霞ヶ浦の往復で視野を絞る', () async {
    final town = await RiverBuildings.load();
    expect(town.count, 35962);
    expect(RiverBuildings.cached, same(town));
    expect(await RiverBuildings.load(), same(town));
    for (final (lat, lng, heading) in const [
      (36.0795164, 140.1874838, 290.0),
      (36.0792472, 140.1873624, 110.0),
      (36.0757915, 140.2169791, 271.1),
      (36.0752402, 140.2169663, 91.1),
      (36.0824189, 140.2207124, 77.1),
      (36.0811463, 140.2207307, 257.1),
    ]) {
      final view = town.visible(camera(heading, LatLng(lat, lng)));
      expect(view, isNotEmpty);
      expect(view.length, lessThan(1800));
      expect(
          view.every((b) => b.center.isFinite && b.distance <= 3000), isTrue);
    }
    expect(town.visible(camera(0, const LatLng(35, 139))), isEmpty);
    expect(await rootBundle.loadString('assets/data/CDLA-Permissive-2.0.txt'),
        contains('Community Data License Agreement'));
  });
}
