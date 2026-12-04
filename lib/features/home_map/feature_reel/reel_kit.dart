import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'reel_palette.dart';

// # 紹介の枠の絵の道具
//
// 場面はどれも「時刻 t を受け取って、その瞬間の絵を描く」純粋な関数である
// (`ReelScene.paint`)。ここには、場面が共通で使う部品(水面・艇・スマホ・
// 音の波・指など)と、時間の割り振りに使う関数を置く。
//
// 絵はすべて幅 [reelWidth] × 高さ [reelHeight] の論理座標で描く。実際の
// 大きさへの拡大は枠の側(`FeatureReel`)が canvas を拡大して行う。
// 寸法と時間の割り振りは、利用者に見てもらって決めたモックアップ
// (使いやすさ提案_2026-12-03/ホームのアニメーション_モックアップ_動きだけ版.html)
// を書き写したもの。数字を変えると見た目が変わるので、直すときはモックアップと
// 合わせて直す。

/// 絵の論理座標の幅。
const double reelWidth = 288;

/// 絵の論理座標の高さ。
const double reelHeight = 120;

/// v を a〜b に収める。
double clampD(double v, [double a = 0, double b = 1]) =>
    v < a ? a : (v > b ? b : v);

/// t が a→b を進んだ割合(0〜1)。
double seg(double t, double a, double b) => clampD((t - a) / (b - a));

/// ゆっくり始まりゆっくり止まる(二次)。
double ease(double x) =>
    x < 0.5 ? 2 * x * x : 1 - math.pow(-2 * x + 2, 2).toDouble() / 2;

double lerpD(double a, double b, double x) => a + (b - a) * x;

/// 少し行き過ぎて戻る(ポンと出る動き)。
double back(double x) {
  const c = 1.7;
  final d = x - 1;
  return 1 + (c + 1) * d * d * d + c * d * d;
}

/// a〜b の間で 0→1→0 と山になる。
double pulse(double t, double a, double b) => math.sin(seg(t, a, b) * math.pi);

/// 正の剰余(JS の % と同じく、t が正のときに使う)。
double fmod(double a, double b) => a - (a / b).floorToDouble() * b;

/// 絵を描く道具一式。1回の描画ごとに作る(状態は不透明度の重なりだけ)。
class ReelKit {
  ReelKit(this.canvas, this.p, this._texts);

  final Canvas canvas;
  final ReelPalette p;
  final ReelTextCache _texts;

  double _alpha = 1;
  final _alphaStack = <double>[];

  /// いまの重なった不透明度。
  double get alpha => _alpha;

  /// 位置・回転・拡大・不透明度を一時的に変えて [body] を描く。
  void group(
    void Function() body, {
    double alpha = 1,
    double dx = 0,
    double dy = 0,
    double rotate = 0,
    double scale = 1,
    double? scaleX,
  }) {
    canvas.save();
    _alphaStack.add(_alpha);
    _alpha *= alpha;
    if (dx != 0 || dy != 0) canvas.translate(dx, dy);
    if (rotate != 0) canvas.rotate(rotate);
    final sx = scaleX ?? scale;
    if (sx != 1 || scale != 1) canvas.scale(sx, scale);
    body();
    _alpha = _alphaStack.removeLast();
    canvas.restore();
  }

  /// [rect] の中だけに描く。
  void clipped(RRect rect, void Function() body) {
    canvas.save();
    canvas.clipRRect(rect);
    body();
    canvas.restore();
  }

  Color _c(Color c) => _alpha >= 1 ? c : c.withValues(alpha: c.a * _alpha);

  Paint fill(Color c) => Paint()
    ..color = _c(c)
    ..isAntiAlias = true;

  Paint stroke(Color c, double width, {StrokeCap cap = StrokeCap.butt}) =>
      Paint()
        ..color = _c(c)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = cap
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true;

  // ---------------------------------------------------------------- 基本の形

  void rect(double x, double y, double w, double h, Color c) =>
      canvas.drawRect(Rect.fromLTWH(x, y, w, h), fill(c));

