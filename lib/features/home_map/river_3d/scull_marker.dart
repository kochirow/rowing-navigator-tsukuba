import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../../types/boat_type.dart';
import 'shell.dart';

/// 旧版の正投影画像を検証するための読み込み。航行画面の1×と4+はShellMeshを使用する。
class ScullMarker {
  static const assets = {
    BoatType.r_1x: 'assets/data/single_scull.png',
    BoatType.r_4p: 'assets/data/coxed_four.png',
  };
  static final _pending = <BoatType, Future<Image?>>{};
  static final _cached = <BoatType, Image>{};

  static Image? cachedFor(BoatType type) => _cached[type];

  static Future<Image?> load([BoatType type = BoatType.r_1x]) =>
      _pending.putIfAbsent(type, () => _load(type));

  static Future<Image?> _load(BoatType type) async {
    final asset = assets[type];
    if (asset == null) return null;
    try {
      final data = await rootBundle.load(asset);
      final codec = await instantiateImageCodec(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      try {
        return _cached[type] = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } catch (error) {
      debugPrint('${type.displayLabel}のベクトル描画を使います。$error');
      return null;
    }
  }

  static void draw(
      Canvas canvas, RiverShellProjection shell, BoatType type, Image? image) {
    if (!assets.containsKey(type) || image == null) {
      drawRiverShell(canvas, shell.project, type);
      return;
    }
    final four = type == BoatType.r_4p;
    final size = (four ? 164 : 171) * shell.scale;
    final dest =
        Rect.fromCenter(center: shell.center, width: size, height: size);
    canvas.drawOval(
        Rect.fromCenter(
            center: shell.center,
            width: size * .068,
            height: size * (four ? .73 : .61)),
        Paint()..color = const Color(0x450d2536));
    canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        dest,
        Paint()..filterQuality = FilterQuality.medium);
  }
}
