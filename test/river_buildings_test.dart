import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/river_3d/banks.dart'
    show bankTopMeters;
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

// 自艇の南100mを区画中心にしたRFT2。既定は北東が欠けた中庭付きのL字。
ByteData footprint(
    {List<List<(int, int)>> rings = const [
      [(-24, -18), (-24, 18), (-8, 18), (-8, -4), (24, -4), (24, -18)],
      [(-22, 6), (-12, 6), (-12, 14), (-22, 14)],
    ]}) {
  const le = Endian.little;
  const north = 111319.49079327358;
  final east = north * math.cos(36.08 * math.pi / 180);
  final data =
      ByteData(55 + rings.length * 2 + rings.expand((r) => r).length * 4)
        ..setUint32(0, 0x52465432)
        ..setUint32(4, 1, le)
        ..setFloat64(8, 140.2 - 64 / east, le)
        ..setFloat64(16, 36.08 - 164 / north, le)
        ..setFloat64(24, east, le)
        ..setFloat64(32, north, le)
        ..setUint16(40, 128, le)
        ..setUint16(42, 1, le)
        ..setUint16(46, 1, le)
        ..setUint8(54, rings.length);
  var cursor = 55;
  for (final ring in rings) {
    data.setUint16(cursor, ring.length, le);
    cursor += 2;
    for (final (x, y) in ring) {
      data
        ..setInt16(cursor, x * 100, le)
        ..setInt16(cursor + 2, y * 100, le);
      cursor += 4;
    }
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

  test('135%の拡大で中景の棟を増やし、詳細輪郭は標準倍率でも残す', () {
    final boxes = buildings([(132, -220, 9), (142, -220, 10)]);
    final town = RiverBuildings.decodeLayers((boxes, footprint()));
    final usual = town.visible(camera(0));
    final enlarged = town.visible(RiverCamera(
        origin: _origin, heading: 0, size: const Size(844, 390), zoom: 1.35));
    expect(usual, hasLength(2));
    expect(enlarged, hasLength(3));
    for (final view in [usual, enlarged]) {
      expect(view.singleWhere((b) => b.rings != null).distance,
          closeTo(100, .001));
    }
  });

  test('120m以内で詳細輪郭を優先し、隣棟と範囲外の矩形を保つ', () {
    final boxes = buildings([(0, -100, 10), (40, -100, 8), (0, -121, 16)]);
    final town = RiverBuildings.decodeLayers((boxes, footprint()));
    expect(town.footprintCount, 1);
    final view = town.visible(camera(0));
    // 121mの棟は北端が詳細輪郭に重なる。
    expect(view, hasLength(2));
    final near = view.singleWhere((b) => b.rings != null);
    expect(near.rings!.map((s) => s.length), [6, 4]);
    expect(near.center.dx, closeTo(0, .001));
    expect(near.center.dy, closeTo(-100, .001));
    expect(near.height, 12);
    expect(
        near.rings!.first
            .any((p) => (p - const Offset(8, -104)).distance < .001),
        isTrue);
    expect(
        view.singleWhere((b) => b.rings == null).center.dx, closeTo(-40, .001));
    expect(town.visible(camera(180)), isEmpty);
    final far = town.visible(camera(0, const LatLng(36.0802, 140.2)));
    expect(far, hasLength(3));
    expect(far.every((b) => b.rings == null), isTrue);
  });

  test('輪郭ファイルの欠落や破損時は矩形を利用する', () {
    final boxes = buildings([(0, -100, 10)]);
    for (final data in [
      null,
      ByteData(43),
      footprint()..setUint16(42, 512, Endian.little),
      footprint()..setUint32(48, 77, Endian.little),
      footprint()..setUint16(55, 4000, Endian.little),
      ByteData.sublistView(footprint(), 0, 98),
    ]) {
      final town = RiverBuildings.decodeLayers((boxes, data));
      expect(town.footprintCount, 0);
      expect(town.visible(camera(0)).single.distance, closeTo(100, .001));
    }
  });

  test('小さい四角形の建物は外形が凸形のときだけ棟を付ける', () {
    for (final (corner, pitched) in const [((6, 4), true), ((-1, -1), false)]) {
      final data = footprint(rings: [
        [(-6, -4), (6, -4), corner, (-6, 4)],
      ]);
      final town = RiverBuildings.decodeLayers((null, data));
      expect(town.visible(camera(0)).single.pitched, pitched);
    }
  });

  test('L字形の壁と屋根を描き、張り出しの内側を空ける', () async {
    final recorder = PictureRecorder();
    final cam = camera(0);
    final town = RiverBuildings.decodeLayers((null, footprint()));
    drawTownscape(Canvas(recorder), cam, town);
    final picture = recorder.endRecording();
    final image = await picture.toImage(844, 390);
    final pixels = (await image.toByteData())!;
    int alpha(double x) {
      final p = cam.local(x, -88, bankTopMeters + 1);
      return pixels.getUint8((844 * p.dy.round() + p.dx.round()) * 4 + 3);
    }

    expect(alpha(16), 255);
    expect(alpha(-16), 0);
    image.dispose();
    picture.dispose();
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

  test('両方向から見た住宅の手前の壁は地面まで続く', () async {
    final town = RiverBuildings.decode(buildings([(0, -60, 12), (0, 60, 12)]));
    for (final heading in [0.0, 180.0]) {
      final cam = camera(heading);
      final recorder = PictureRecorder();
      drawTownscape(Canvas(recorder), cam, town);
      final picture = recorder.endRecording();
      final image = await picture.toImage(844, 390);
      final pixels = (await image.toByteData())!;
      int alpha(double height) {
        final p = cam.local(0, -56, bankTopMeters + height);
        return pixels.getUint8((844 * p.dy.round() + p.dx.round()) * 4 + 3);
      }

      expect(alpha(.55), 255);
      expect(alpha(-1), 0);
      image.dispose();
      picture.dispose();
    }
  });

  test('建物の中心の地盤高に合わせ、カメラを横切る棟を除く', () async {
    final town = RiverBuildings.decode(buildings([(0, -60, 12)]));
    final cam = camera(0);
    for (final ground in [9.0, 400.0]) {
      final recorder = PictureRecorder();
      drawTownscape(Canvas(recorder), cam, town, groundAt: (p) {
        expect(p, const Offset(0, -60));
        return ground;
      });
      final picture = recorder.endRecording();
      final image = await picture.toImage(844, 390);
      final pixels = (await image.toByteData())!;
      int alpha(double height) {
        final p = cam.local(0, -56, height);
        return pixels.getUint8((844 * p.dy.round() + p.dx.round()) * 4 + 3);
      }

      expect(alpha(10), ground == 9 ? 255 : 0);
      expect(alpha(5), 0);
      image.dispose();
      picture.dispose();
    }
  });

  test('同梱データを共有し、桜川上流・河口・霞ヶ浦の往復で視野を絞る', () async {
    final town = await RiverBuildings.load();
    expect(town.count, 35962);
    expect(town.footprintCount, 1510);
    const origin = LatLng(36.0772456, 140.1921589);
    final details = [
      for (final heading in [0.0, 180.0])
        ...town.visible(camera(heading, origin)).where((b) => b.rings != null)
    ];
    expect(details, isNotEmpty);
    expect(details.every((b) => b.distance <= 120), isTrue);
    expect(details.any((b) => b.rings!.first.length > 4), isTrue);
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