  RRect rr(double x, double y, double w, double h, double r) {
    // 幅や高さより大きな角丸は、canvas の roundRect と同じく縮めて描く。
    final rad = math.max(0.0, math.min(r, math.min(w, h) / 2));
    return RRect.fromLTRBR(x, y, x + w, y + h, Radius.circular(rad));
  }

  void rrFill(double x, double y, double w, double h, double r, Color c) =>
      canvas.drawRRect(rr(x, y, w, h, r), fill(c));

  void rrStroke(double x, double y, double w, double h, double r, Color c,
          double width) =>
      canvas.drawRRect(rr(x, y, w, h, r), stroke(c, width));

  void circle(double x, double y, double r, Color c) {
    if (r <= 0) return;
    canvas.drawCircle(Offset(x, y), r, fill(c));
  }

  void ring(double x, double y, double r, Color c, double width) {
    if (r <= 0) return;
    canvas.drawCircle(Offset(x, y), r, stroke(c, width));
  }

  /// 円弧。角度は canvas の arc と同じく、右が0で時計回り。
  void arc(double x, double y, double r, double from, double to, Color c,
      double width,
      {StrokeCap cap = StrokeCap.butt}) {
    if (r <= 0 || to <= from) return;
    canvas.drawArc(Rect.fromCircle(center: Offset(x, y), radius: r), from,
        to - from, false, stroke(c, width, cap: cap));
  }

  void line(double x0, double y0, double x1, double y1, Color c, double width,
          {StrokeCap cap = StrokeCap.butt}) =>
      canvas.drawLine(
          Offset(x0, y0), Offset(x1, y1), stroke(c, width, cap: cap));

  /// 点線。[on] 描いて [off] 空ける、を繰り返す。
  void dashed(Path path, Color c, double width, double on, double off) =>
      canvas.drawPath(dashPath(path, on, off), stroke(c, width));

  // ---------------------------------------------------------------- 文字

  TextPainter _tp(String s, double size, FontWeight w, Color c) =>
      _texts.get(s, size, w, _c(c));

  /// 文字。[y] は文字の下の線(JS の fillText と同じ alphabetic)。
  /// [middle] のときは [y] が文字の高さの真ん中。
  void text(
    String s,
    double x,
    double y, {
    required double size,
    required FontWeight weight,
    required Color color,
    TextAlign align = TextAlign.left,
    bool middle = false,
  }) {
    final tp = _tp(s, size, weight, color);
    final left = align == TextAlign.center ? x - tp.width / 2 : x;
    final top = middle
        ? y - tp.height / 2
        : y - tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    tp.paint(canvas, Offset(left, top));
  }

  /// 文字の幅(並べて置くとき用)。
  double textWidth(String s, double size, FontWeight weight) =>
      _texts.get(s, size, weight, const Color(0xFF000000)).width;

  // ---------------------------------------------------------------- 部品

  /// 絵の水面。[x0]〜[x1] に、ゆるい波の線を4本。
  void water({double x0 = 0, double x1 = reelWidth}) {
    rect(x0, 0, x1 - x0, reelHeight, p.water);
    canvas.drawPath(_wavePath(x0, x1), stroke(p.waterLine, 2));
  }

  static final _waveCache = <int, Path>{};
  static Path _wavePath(double x0, double x1) =>
      _waveCache.putIfAbsent((x0 * 1000 + x1).round(), () {
        final path = Path();
        for (var i = 0; i < 4; i++) {
          final y = 18 + i * 28.0;
          var first = true;
          for (var x = x0; x <= x1; x += 8) {
            final yy = y + math.sin(x / 18 + i) * 2;
            if (first) {
              path.moveTo(x, yy);
              first = false;
            } else {
              path.lineTo(x, yy);
            }
          }
        }
        return path;
      });

  static final Path _hull = Path()
    ..moveTo(-21, 0)
    ..quadraticBezierTo(-4, -5, 21, 0)
    ..quadraticBezierTo(-4, 5, -21, 0)
    ..close();

