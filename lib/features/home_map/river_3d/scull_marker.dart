import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../../types/boat_type.dart';
import 'shell.dart';

/// ナビは艇に追従するため、艇の見る角度は一定。1×の正投影を一度だけ読み込む。
class ScullMarker {
  static Future<Image?>? _pending;
  static Image? _cached;

  static Image? get cached => _cached;

  static Future<Image?> load() => _pending ??= _load();

  static Future<Image?> _load() async {
    try {
      final data = await rootBundle.load('assets/data/single_scull.png');
      final codec = await instantiateImageCodec(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      try {
        return _cached = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } catch (error) {
      debugPrint('1×のベクトル描画を使います。$error');
      return null;
    }
  }

  static void draw(
      Canvas canvas, RiverShellProjection shell, BoatType type, Image? image) {
    if (type != BoatType.r_1x || image == null) {
      drawRiverShell(canvas, shell.project, type);
      return;
    }
    final size = 171 * shell.scale;
    final dest =
        Rect.fromCenter(center: shell.center, width: size, height: size);
    canvas.drawOval(
        Rect.fromCenter(
            center: shell.center, width: size * .068, height: size * .61),
        Paint()..color = const Color(0x450d2536));
    canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        dest,
        Paint()..filterQuality = FilterQuality.medium);
  }
}
