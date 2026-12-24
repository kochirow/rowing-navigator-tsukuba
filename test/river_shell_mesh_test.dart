import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_traffic.dart';
import 'package:rowing_navigator/features/home_map/river_3d/shell.dart';
import 'package:rowing_navigator/features/home_map/river_3d/shell_mesh.dart';
import 'package:rowing_navigator/types/boat_type.dart';

import 'support/river_pass_fixture.dart';

Future<Uint8List> render(Size size, void Function(Canvas) draw) async {
  final recorder = PictureRecorder();
  draw(Canvas(recorder)..scale(2));
  final picture = recorder.endRecording();
  final image = await picture.toImage(
      (size.width * 2).round(), (size.height * 2).round());
  try {
    final data = await image.toByteData(format: ImageByteFormat.rawRgba);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('破損したメッシュのヘッダと不足した頂点データを拒否する', () {
    final header = ByteData(12);
    expect(() => ShellMesh.decode(header), throwsFormatException);
    header
      ..setUint32(0, 0x52495631)
      ..setUint32(4, 3, Endian.little)
      ..setUint32(8, 1, Endian.little);
    expect(() => ShellMesh.decode(header), throwsFormatException);
  });

  for (final type in [BoatType.r_1x, BoatType.r_4p]) {
    test('${type.displayLabel}の立体モデルに白い面と陰影が描かれる', () async {
      final mesh = (await ShellMesh.load())[type]!;
      expect(mesh.vertexCount, greaterThan(1000));
      expect(mesh.triangleCount, inInclusiveRange(2000, 10000));
      final camera = RiverCamera(
          origin: const LatLng(36, 140),
          heading: 0,
          size: const Size(844, 390));
      final self = RiverShellProjection(type, camera);
      var bow = 0.0, stern = 0.0;
      Offset vertex(double x, double y, double z) {
        if (y > bow) bow = y;
        if (y < stern) stern = y;
        return self.project(x, y, z);
      }

      final pixels = await render(const Size(200, 200), (c) {
        c.translate(100 - camera.center.dx, 100 - camera.center.dy);
        mesh.draw(c, vertex, self.depth, const Offset(0, 1));
      });
      expect(bow - stern, closeTo(self.length, .01));
      var light = 0, shadow = 0;
      for (var i = 0; i < pixels.length; i += 4) {
        final r = pixels[i];
        if (pixels[i + 3] < 240 || r != pixels[i + 1] || r != pixels[i + 2]) {
          continue;
        }
        if (r > 215) light++;
        if (r < 180) shadow++;
      }
      expect(light, greaterThan(50));
      expect(shadow, greaterThan(50));
    });
  }

  test('対向艇の表示は現在・予測の六角形、破線、艇体だけで構成する', () async {
    const size = Size(844, 390);
    final f = (await RiverPassFixture.load()).frame(aft: 0);
    final camera = RiverCamera(
        origin: LatLng(f.boat.lat, f.boat.lng),
        heading: f.boat.heading,
        size: size);
    final contacts = RiverContact.visible(camera, f.boat, f.others);
    final peer = contacts.single;
    expect(peer.scope, hasLength(6));
    final meshes = await ShellMesh.load();
    final actual = await render(
        size, (c) => drawRiverTraffic(c, camera, contacts, null, meshes));
    final expected = await render(size, (c) {
      peer.arrival!.paint(c, camera);
      c.drawPath(
          Path()..addPolygon(peer.scope, true),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..strokeJoin = StrokeJoin.round
            ..color = const Color(0xff8bffbc));
      meshes[BoatType.r_4p]!.draw(c, peer.project, peer.depth, peer.axis);
    });
    expect(listEquals(actual, expected), isTrue);

    // 画面の実ピクセルに、6頂点の明るい緑線が残る。
    for (final vertex in peer.arrival!.scope) {
      final p = camera.project(vertex)! * 2;
      var lit = false;
      for (var y = p.dy.floor() - 2; y <= p.dy.ceil() + 2; y++) {
        for (var x = p.dx.floor() - 2; x <= p.dx.ceil() + 2; x++) {
          final i = (y * size.width.toInt() * 2 + x) * 4;
          if (actual[i + 1] > 210 && actual[i + 1] > actual[i] + 30) lit = true;
        }
      }
      expect(lit, isTrue, reason: '到達六角形 $p');
    }
  });
}
