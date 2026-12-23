import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:thermion_flutter/thermion_flutter.dart' as t;
import 'passage.dart';

void main() => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff157e83),
      useMaterial3: true,
    ),
    home: const Scene(),
  ),
);

class Scene extends StatefulWidget {
  const Scene({super.key});
  @override
  State<Scene> createState() => _SceneState();
}

class _SceneState extends State<Scene> {
  t.ThermionViewer? engine;
  String? problem;
  int shot = 0;
  double angle = 0, scale = 1;
  bool busy = false, requested = false, ready = false;
  double aspect = 2;
  static const labels = ['すれ違い', '1×', '4+', '俯瞰', '水面', '土浦橋'];

  Future<t.ThermionViewer> create() async {
    t.ThermionViewer? viewer;
    try {
      final v = viewer = await t.ThermionFlutterPlugin.createViewer();
      final scene = await v.view.getScene();
      await scene.setSkybox(
        await v.app.createColoredSkybox(r: .94, g: 1.14, b: 1.42, a: 1),
      );
      await v.loadIbl('assets/studio.ktx', intensity: 13800);
      await v.addDirectLight(
        t.DirectLight.sun(
          direction: t.Vector3(.78, -.74, -.28).normalized(),
          intensity: 46000,
          castShadows: false,
        ),
      );
      await v.view.setShadowsEnabled(false);
      for (final file in ['tsuchiura', 'single_scull', 'coxed_four']) {
        final data = await rootBundle.load('assets/$file.glb');
        final model = await v.loadGltfFromBuffer(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        if (file == 'coxed_four') {
          await model.setTransform(
            t.Matrix4.translationValues(otherX, 0, otherZ)..rotateY(math.pi),
          );
        }
      }
      final cam = await v.getActiveCamera();
      await cam.setExposure(11, 1 / 125, 100);
      engine = v;
      await update();
      await v.setRendering(true);
      if (mounted) unawaited(waitForCanvas(v));
      return v;
    } catch (e, st) {
      engine = null;
      if (mounted) setState(() => problem = e.toString());
      debugPrint('3D initialization failed $e $st');
      await viewer?.dispose();
      rethrow;
    }
  }

  // WebではキャンバスがDOMに入る前に初回のサイズ設定が走る場合がある。
  // 描画面と端末の寸法が揃うまでレイアウトを再要求し、案内を艇と同時に出す。
  Future<void> waitForCanvas(t.ThermionViewer v) async {
    for (var attempt = 0; attempt < 24; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      if (!mounted || engine != v) return;
      final viewport = await v.view.getViewport();
      if (!mounted || engine != v) return;
      final media = MediaQuery.of(context);
      final size = media.size * media.devicePixelRatio;
      final fits =
          (viewport.width - size.width).abs() <= 1 &&
          (viewport.height - size.height).abs() <= 1;
      if (fits) {
        await update();
        if (mounted && engine == v) setState(() => ready = true);
        return;
      }
      setState(() {});
    }
    if (mounted && engine == v) {
      setState(() => problem = '描画面の準備がタイムアウトしました。再読み込みしてください。');
    }
  }

  Future<void> update() async {
    requested = true;
    if (busy || engine == null) return;
    busy = true;
    try {
      final cam = await engine!.getActiveCamera();
      while (requested && mounted) {
        requested = false;
        final pose = frame(shot, scale, angle);
        final x = pose.x,
            y = pose.y,
            z = pose.z,
            range = pose.range,
            up = pose.up,
            lens = pose.lens,
            a = pose.angle;
        await cam.lookAt(
          t.Vector3(x + math.sin(a) * range, y + up, z + math.cos(a) * range),
          focus: t.Vector3(x, y, z),
        );
        await cam.setLensProjection(
          near: .12,
          far: 640,
          aspect: aspect,
          focalLength: lens,
        );
      }
    } finally {
      busy = false;
    }
  }

  @override
  void dispose() {
    engine = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (aspect != size.aspectRatio) {
      aspect = size.aspectRatio;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(update());
      });
    }
    final compact = size.width < 700;
    final overview = shot == 0 || shot == 3 || shot == 4;
    return Scaffold(
      backgroundColor: const Color(0xffdcecef),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (problem == null)
            t.ThermionWidget.create(
              viewerFactory: create,
              initial: const Center(child: CircularProgressIndicator()),
            )
          else
            Center(child: Text('3D表示を開始できませんでした。\n$problem')),
          if (engine != null && !ready && problem == null)
            const Center(child: CircularProgressIndicator()),
          if (ready && shot < 5)
            IgnorePointer(
              child: CustomPaint(
                painter: Passage(frame(shot, scale, angle), shot),
              ),
            ),
          if (ready)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (d) {
                setState(() => angle += d.delta.dx / size.width * math.pi);
                unawaited(update());
              },
            ),
          SafeArea(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 10 : 22,
                vertical: 12,
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _panel(
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              child: Text(
                                overview
                                    ? '桜川　／　1× 自艇'
                                    : switch (shot) {
                                        1 => '1×　シングルスカル',
                                        2 => '4+　舵手付きフォア',
                                        _ => '土浦橋',
                                      },
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _panel(
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (overview && size.width >= 480) ...[
                                const Icon(
                                  Icons.circle,
                                  size: 10,
                                  color: otherBoatColor,
                                ),
                                const SizedBox(width: 8),
                                const Text(
                                  '4+　筑波　22 m',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: otherLaneColor,
                                  ),
                                ),
                                const SizedBox(width: 16),
                              ],
                              const Text(
                                '造形見本・固定位置',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  if (ready)
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        _panel(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (int i = 0; i < labels.length; i++)
                                TextButton(
                                  style: TextButton.styleFrom(
                                    foregroundColor: shot == i
                                        ? const Color(0xff062e37)
                                        : Colors.white,
                                    padding: EdgeInsets.symmetric(
                                      horizontal: compact ? 10 : 17,
                                      vertical: 14,
                                    ),
                                    backgroundColor: shot == i
                                        ? const Color(0xff89e5e4)
                                        : Colors.transparent,
                                  ),
                                  onPressed: () {
                                    setState(() {
                                      shot = i;
                                      scale = 1;
                                      angle = 0;
                                    });
                                    unawaited(update());
                                  },
                                  child: Text(
                                    labels[i],
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        _panel(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: '縮小',
                                icon: const Icon(
                                  Icons.remove,
                                  color: Colors.white,
                                ),
                                onPressed: () {
                                  setState(() {
                                    scale = math.max(.65, scale / 1.15);
                                  });
                                  unawaited(update());
                                },
                              ),
                              IconButton(
                                tooltip: '視点を戻す',
                                icon: const Icon(
                                  Icons.center_focus_strong,
                                  color: Colors.white,
                                ),
                                onPressed: () {
                                  setState(() {
                                    scale = 1;
                                    angle = 0;
                                  });
                                  unawaited(update());
                                },
                              ),
                              IconButton(
                                tooltip: '拡大',
                                icon: const Icon(
                                  Icons.add,
                                  color: Colors.white,
                                ),
                                onPressed: () {
                                  setState(() {
                                    scale = math.min(1.85, scale * 1.15);
                                  });
                                  unawaited(update());
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel(Widget child) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xec102432),
      borderRadius: BorderRadius.circular(28),
    ),
    child: Padding(padding: const EdgeInsets.all(3), child: child),
  );
}
