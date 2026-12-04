import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../services/map_display_settings_service.dart';
import '../map_menu_layout.dart';
import 'reel_kit.dart';
import 'reel_palette.dart';
import 'reel_scene.dart';
import 'scenes/boat_warning_scene.dart';
import 'scenes/hazard_edit_scene.dart';
import 'scenes/instrument_scene.dart';
import 'scenes/record_review_scene.dart';
import 'scenes/watch_scene.dart';
import 'scenes/workout_scene.dart';

// # ホームの機能の紹介(紹介の枠)
//
// 出艇前のホーム画面で、航行スタートの上に小さな枠を浮かべ、アプリでできる
// ことを短いアニメーションで順に流す(2026-12-03 利用者決定。設計は
// docs/design_notes/2026-12-04_ホームの機能紹介.md)。
//
// **安全の経路とは切り離してある。** 読むのは表示の設定だけで、GPS・警告・
// 位置の共有・記録には一切さわらない。音も鳴らさない(本物の警告音と
// 取り違えないため。警告の場面でも、音は広がる波の絵で表す)。ホーム以外
// (航行中・監視中・切り替え中)では呼び出し側が木構造から外すので、
// タイマーごと捨てられる。
//
// **軽く描く。** 新しいパッケージや画像は足さず、絵はすべてコードで描く
// (アプリの容量をほとんど増やさない)。
// - 描き直すのは枠の中だけ(RepaintBoundary)。ウィジェットは組み立て直さず、
//   CustomPainter の repaint だけで描き直す
// - 1秒に30回まで。毎フレームのタイマー(Ticker)にすると、地図(ネイティブの
//   部品)の上で毎フレーム画面を合成し直すことになるので、30回/秒のタイマーで
//   必要なときだけ描画を頼む
// - 止まっているとき(下記)はタイマーを止め、何も描かない
//
// 止めるとき: 画面のどこかを指で触っている間と離して3秒、ほかの画面やシートが
// 上に開いている間、アプリが裏に回っている間。端末の「動きを減らす」設定の
// ときは動かさず、場面ごとの代表の1枚を6秒ごとに切り替える。

/// 流す場面と順番。
const List<ReelScene> featureReelScenes = [
  BoatWarningScene(),
  WatchScene(),
  InstrumentScene(),
  WorkoutScene(),
  HazardEditScene(),
  RecordReviewScene(),
];

/// 描き直しの間隔(1秒に30回)。
const Duration featureReelFrameInterval = Duration(milliseconds: 33);

/// 指を離してから、また流し始めるまで。
const Duration featureReelTouchResumeDelay = Duration(seconds: 3);

/// 指を離した知らせが来ないまま、これだけたったら触っていないとみなす。
const Duration _stuckPointerReset = Duration(seconds: 20);

/// 「動きを減らす」設定のとき、1枚を見せる長さ(秒)。
const double featureReelStillSeconds = 6;

/// 場面の始めと終わりに、ふわっと出し入れする長さ(秒)。
const double _fadeSeconds = 0.3;

/// これより低い画面(横向きなど)では枠を出さない。地図がほとんど隠れるため。
const double featureReelMinScreenHeight = 560;

/// 枠の幅の上限。絵(288)に縁の余白を足した幅。
const double _maxFrameWidth = reelWidth + 12;

/// ホームで機能の紹介を流すかの設定(メニューの「表示」で切り替える)。
///
/// 読み終わるまでは false にしておく(切っている人に一瞬見せないため)。
class FeatureReelSetting extends ValueNotifier<bool> {
  FeatureReelSetting(this._service) : super(false);

  final MapDisplaySettingsService _service;

  bool _disposed = false;

  Future<void> load() async {
    final enabled = await _service.loadShowFeatureReel();
    if (!_disposed) value = enabled;
  }

