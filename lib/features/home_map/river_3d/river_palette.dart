import 'dart:ui';

import '../../../config/rowing_course_config.dart';
import '../../../services/rowing_course_guidance.dart';

/// 一人称の案内色。往復のどちらでも自艇の補正角を基準にする。
class RiverPalette {
  const RiverPalette(this.status, {this.correctionDegrees});

  final CourseStatus status;
  final double? correctionDegrees;
  static const otherLight = Color(0xff8bffbc);
  static const oppositeLabel = Color(0xffd3e1ea);
  static const heading = Color(0xff88efff);
  static const ownLane = Color(0xff32e38b);
  static const activeCourse = Color(0xffe346dc);
  static const courseRim = Color(0xff12263d);
  static const warning = Color(0xfff02638);

  Color get arrow => switch (status) {
        CourseStatus.onCourse
            when (correctionDegrees?.abs() ?? double.infinity) <=
                courseAlignedHeadingDegrees =>
          ownLane,
        CourseStatus.onCourse => activeCourse,
        CourseStatus.caution => const Color(0xffffb822),
        CourseStatus.correct => warning,
      };

  // 逸脱の予告は矢印と上部の表示で伝え、水面は進路修正時だけ赤に切り替える。
  Color get route =>
      status == CourseStatus.correct ? warning : const Color(0xfffa80ee);
  Color get lane => status == CourseStatus.correct ? warning : ownLane;
  Color get water => status == CourseStatus.correct
      ? const Color(0x80d63b39)
      : const Color(0x76299754);

  // 他艇の船体領域は描画中の受信座標から直接投影する。
  Color? selfPrediction(String id, String selfId, Color original) {
    final swept = id == 'sweep_outline_$selfId';
    if (!swept && id != 'ship_body_$selfId' && id != 'stop_line_$selfId') {
      return null;
    }
    return status == CourseStatus.correct
        ? warning.withValues(alpha: swept ? .61 : .94)
        : original;
  }
}
