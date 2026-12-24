import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../config/map_style_config.dart';
import '../../../services/rowing_course_guidance.dart';
import '../../../theme/river_hud.dart';
import '../river_3d/river_palette.dart';

const _ink = Color(0xF20A1119);
const _cyan = Color(0xFF00E4ED);
const _amber = Color(0xFFFFC233);
const _red = Color(0xFFEE2028);

/// 艇首を下にした画面で、右舷への修正は左下、左舷への修正は右下になる。
class FirstPersonOverlay extends StatelessWidget {
  const FirstPersonOverlay({
    super.key,
    required this.selfX,
    required this.status,
    required this.correctionDegrees,
    this.spatial = false,
    this.paused,
    this.clock,
  });

  final double selfX;
  final CourseStatus? status;
  final double? correctionDegrees;
  final String? paused;
  final bool spatial;
  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context) {
    final (label, icon, color) = switch (status) {
      CourseStatus.onCourse => ('針路良好', Icons.check_rounded, _cyan),
      CourseStatus.caution => ('針路注意', Icons.warning_rounded, _amber),
      CourseStatus.correct => ('進路修正', Icons.warning_rounded, _red),
      null => (paused, Icons.pause_circle_outline, Colors.white70),
    };
    final degrees = correctionDegrees;
    final angle = (degrees ?? 0) * math.pi / 180;
    final danger = status == CourseStatus.correct;
    final safe = MediaQuery.paddingOf(context);
    return IgnorePointer(child: LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final h = box.maxHeight;
      final landscape = w > h;
      final topRow = landscape || spatial;
      final x = w * selfX;
      final y = h * firstPersonSelfY;
      final size = (box.biggest.shortestSide * .12).clamp(34.0, 52.0);
      final reach = size * 1.15 + 6;
      final badgeWidth = math.min(150.0, w * (landscape ? .23 : .44));
      return Stack(children: [
        if (!spatial && status != null && degrees != null && degrees.isFinite)
          Positioned(
            left: x - math.sin(angle) * reach - size / 2,
            top: y + math.cos(angle) * reach - size / 2,
            child: Transform.rotate(
              key: const ValueKey('courseArrow'),
              angle: angle,
              child: CustomPaint(
                  size: Size.square(size), painter: _ArrowPainter(color)),
            ),
          ),
        if (label != null)
          Positioned(
            left: x - badgeWidth / 2,
            width: badgeWidth,
            top: topRow
                ? safe.top + (landscape ? 12 : 9)
                : y + reach + size * .75,
            child: Center(
                child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _Badge(
                spatial: spatial,
                icon: spatial &&
                        status != CourseStatus.onCourse &&
                        degrees != null &&
                        degrees.abs() > 1
                    ? (degrees > 0
                        ? Icons.south_west_rounded
                        : Icons.south_east_rounded)
                    : spatial && status == CourseStatus.onCourse
                        ? Icons.check_circle_rounded
                        : icon,
                text: label,
                iconColor: danger
                    ? Colors.white
                    : spatial && status == CourseStatus.onCourse
                        ? RiverPalette.ownLane
                        : color,
                background: danger ? const Color(0xFFBB0814) : _ink,
              ),
            )),
          ),
        if (topRow)
          Positioned(
            left: landscape ? null : safe.left + 8,
            right: landscape ? math.max(safe.right, 44.0) + 6 : null,
            top: safe.top + (landscape ? 12 : 9),
            child: SizedBox(
                width: landscape
                    ? math.min(104.0, w * .14)
                    : math.min(104.0, x - badgeWidth / 2 - safe.left - 12),
                height: landscape ? null : 38,
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _Clock(clock ?? DateTime.now, spatial))),
          ),
      ]);
    }));
  }
}

/// 左の計器の経過時間と区別できるよう、時計にアイコンを付ける。
class _Clock extends HookWidget {
  const _Clock(this.clock, this.spatial);
  final bool spatial;
  final DateTime Function() clock;
  @override
  Widget build(BuildContext context) {
    final now = useState(clock());
    useEffect(() {
      final t = Timer.periodic(const Duration(seconds: 1), (_) {
        final time = clock();
        if (time.minute != now.value.minute || time.hour != now.value.hour) {
          now.value = time;
        }
      });
      return t.cancel;
    }, [clock]);
    return _Badge(
        icon: Icons.schedule_rounded,
        spatial: spatial,
        clock: true,
        iconColor: spatial ? RiverHud.label : _amber,
        text:
            '${now.value.hour}:${now.value.minute.toString().padLeft(2, '0')}');
  }
}

class _Badge extends StatelessWidget {
  const _Badge(
      {required this.icon,
      required this.text,
      required this.iconColor,
      this.spatial = false,
      this.clock = false,
      this.background = _ink});
  final bool spatial, clock;
  final IconData icon;
  final String text;
  final Color iconColor;
  final Color background;

  @override
  Widget build(BuildContext context) {
    if (spatial) {
      return DecoratedBox(
        decoration: ShapeDecoration(
            color: background == _ink ? RiverHud.surface : background,
            shape: RiverHud.capsule,
            shadows: RiverHud.shadows),
        child: Padding(
            padding:
                EdgeInsets.symmetric(horizontal: clock ? 13 : 15, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: iconColor, size: clock ? 19 : 22),
              SizedBox(width: clock ? 5 : 8),
              Text(text,
                  style: TextStyle(
                      fontFeatures: RiverHud.figures,
                      color: Colors.white,
                      fontSize: clock ? 17 : 18,
                      height: 1.22,
                      fontWeight: FontWeight.w700)),
            ])),
      );
    }
    return DecoratedBox(
      decoration: ShapeDecoration(
          color: background,
          shape: const StadiumBorder(side: BorderSide(color: Colors.white60)),
          shadows: const [
            BoxShadow(
                color: Colors.black26, blurRadius: 5, offset: Offset(0, 2))
          ]),
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 5),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: iconColor, size: 23),
            const SizedBox(width: 6),
            Text(text,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    height: 1.25,
                    fontWeight: FontWeight.w800)),
          ])),
    );
  }
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 48);
    final path = Path()
      ..moveTo(18, 2)
      ..lineTo(30, 2)
      ..lineTo(30, 22)
      ..lineTo(40, 22)
      ..lineTo(24, 46)
      ..lineTo(8, 22)
      ..lineTo(18, 22)
      ..close();
    canvas.drawShadow(path, Colors.black, 4, false);
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round
          ..color = Colors.white);
  }

  @override
  bool shouldRepaint(_ArrowPainter oldDelegate) => color != oldDelegate.color;
}
