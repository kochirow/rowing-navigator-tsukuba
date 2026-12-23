import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:thermion_flutter/thermion_flutter.dart' as t;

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
  bool busy = false, requested = false;
  double aspect = 2;
  static const labels = ['航行視点', 'シングルスカル', '土浦橋'];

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
      for (final file in ['tsuchiura', 'single_scull']) {
        final data = await rootBundle.load('assets/$file.glb');
        await v.loadGltfFromBuffer(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      }
      final cam = await v.getActiveCamera();
      await cam.setExposure(11, 1 / 125, 100);
      engine = v;
      await update();
      await v.setRendering(true);
      if (mounted) setState(() {});
      return v;
    } catch (e, st) {
      engine = null;
      if (mounted) setState(() => problem = e.toString());
      debugPrint('3D initialization failed $e $st');
      await viewer?.dispose();
      rethrow;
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
        final (x, y, z, range, up, lens) = switch (shot) {
          0 => (0.0, .15, -2.85, 14.9, 4.8, 28.0),
          1 => (0.0, .34, 0.0, 6.3, 4.2, 32.0),
          _ => (1.0, 3.3, -58.0, 28.0, 3.0, 30.0),
        };
        final a = angle + [0.0, 1.32, .20][shot];
        await cam.lookAt(
          t.Vector3(
            x + math.sin(a) * range / scale,
            y + up / scale,
            z + math.cos(a) * range / scale,
          ),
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
          if (engine != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (d) {
                angle += d.delta.dx / size.width * math.pi;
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
                    children: [
                      _panel(
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          child: Text(
                            compact ? '桜川　1×' : '桜川　／　土浦橋　　　 1×',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      _panel(
                        const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Text(
                            '3D  ・  試作',
                            style: TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  if (engine != null)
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
                                  scale = math.max(.65, scale / 1.15);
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
                                  scale = 1;
                                  angle = 0;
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
                                  scale = math.min(1.85, scale * 1.15);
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