  void set(bool enabled) {
    value = enabled;
    unawaited(_service.saveShowFeatureReel(enabled));
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// [FeatureReelSetting] を作って読み込み、変わったら組み立て直す。
FeatureReelSetting useFeatureReelSetting() {
  final setting =
      useMemoized(() => FeatureReelSetting(MapDisplaySettingsService()));
  useEffect(() {
    unawaited(setting.load());
    return setting.dispose;
  }, [setting]);
  useListenable(setting);
  return setting;
}

/// 紹介の枠。
class FeatureReel extends StatefulWidget {
  const FeatureReel({
    super.key,
    required this.onOpenMenuItem,
    this.avoidKey,
    this.scenes = featureReelScenes,
  });

  /// 押した場面の行き先がメニューの項目のとき、それを開く。
  final ValueChanged<MapMenuItemId> onOpenMenuItem;

  /// 重ならないように避ける部品(地図の右下のボタン)。枠がそれと横に重なる
  /// ときは、枠をそのボタンの上まで持ち上げる。
  final GlobalKey? avoidKey;

  final List<ReelScene> scenes;

  @override
  State<FeatureReel> createState() => FeatureReelState();
}

@visibleForTesting
class FeatureReelState extends State<FeatureReel> {
  final _clock = _ReelClock();
  final _texts = ReelTextCache();
  final _wall = Stopwatch()..start();
  late final AppLifecycleListener _life;

  Timer? _timer;
  Duration _lastTick = Duration.zero;
  Duration _resumeAt = Duration.zero;
  int _pointers = 0;
  Duration _lastPointerAt = Duration.zero;
  bool _appActive = true;
  bool _routeCurrent = true;
  bool _tickerOn = true;
  bool _reduceMotion = false;
  bool _tallEnough = true;
  bool _timerForStill = false;

  final _frameKey = GlobalKey();

  /// [FeatureReel.avoidKey] を避けるために枠を持ち上げる量。
  double _lift = 0;

  /// 持ち上げる量を一度測り終えたか。測る前の1フレームは見せない
  /// (重なった位置で一瞬見えてから動くのを避ける)。
  bool _placed = false;

  /// 経過時間の出どころをテストで差し替える(テストの時計は止まった時計の
  /// ため、ストップウォッチが進まない)。
  @visibleForTesting
  static Duration Function()? debugElapsed;

  Duration get _now => debugElapsed?.call() ?? _wall.elapsed;

  /// いま流している場面の番号(テスト用)。
  @visibleForTesting
  int get sceneIndex => _clock.index;

  /// いまの場面の中の時刻(秒。テスト用)。
  @visibleForTesting
  double get sceneTime => _clock.t;

  /// 描き直しのタイマーが動いているか(テスト用)。
  @visibleForTesting
  bool get isRunning => _timer != null;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _appActive = state == null || state == AppLifecycleState.resumed;
    _life = AppLifecycleListener(onStateChange: (s) {
      _appActive = s == AppLifecycleState.resumed;
      _sync();
    });
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _tickerOn = TickerMode.valuesOf(context).enabled;
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _tallEnough =
        MediaQuery.sizeOf(context).height >= featureReelMinScreenHeight;
    _sync();
  }

  @override
  void didUpdateWidget(covariant FeatureReel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_clock.index >= widget.scenes.length) _clock.jump(0, 0);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _life.dispose();
    _timer?.cancel();
    _clock.dispose();
    _texts.dispose();
    super.dispose();
  }

  // 画面のどこを触っても(地図も)止める。地図はネイティブの部品だが、指の
  // イベントは Flutter を通るので、ここで受け取れる。
  void _onPointer(PointerEvent e) {
    if (e is PointerDownEvent) {
      _pointers++;
      _lastPointerAt = _now;
    } else if (e is PointerUpEvent || e is PointerCancelEvent) {
      _pointers = math.max(0, _pointers - 1);
      _lastPointerAt = _now;
      _resumeAt = _now + featureReelTouchResumeDelay;
    }
  }

  bool get _touchPaused {
    final now = _now;
    // 指を離した知らせを取りこぼしても、止まったままにならないようにする
    // (20秒あれば、地図を動かす操作はふつう終わっている)。
    if (_pointers > 0 && now - _lastPointerAt > _stuckPointerReset) {
      _pointers = 0;
    }
    return _pointers > 0 || now < _resumeAt;
  }

  void _sync() {
    final run = mounted &&
        _routeCurrent &&
        _tickerOn &&
        _appActive &&
        _tallEnough &&
        widget.scenes.isNotEmpty;
    if (run && _timer != null && _timerForStill == _reduceMotion) return;
    _timer?.cancel();
    _timer = null;
    if (!run) return;
    _timerForStill = _reduceMotion;
    _lastTick = _now;
    _timer = Timer.periodic(
      _reduceMotion
          ? const Duration(milliseconds: 250)
          : featureReelFrameInterval,
      (_) => _tick(),
    );
  }

  void _tick() {
    final now = _now;
    // 間が大きく空いたとき(端末が一時的に重かったなど)に、絵が飛ばないよう
    // 1回に進める量を抑える。「動きを減らす」ときは間隔が 0.25 秒なので広めに取る。
    final dt = math.min(
        _reduceMotion ? 0.5 : 0.1, (now - _lastTick).inMicroseconds / 1e6);
    _lastTick = now;
    if (_touchPaused || widget.scenes.isEmpty) return;
    final scene = widget.scenes[_clock.index];
    final length = _reduceMotion ? featureReelStillSeconds : scene.duration;
    var t = _clock.t + dt;
    var index = _clock.index;
    if (t >= length) {
      t = 0;
      index = (index + 1) % widget.scenes.length;
    }
    final changed = index != _clock.index;
    // 「動きを減らす」ときは、場面が替わるときだけ描き直す。
    _clock.jump(index, t, notify: changed || !_reduceMotion);
    if (changed) setState(() {});
  }

