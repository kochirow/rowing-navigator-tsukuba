import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_boat_labels.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_traffic.dart';
import 'package:rowing_navigator/models/boat_model.dart';
import 'package:rowing_navigator/types/boat_type.dart';

import 'support/river_pass_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RiverPassFixture pass;
  setUpAll(() async => pass = await RiverPassFixture.load());

  List<RiverContact> visible(RiverPassFrame frame,
      {int ageMs = 0, Boat? peer}) {
    final self = frame.boat;
    final camera = RiverCamera(
        origin: LatLng(self.lat, self.lng),
        heading: self.heading,
        size: const Size(844, 390),
        target: frame.guidance.target);
    return RiverContact.visible(
        camera, self, peer == null ? frame.others : [peer],
        now: frame.now.add(Duration(milliseconds: ageMs)));
  }

  test('往復の視点を入れ替えても、受信した他艇だけに艇名・ペース・対地進路を表示する', () {
    const single = ('1x 桜川', '2:05 /500m  291°');
    const four = ('4+ 筑波', '1:53 /500m  111°');
    for (final returning in [false, true]) {
      final frame = pass.frame(aft: 0, returning: returning);
      final contact = visible(frame).single;
      expect(contact.center, isNotNull);
      expect(visible(frame, peer: frame.boat), isEmpty);
      final other = RiverBoatLabel.other(contact);
      expect((other.name, other.detail), returning ? single : four);
      expect(other.badge, '21 m');
    }
  });

  test('艇・進路矢印・他のラベルを避け、表示する余白がなければ省略する', () {
    final frame = pass.frame(aft: 0);
    final label = RiverBoatLabel.other(visible(frame).single);
    const free = Rect.fromLTRB(290, 56, 718, 302);
    const hull = Rect.fromLTWH(536, 181, 44, 32);
    final occupied = [
      hull.inflate(6),
      const Rect.fromLTRB(359, 191, 438, 326),
      const Rect.fromLTRB(417, 154, 427, 358),
    ];
    for (var i = 0; i < 2; i++) {
      final box = label.place(hull, free, occupied)!;
      expect(box.intersect(free), box);
      expect(occupied.any(box.overlaps), isFalse);
      occupied.add(box);
    }
    expect(label.place(hull, free, [free]), isNull);
  });

  test('自艇の受信点だけならラベルはゼロ、他艇が加わると一つ描画する', () {
    final frame = pass.frame(aft: 0);
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    const free = Rect.fromLTRB(290, 56, 718, 302);
    final boxes = <Rect>[];
    drawRiverBoatLabels(
        canvas, visible(frame, peer: frame.boat), free, boxes, null);
    expect(boxes, isEmpty);
    drawRiverBoatLabels(canvas, visible(frame), free, boxes, null);
    expect(boxes, hasLength(1));
    recorder.endRecording().dispose();
  });

  test('320×568の縦画面で艇の中心線を隠さずに表示する', () {
    final label = RiverBoatLabel.other(visible(pass.frame(aft: 0)).single);
    const free = Rect.fromLTRB(22, 156, 298, 484);
    const heading = Rect.fromLTRB(155, 160, 165, 482);
    for (final x in [70.0, 250.0]) {
      final hull =
          Rect.fromCenter(center: Offset(x, 310), width: 30, height: 36);
      final box = label.place(hull, free, [heading, hull])!;
      expect(box.intersect(free), box);
      expect(heading.overlaps(box), isFalse);
    }
  });

  test('艇間距離は描画位置に追従し、受信後6秒で最終受信表示、30秒超で消える', () {
    final frame = pass.frame(aft: 0);
    RiverBoatLabel at(int ms) =>
        RiverBoatLabel.other(visible(frame, ageMs: ms).single);
    expect(at(5999).badge, '34 m');
    for (final ms in [6000, 30000]) {
      final label = at(ms);
      expect(label.name, '4+ 筑波');
      expect(label.badge, '最終受信');
      expect(label.detail, isEmpty);
    }
    expect(visible(frame, ageMs: 30001), isEmpty);
  });

  test('北は0°、方位不明と低速時は方位を省き、監視用レートや艇IDを載せない', () {
    final frame = pass.frame(aft: 0);
    final fix = frame.others.single;
    RiverBoatLabel label(double heading, double speed) {
      final peer = Boat(
          boatId: 'private-id',
          displayName: '水上',
          boatType: BoatType.r_2x,
          heading: heading,
          speed: speed,
          spm: 28,
          lat: fix.lat,
          lng: fix.lng,
          timestamp: frame.now);
      return RiverBoatLabel.other(visible(frame, peer: peer).single);
    }

    final north = label(359.8, 5);
    expect((north.name, north.badge, north.detail),
        ('2x 水上', '21 m', '1:40 /500m  0°'));
    expect(label(double.nan, 4).detail, '2:05 /500m');
    expect(label(90, 0.4).detail, '--:-- /500m');
  });
}
