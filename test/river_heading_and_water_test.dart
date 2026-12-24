import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/heading_dots.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_lanes.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_palette.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_path.dart';
import 'package:rowing_navigator/features/home_map/river_3d/shell.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';
import 'package:rowing_navigator/types/boat_type.dart';

import 'support/river_pass_fixture.dart';

Future<Uint8List> _render(Size size, void Function(Canvas) paint) async {
  final recorder = PictureRecorder();
  paint(Canvas(recorder));
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.round(), size.height.round());
  picture.dispose();
  final data = await image.toByteData(format: ImageByteFormat.rawRgba);
  image.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('中心線は画面の手前まで届き、遠くほど細くなる。背面への折返しを描かない', () async {
    const size = Size(844, 390);
    const origin = LatLng(36, 140);
    for (final zoom in [.75, 1.0, 2.0]) {
      final camera =
          RiverCamera(origin: origin, heading: 0, size: size, zoom: zoom);
      final data = await _render(
          size,
          (canvas) => drawLaneCenter(
              canvas,
              camera,
              const [
                LatLng(35.992, 140),
                origin,
                LatLng(36.002, 140),
                LatLng(36.003, 140.002)
              ],
              RiverPalette.activeCourse,
              RiverPalette.courseRim));
      int width(int y) => [
            for (int x = 0; x < 844; x++)
              if (data[4 * (844 * y + x) + 3] > 90) x
          ].length;
      final farY = math.max(2, (camera.horizonY + 14).ceil());
      expect(width(farY), greaterThan(0));
      expect(width(farY), lessThan(width(389)));
      expect(width(389), lessThanOrEqualTo(12));
      if (camera.horizonY > 0) expect(width(0), 0);
    }
  });
  test('往復とも自艇側の水面は良好と注意で緑、修正で赤。対向側の水面と外周は透明', () async {
    final fixture = await RiverPassFixture.load();
    const size = Size(844, 390);
    for (final returning in [false, true]) {
      for (final (degrees, status) in [
        (0.0, CourseStatus.onCourse),
        (returning ? 5.0 : 19.0, CourseStatus.caution),
        (returning ? 12.0 : 27.0, CourseStatus.correct),
        (30.0, CourseStatus.correct),
        (55.0, CourseStatus.correct),
      ]) {
        final frame = fixture.frame(
            aft: degrees == 55 ? 8 : 0,
            returning: returning,
            headingOffset: returning ? -degrees : degrees);
        final course = frame.guidance;
        expect(course.status, status);
        final camera = RiverCamera(
            origin: LatLng(frame.boat.lat, frame.boat.lng),
            heading: frame.boat.heading,
            size: size,
            target: course.target);
        final lanes = RiverLane.visible(camera, course);
        expect(lanes, hasLength(2));
        expect(lanes.last.title, returning ? '往路' : '復路');
        final other = await _render(size, lanes.last.paintWater);
        expect(other.any((byte) => byte != 0), isFalse);
        final own = await _render(size, lanes.first.paintWater);
        final i = (camera.center.dy.floor() * size.width.toInt() +
                camera.center.dx.floor()) *
            4;
        expect(own[i + 3], greaterThan(0));
        if (status == CourseStatus.correct) {
          expect(own[i], greaterThan(own[i + 1]));
        } else {
          expect(own[i + 1], greaterThan(own[i]));
          expect(own[i + 1], greaterThan(own[i + 2]));
        }
      }
    }
    const good = RiverPalette(CourseStatus.onCourse);
    const notice = RiverPalette(CourseStatus.caution);
    expect(notice.water, good.water);
    expect(notice.route, good.route);
    expect(notice.arrow, const Color(0xffffb822));
  });

  test('自艇の丸い点線は縦横と拡大率に応じて艇首・艇尾から伸び、艇体を空ける', () async {
    for (final size in const [Size(568, 320), Size(390, 844)]) {
      for (final zoom in [.75, 1.0, 3.5]) {
        final camera = RiverCamera(
            origin: const LatLng(36, 140),
            heading: 217,
            size: size,
            zoom: zoom,
            target: const LatLng(35.9998, 139.99983));
        final shell = RiverShellProjection(BoatType.r_1x, camera);
        final data =
            await _render(size, (canvas) => drawHeadingDots(canvas, shell));
        final cx = camera.center.dx.floor();
        int at(int x, int y) => (y * size.width.toInt() + x) * 4;
        final bow = shell.project(0, shell.length / 2, 0).dy;
        final stern = shell.project(0, -shell.length / 2, .15).dy;
        final y = (bow + 7).floor();
        final i = at(cx, y);
        expect(data[i + 3], 255);
        expect(data[i + 2], greaterThan(data[i]));
        expect(data[at(cx, y + 5) + 3], 0);
        expect(data[at(cx, y + 9) + 3], 255);
        expect(data[at(cx, (stern - 7).floor()) + 3], 255);
        for (int row = 0; row < size.height; row++) {
          expect(data[at(cx - 5, row) + 3], 0);
          expect(data[at(cx + 5, row) + 3], 0);
          if (row >= stern && row <= bow) expect(data[at(cx, row) + 3], 0);
        }
      }
    }
  });
}
