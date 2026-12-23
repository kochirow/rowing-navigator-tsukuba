import 'dart:ui';

import '../../../services/rowing_course_guidance.dart';

/// 一人称の案内色。往復のどちらでも自艇の補正角を基準にする。
class RiverPalette {
  const RiverPalette(this.status);

  final CourseStatus status;
  static const other = Color(0xff15d487);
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

  Color prediction(String id, String selfId, Color original) {
    for (final prefix in const ['ship_body_', 'sweep_outline_', 'stop_line_']) {
      if (!id.startsWith(prefix)) continue;
      final own = id == '$prefix$selfId';
      if (own && status != CourseStatus.correct) return original;
      final color = own ? warning : otherLight;
      return color.withValues(alpha: prefix == 'sweep_outline_' ? .61 : .94);
    }
    return original;
  }
}