  /// 漕いでいる艇。[phase] でオールが前後する。[rest] ならオールを止める。
  /// [phone] なら艇の上にスマホ。
  void boat(
    double x,
    double y,
    Color color, {
    double dir = 1,
    double s = 1,
    double phase = 0,
    bool phone = false,
    bool rest = false,
    double rot = 0,
  }) {
    group(dx: x, dy: y, rotate: rot, scale: s, scaleX: dir * s, () {
      final sw = rest ? 0.0 : math.sin(phase) * 7;
      for (final k in const [-1.0, 1.0]) {
        line(2, 0, 2 + sw, k * 13, color, 2, cap: StrokeCap.round);
        canvas.drawOval(
            Rect.fromCenter(
                center: Offset(2 + sw, k * 13), width: 4.4, height: 7),
            fill(color));
      }
      canvas.drawPath(_hull, fill(color));
      if (phone) {
        rrFill(-11, -3.5, 6, 7, 1.2, p.device);
        rect(-10, -2.5, 4, 5, p.phoneGlass);
      }
    });
  }

  /// スマホの本体。画面の四角(x, y, w, h)を返す。
  Rect phoneBody(double x, double y, double w, double h) {
    rrFill(x, y, w, h, math.min(w, h) * .16, p.device);
    rrFill(x + 3, y + 4, w - 6, h - 8, 3, p.screen);
    return Rect.fromLTWH(x + 3, y + 4, w - 6, h - 8);
  }

  /// 左右へ広がる音の波(3重)。[t] は 0〜1 を繰り返す進み。
  void soundArcs(double x, double y, double t, Color color,
      {double spread = .8, double big = 1}) {
    for (var i = 0; i < 3; i++) {
      final q = fmod(t + i / 3, 1);
      group(alpha: 1 - q, () {
        for (final base in const [0.0, math.pi]) {
          arc(x, y, (6 + q * 16) * big, base - spread, base + spread, color,
              2.2);
        }
      });
    }
  }

  static final Path _speakerBody = Path()
    ..moveTo(-7, -3)
    ..lineTo(-3, -3)
    ..lineTo(2, -8)
    ..lineTo(2, 8)
    ..lineTo(-3, 3)
    ..lineTo(-7, 3)
    ..close();

  /// スピーカーの印。
  void speaker(double x, double y, double s, Color color) {
    group(dx: x, dy: y, scale: s, () {
      canvas.drawPath(_speakerBody, fill(color));
      arc(3, 0, 5, -.8, .8, color, 1.8);
      arc(3, 0, 9, -.8, .8, color, 1.8);
    });
  }

  /// 指の印。[press] で押し込み、[hold] で長押しの輪が回る。
  void finger(double x, double y,
      {double press = 0, double alpha = 1, double hold = 0}) {
    if (alpha <= 0) return;
    group(alpha: alpha, () {
      if (hold > 0) {
        arc(x, y, 15, -math.pi / 2, -math.pi / 2 + hold * math.pi * 2, p.pri,
            2.5);
      }
      circle(x, y, 12 + press * 4, p.fingerShadow);
      circle(x, y, 8 - press * 1.5, p.fingerFill);
      ring(x, y, 8 - press * 1.5, p.fingerStroke, 2);
    });
  }

  /// チェックの印。[t] が 0→1 でポンと出る。
  void check(double x, double y, double t) {
    if (t <= 0) return;
    final k = back(t);
    group(dx: x, dy: y, scale: k, () {
      circle(0, 0, 8, p.ok);
      canvas.drawPath(
          Path()
            ..moveTo(-3.5, 0)
            ..lineTo(-1, 2.8)
            ..lineTo(3.8, -2.6),
          stroke(p.onOk, 2.2, cap: StrokeCap.round));
    });
  }

  /// 時計の印。
  void clockIcon(double x, double y, double r, Color color) {
    ring(x, y, r, color, 1.6);
    line(x, y, x, y - r * .6, color, 1.6);
    line(x, y, x + r * .5, y, color, 1.6);
  }

