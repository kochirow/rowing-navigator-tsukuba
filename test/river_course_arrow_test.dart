import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:rowing_navigator/features/home_map/river_3d/camera.dart';
import 'package:rowing_navigator/features/home_map/river_3d/course_arrow.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_lanes.dart';
import 'package:rowing_navigator/features/home_map/river_3d/river_palette.dart';
import 'package:rowing_navigator/services/rowing_course_guidance.dart';

import 'support/river_pass_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('左右0.5度以内は良好時の矢印だけが緑になり、注意・修正が常に優先する', () {
    const normal = RiverPalette(CourseStatus.onCourse);
    for (final angle in [-.5, -.01, 0.0, .01, .5]) {
      final aligned =
          RiverPalette(CourseStatus.onCourse, correctionDegrees: angle);
      expect(aligned.arrow, RiverPalette.ownLane);
      expect(aligned.route, normal.route);
      expect(aligned.water, normal.water);
      expect(RiverPalette(CourseStatus.caution, correctionDegrees: angle).arrow,
          const Color(0xffffb822));
      expect(RiverPalette(CourseStatus.correct, correctionDegrees: angle).arrow,
          RiverPalette.warning);
    }
    for (final angle in [
      -.5001,
      .5001,
      9.99,
      double.nan,
      double.infinity,
      null
    ]) {
      expect(
          RiverPalette(CourseStatus.onCourse, correctionDegrees: angle).arrow,
          RiverPalette.activeCourse);
    }
  });

  test('往復とも他艇の予測線を省き、自艇の補正色を切り替える', () async {
    final pass = await RiverPassFixture.load();
    for (final returning in [true, false]) {
      for (final delta in [-55.0, 0.0, 55.0]) {
        final frame =
            pass.frame(aft: 8, returning: returning, headingOffset: delta);
        final b = frame.boat, g = frame.guidance;
        final palette =
            RiverPalette(g.status, correctionDegrees: g.correctionDegrees);
        final camera = RiverCamera(
            origin: LatLng(b.lat, b.lng),
            heading: b.heading,
            size: const Size(844, 390),
            target: g.target);
        final arrow = camera.arrow(g.target)!;
        expect(arrow.start.dx, 422);
        expect(arrow.start, camera.project(camera.origin));
        expect(arrow.tip, camera.project(g.target));
        final lanes = RiverLane.visible(camera, g);
        expect(lanes.first.title, returning ? '復路' : '往路');
        expect(lanes.first.color, palette.lane);
        expect(lanes.last.title, returning ? '往路' : '復路');
        expect(lanes.last.color, RiverPalette.oppositeLabel);
        expect(palette.arrow,
            delta == 0 ? const Color(0xffe346dc) : RiverPalette.warning);
        if (delta != 0) {
          expect(palette.route, RiverPalette.warning);
          expect(palette.lane, RiverPalette.warning);
        }
        for (final prefix in ['ship_body_', 'sweep_outline_', 'stop_line_']) {
          const white = Color(0xffffffff);
          Color? ink(String id) => palette
              .selfPrediction('$prefix$id', b.boatId, white)
              ?.withAlpha(255);
          expect(ink(b.boatId), delta == 0 ? white : RiverPalette.warning);
          expect(ink(frame.others.single.boatId), isNull);
          expect(ink('other_${b.boatId}'), isNull);
        }
      }
    }
  });

  test('白い点は目標が画面内にあるときだけ矢尻の内側に描く', () async {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    const color = RiverPalette(CourseStatus.correct);
    for (final x in [30.0, 90.0]) {
      drawCourseArrow(canvas, Offset(x, 12), Offset(x, 96), color.arrow,
          clipped: x == 90);
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(120, 120);
    picture.dispose();
    final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    image.dispose();
    int alpha(int x, int y) => data.getUint8((y * 120 + x) * 4 + 3);
    int green(int x, int y) => data.getUint8((y * 120 + x) * 4 + 1);
    expect(green(30, 86), greaterThan(240));
    expect(green(90, 86), lessThan(80));
    expect(alpha(30, 103), 0);
    expect(alpha(90, 103), 0);
    expect(alpha(90, 93), 255);
    expect(alpha(99, 74), 255);
  });

  test('進路修正時は細い軸と矢尻の両面に赤い陰影が残る', () async {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    const color = RiverPalette(CourseStatus.correct);
    for (final headOnly in [false, true]) {
      drawCourseArrow(
          canvas, const Offset(32, 8), const Offset(32, 96), color.arrow,
          tipOnly: headOnly);
    }
    expect(canvas.getSaveCount(), 1);
    final picture = recorder.endRecording();
    final image = await picture.toImage(64, 110);
    picture.dispose();
    final pixels = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    image.dispose();
    int red(int x, int y) {
      final i = (64 * y + x) * 4;
      final r = pixels.getUint8(i);
      expect(r, greaterThan(pixels.getUint8(i + 1) * 2));
      expect(r, greaterThan(pixels.getUint8(i + 2) * 2));
      return r;
    }

    expect(red(30, 42), greaterThan(red(33, 42)));
    expect(red(25, 78), greaterThan(red(38, 78)));
    // 軸は幅4.7、二重縁を含めても左右5論理ピクセルの外に出ない。
    int alpha(int x) => pixels.getUint8((64 * 42 + x) * 4 + 3);
    expect(alpha(26), 0);
    expect(alpha(28), 255);
    expect(alpha(35), 255);
    expect(alpha(37), 0);
  });

  test('短い矢印と無効な座標で描画状態を保持する', () {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    for (final d in [0.0, .01, 2.0, 12.0, double.infinity, double.nan]) {
      drawCourseArrow(canvas, Offset.zero, Offset(d, d), RiverPalette.warning);
      expect(canvas.getSaveCount(), 1);
    }
    recorder.endRecording().dispose();
  });
}