  /// 避ける部品と枠の位置を比べ、横に重なっていれば、その上端より
  /// 8 だけ上に枠の下端が来るように持ち上げる。
  void _place() {
    if (!mounted) return;
    var lift = 0.0;
    final frame = _frameKey.currentContext?.findRenderObject();
    final avoid = widget.avoidKey?.currentContext?.findRenderObject();
    if (frame is RenderBox &&
        avoid is RenderBox &&
        frame.hasSize &&
        avoid.hasSize &&
        frame.attached &&
        avoid.attached) {
      final f = frame.localToGlobal(Offset.zero) & frame.size;
      final a = avoid.localToGlobal(Offset.zero) & avoid.size;
      if (f.right > a.left && f.left < a.right) {
        lift = math.max(0.0, _lift + f.bottom - (a.top - 8));
      }
    }
    if (!_placed || (lift - _lift).abs() > 0.5) {
      setState(() {
        _placed = true;
        _lift = lift;
      });
    }
  }

  void _open(ReelScene scene) {
    final page = scene.destinationPage;
    if (page != null) {
      unawaited(
          Navigator.of(context).push(MaterialPageRoute<void>(builder: page)));
      return;
    }
    final item = scene.destinationMenuItem;
    if (item != null) widget.onOpenMenuItem(item);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.scenes.isEmpty || !_tallEnough) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final palette = dark ? ReelPalette.dark : ReelPalette.light;
    final scene = widget.scenes[_clock.index];
    final dotOff = dark ? const Color(0x3DFFFFFF) : const Color(0x2E000000);
    // 組み立てのたびに、避ける部品との位置を測り直す(地図のボタンの数や
    // 文字の大きさが変わっても重ならないように)。
    WidgetsBinding.instance.addPostFrameCallback((_) => _place());

    return Semantics(
      container: true,
      button: true,
      label: '機能の紹介。${scene.title}。${scene.description}',
      onTapHint: '${scene.destinationLabel}を開く',
      excludeSemantics: true,
      child: Opacity(
        opacity: _placed ? 1 : 0,
        child: Padding(
          padding: EdgeInsets.only(bottom: 12 + _lift),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _open(scene),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxFrameWidth),
              child: Container(
                key: _frameKey,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: palette.frame,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x2E000000),
                      blurRadius: 10,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 24),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6, 1, 6, 5),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                scene.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textScaler: MediaQuery.textScalerOf(context)
                                    .clamp(maxScaleFactor: 1.3),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: palette.pri,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            for (var i = 0; i < widget.scenes.length; i++)
                              Container(
                                margin: EdgeInsets.only(left: i == 0 ? 0 : 5),
                                width: i == _clock.index ? 14 : 5,
                                height: 5,
                                decoration: BoxDecoration(
                                  color:
                                      i == _clock.index ? palette.pri : dotOff,
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    AspectRatio(
                      aspectRatio: reelWidth / reelHeight,
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _ReelPainter(
                            clock: _clock,
                            scenes: widget.scenes,
                            palette: palette,
                            texts: _texts,
                            still: _reduceMotion,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// いまの場面と、その中の時刻。描き直しの合図も兼ねる。
class _ReelClock extends ChangeNotifier {
  int index = 0;
  double t = 0;

  void jump(int index, double t, {bool notify = true}) {
    this.index = index;
    this.t = t;
    if (notify) notifyListeners();
  }
}

class _ReelPainter extends CustomPainter {
  _ReelPainter({
    required this.clock,
    required this.scenes,
    required this.palette,
    required this.texts,
    required this.still,
  }) : super(repaint: clock);

  final _ReelClock clock;
  final List<ReelScene> scenes;
  final ReelPalette palette;
  final ReelTextCache texts;
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    if (scenes.isEmpty || size.isEmpty) return;
    final scene = scenes[clock.index % scenes.length];
    final k = size.width / reelWidth;
    canvas.save();
    canvas.scale(k, k);
    final frame =
        RRect.fromLTRBR(0, 0, reelWidth, reelHeight, const Radius.circular(10));
    canvas.clipRRect(frame);
    final kit = ReelKit(canvas, palette, texts);
    if (still) {
      scene.paint(kit, scene.stillTime);
    } else {
      final t = clock.t;
      scene.paint(kit, t);
      // 場面の始めと終わりは、枠の面の色を重ねてふわっと出し入れする。
      final a = math.min(seg(t, 0, _fadeSeconds),
          1 - seg(t, scene.duration - _fadeSeconds, scene.duration));
      if (a < 1) {
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, reelWidth, reelHeight),
          Paint()..color = palette.frame.withValues(alpha: 1 - a),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ReelPainter old) =>
      old.palette != palette ||
      old.still != still ||
      old.scenes != scenes ||
      old.clock != clock;
}