  /// 太陽の印(その日だけの臨時の区域に付ける)。
  void sun(double x, double y, double r, double a) {
    if (a <= 0) return;
    group(alpha: a, () {
      circle(x, y, r, p.sun);
      for (var i = 0; i < 8; i++) {
        final an = i * math.pi / 4;
        line(
            x + math.cos(an) * (r + 2.5),
            y + math.sin(an) * (r + 2.5),
            x + math.cos(an) * (r + 5.5),
            y + math.sin(an) * (r + 5.5),
            p.sun,
            1.6);
      }
    });
  }

  /// 立っている人(監視の場面)。[x] は体の中心、[fy] は足もと。手前の腕を
  /// 曲げて、手を ([hx], [hy]) に置く(持っているスマホの縁)。[lean] (0〜1)
  /// だけ上半身を左へ乗り出す。
  void watcher(
      double x, double fy, double lean, double hx, double hy, Color color) {
    final bx = x - lean * 3;
    // 脚
    line(x - 3, fy - 30, x - 6, fy - 1, color, 6, cap: StrokeCap.round);
    line(x + 3, fy - 30, x + 6, fy - 1, color, 6, cap: StrokeCap.round);
    // 胴
    rrFill(bx - 10, fy - 64, 20, 38, 8, color);
    // 奥の腕(体の横に下ろす)
    line(bx + 6, fy - 58, bx + 9, fy - 36, color, 5, cap: StrokeCap.round);
    // 手前の腕(ひじを曲げてスマホをつかむ)
    final sx = bx - 5, sy = fy - 58;
    final ex = lerpD(sx, hx, .45) + 3, ey = math.max(sy, hy) + 12;
    canvas.drawPath(
        Path()
          ..moveTo(sx, sy)
          ..lineTo(ex, ey)
          ..lineTo(hx + 3, hy),
        stroke(color, 5, cap: StrokeCap.round));
    circle(hx + 2, hy, 4, color);
    // 頭
    circle(bx - lean * 1.5, fy - 75, 9, color);
  }
}

/// [src] を点線にした線。
Path dashPath(Path src, double on, double off) {
  final out = Path();
  for (final m in src.computeMetrics()) {
    var d = 0.0;
    var draw = true;
    while (d < m.length) {
      final len = draw ? on : off;
      if (draw) {
        out.addPath(m.extractPath(d, math.min(d + len, m.length)), Offset.zero);
      }
      d += len;
      draw = !draw;
    }
  }
  return out;
}

/// 文字の組版の作り置き。
///
/// 数字が毎フレーム変わる場面があるので、上限を決めて古いものから捨てる。
/// 枠の中の絵は端末の文字サイズの設定に合わせて大きくしない(枠の寸法が
/// 決まっているため。機能名の見出しは枠の外の普通の文字なので設定に従う)。
class ReelTextCache {
  ReelTextCache({this.capacity = 64, this.fontFamily});

  final int capacity;

  /// 書体。ふだんは端末の書体(null)。絵を画像に書き出して確かめるときだけ指定する。
  final String? fontFamily;
  final _map = <String, TextPainter>{};

  TextPainter get(String s, double size, FontWeight w, Color c) {
    final key = '$s|$size|${w.value}|${c.toARGB32()}';
    final hit = _map.remove(key);
    if (hit != null) {
      _map[key] = hit;
      return hit;
    }
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          fontFamily: fontFamily,
          fontSize: size,
          fontWeight: w,
          color: c,
          height: 1.0,
          locale: const ui.Locale('ja', 'JP'),
          fontFeatures: const [ui.FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
      maxLines: 1,
    )..layout();
    _map[key] = tp;
    while (_map.length > capacity) {
      _map.remove(_map.keys.first)?.dispose();
    }
    return tp;
  }

  void dispose() {
    for (final tp in _map.values) {
      tp.dispose();
    }
    _map.clear();
  }
}
