import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/river_3d/bridge_mesh.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/structures.dart';
import 'package:rowing_navigator/models/static_obstacle_model.dart';
import 'package:rowing_navigator/utils/geo_math.dart';
import 'package:rowing_navigator/utils/heading.dart';

import 'support/river_pass_fixture.dart';

const _size = Size(480, 240);

RiverCamera _camera(List<LatLng> points, double traveled) {
  final corners = points.take(4);
  final center = LatLng(
    corners.fold<double>(0, (s, p) => s + p.latitude) / 4,
    corners.fold<double>(0, (s, p) => s + p.longitude) / 4,
  );
  final heading = getHeading(points[0], points[1]) + 90;
  return RiverCamera(
      origin: computeOffset(center, traveled, heading),
      heading: heading,
      size: _size);
}

/// 橋の実際の描画位置を、着色された画素の縦座標から求める。
Future<double> _screenY(
    BridgeMesh mesh, RiverStructure deck, double traveled) async {
  final camera = _camera(deck.points, traveled);
  final meters = structuresInRange(camera.origin, [deck]).single.meters;
  final recorder = PictureRecorder();
  expect(mesh.draw(Canvas(recorder), camera, deck.points, meters), isTrue,
      reason: '${deck.name} $traveled m');
  final picture = recorder.endRecording();
  final image =
      await picture.toImage(_size.width.toInt(), _size.height.toInt());
  final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
  var count = 0, sum = 0;
  for (var i = 3; i < bytes.lengthInBytes; i += 4) {
    if (bytes.getUint8(i) == 0) continue;
    sum += i ~/ (4 * image.width);
    count++;
  }
  image.dispose();
  picture.dispose();
  expect(count, greaterThan(0), reason: '${deck.name} $traveled m');
  return sum / count;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ByteData data;
  late List<RiverStructure> decks;
  late Map<String, BridgeMesh> models;
  setUpAll(() async {
    final frame = (await RiverPassFixture.load()).frame(aft: 0);
    decks = riverStructures(frame.obstacles)
        .where((s) => s.kind == StaticObstacleKind.bridge)
        .toList();
    data = await rootBundle.load('assets/data/river_bridges.mesh');
    models = BridgeMesh.decode(data);
  });

  test('登録橋7橋が各1モデルに対応し、同梱メッシュを再利用する', () async {
    expect(decks, hasLength(7));
    expect(models.keys, unorderedEquals(decks.map((d) => d.id)));
    final cached = await BridgeMesh.load();
    expect(cached.keys, unorderedEquals(models.keys));
    expect(await BridgeMesh.load(), same(cached));
  });

  test('110mと260mの境界を越えるごとに全橋で投影頂点を減らす', () {
    var near = 0, middle = 0, far = 0, quads = 0;
    for (final mesh in models.values) {
      final medium = mesh.vertexCountAt(110.1);
      final coarse = mesh.vertexCountAt(260.1);
      expect(mesh.vertexCountAt(110), mesh.vertexCount);
      expect(medium, lessThan(mesh.vertexCount));
      expect(mesh.vertexCountAt(260), medium);
      expect(coarse, inInclusiveRange(4, medium - 1));
      expect(mesh.vertexCountAt(3000), coarse);
      near += mesh.vertexCount;
      middle += medium;
      far += coarse;
      quads += mesh.quadCount;
    }
    expect(near, lessThanOrEqualTo(4000));
    expect(middle, lessThanOrEqualTo(1400));
    expect(far, lessThanOrEqualTo(500));
    expect(quads, lessThanOrEqualTo(2500));
  });

  test('ヘッダの破損、途中で切れたデータ、範囲外の頂点番号を拒否する', () {
    final bytes = Uint8List.sublistView(data);
    for (final end in [0, 4, 12, bytes.length - 1]) {
      expect(() => BridgeMesh.decode(ByteData.sublistView(bytes, 0, end)),
          throwsFormatException);
    }
    final badHeader = ByteData.sublistView(Uint8List.fromList(bytes))
      ..setUint8(0, 0);
    expect(() => BridgeMesh.decode(badHeader), throwsFormatException);
    final badIndex = ByteData.sublistView(Uint8List.fromList(bytes))
      ..setUint16(bytes.length - 2, 65535, Endian.little);
    expect(() => BridgeMesh.decode(badIndex), throwsFormatException);
  });

  test('四隅の座標と順序が変わった橋は旧位置で描画せず登録輪郭へ戻す', () {
    for (final deck in decks) {
      final mesh = models[deck.id]!;
      final camera = _camera(deck.points, 40);
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      final p = deck.points;
      for (final moved in [
        p.take(4).toList(),
        p.reversed.toList(),
        [...p.take(3), computeOffset(p[3], 2, 0), p.first],
        [...p.take(4), computeOffset(p.first, 2, 0)],
        [for (final corner in p) computeOffset(corner, 3, 90)],
      ]) {
        expect(mesh.draw(canvas, camera, moved, 40), isFalse,
            reason: deck.name);
      }
      recorder.endRecording().dispose();
    }
  });

  test('漕手の視点で通過直後から遠景まで7橋が画面の奥へ移る', () async {
    for (final deck in decks) {
      final mesh = models[deck.id]!;
      var last = _size.height;
      for (final traveled in [0.0, 55.0, 160.0, 320.0]) {
        final y = await _screenY(mesh, deck, traveled);
        expect(y, lessThan(last), reason: '${deck.name} $traveled m');
        last = y;
      }
    }
  });
}
