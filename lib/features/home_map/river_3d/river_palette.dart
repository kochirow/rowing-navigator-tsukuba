import 'dart:ui';

import '../../../services/rowing_course_guidance.dart';

/// 一人称の案内色。往復のどちらでも自艇の補正角を基準にする。
class RiverPalette {
  const RiverPalette(this.status);

  final CourseStatus status;
  static const otherLight = Color(0xff8bffbc);
  static const warning = Color(0xfff02638);

  Color get arrow => switch (status) {
        CourseStatus.onCourse => const Color(0xff1676ff),
        CourseStatus.caution => const Color(0xffffb822),
        CourseStatus.correct => warning,
      };

  Color get route =>
      status == CourseStatus.onCourse ? const Color(0xff45efff) : arrow;
  Color get lane =>
      status == CourseStatus.onCourse ? const Color(0xff75e4ff) : arrow;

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
