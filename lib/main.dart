import 'dart:async';

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:rowing_navigator/config/credits_config.dart';
import 'package:rowing_navigator/firebase_options.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:rowing_navigator/screens/app_entry_gate.dart';
import 'package:rowing_navigator/theme/app_theme.dart';
import 'package:rowing_navigator/widgets/app_state_views.dart';
import 'package:rowing_navigator/widgets/startup_motto_view.dart';
import 'package:rowing_navigator/services/auto_log_upload_bootstrap.dart';
import 'package:rowing_navigator/services/safety_defaults_migration_service.dart';
import 'package:rowing_navigator/services/uncaught_error_journal.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 捕まえていない例外を診断ログへ残す(記録を足すだけで挙動は変えない)。
  installUncaughtErrorHandlers(appUncaughtErrorJournal);
  unawaited(appUncaughtErrorJournal.loadPreviousRun());
  LicenseRegistry.addLicense(_appLicenses);
  // 移行の失敗・応答停止でアプリが開かなくならないようにする(原則1)。
  await SafetyDefaultsMigrationService().migrateOnStartup();
  runApp(const ProviderScope(child: App()));
}

class FirebaseBootstrap extends StatefulWidget {
  final Future<void> Function()? initialize;
  final Future<void> Function()? activateAppCheck;
  final Widget? initializedChild;

  const FirebaseBootstrap({
    super.key,
    this.initialize,
    this.activateAppCheck,
    this.initializedChild,
  });

  @override
  State<FirebaseBootstrap> createState() => _FirebaseBootstrapState();
}

class _FirebaseBootstrapState extends State<FirebaseBootstrap> {
  static const _appCheckStartupTimeout = Duration(seconds: 3);
  static const _appCheckRetryDelays = <Duration>[
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 5),
  ];

  late Future<void> _initialization;
  Future<void>? _appCheckActivationInFlight;
  Timer? _appCheckRetryTimer;
  var _appCheckRetryAttempt = 0;
  var _appCheckActivated = false;

  @override
  void initState() {
    super.initState();
    _initialization = _initialize();
  }

  Future<void> _initialize() async {
    final customInitializer = widget.initialize;
    if (customInitializer != null) {
      await customInitializer();
      if (widget.activateAppCheck != null) {
        await _activateAppCheckWithoutBlockingLocalUse();
      }
      return;
    }
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    if (!kIsWeb) {
      await _activateAppCheckWithoutBlockingLocalUse();
      // 航行・監視を終えたら、診断ZIPを開発者のドライブへ自動で送る。
      // 受け口が未設定なら何もしない。失敗しても起動や航行は止めない。
      appAutoLogUpload.start();
    }
  }

  Future<void> _activateConfiguredAppCheck() {
    final customActivator = widget.activateAppCheck;
    if (customActivator != null) return customActivator();
    // firebase_app_check 0.5 で引数が provider オブジェクトへ変わった。
    // Apple の既定は DeviceCheck なので、App Attest を明示し続けること。
    return FirebaseAppCheck.instance.activate(
      providerAndroid: kDebugMode
          ? const AndroidDebugProvider()
          : const AndroidPlayIntegrityProvider(),
      providerApple: kDebugMode
          ? const AppleDebugProvider()
          : const AppleAppAttestWithDeviceCheckFallbackProvider(),
    );
  }

  /// App Checkの一時障害やattestation timeoutで、端末内マップ・固定区域・
  /// 記録まで起動不能にしない。Firebase自体の初期化失敗は従来どおり
  /// 明示エラーにし、App Checkだけをバックグラウンドで再試行する。
  Future<void> _activateAppCheckWithoutBlockingLocalUse() async {
    if (_appCheckActivated) return;
    final activation =
        _appCheckActivationInFlight ??= _activateConfiguredAppCheck();
    unawaited(
      activation.then<void>((_) {
        _appCheckActivated = true;
        _appCheckRetryAttempt = 0;
        _appCheckRetryTimer?.cancel();
      }, onError: (Object error, StackTrace stackTrace) {
        debugPrint(
            'App Check activation failed; retrying in background: $error');
      }).whenComplete(() {
        if (identical(_appCheckActivationInFlight, activation)) {
          _appCheckActivationInFlight = null;
        }
      }),
    );
    try {
      await activation.timeout(_appCheckStartupTimeout);
    } catch (error) {
      debugPrint('App Check startup is degraded: $error');
      _scheduleAppCheckRetry();
    }
  }

  void _scheduleAppCheckRetry() {
    if (_appCheckActivated || _appCheckRetryTimer?.isActive == true) return;
    final delayIndex =
        _appCheckRetryAttempt.clamp(0, _appCheckRetryDelays.length - 1).toInt();
    _appCheckRetryAttempt += 1;
    _appCheckRetryTimer = Timer(_appCheckRetryDelays[delayIndex], () {
      if (!mounted || _appCheckActivated) return;
      unawaited(_activateAppCheckWithoutBlockingLocalUse());
    });
  }

  void _retry() {
    final nextInitialization = _initialize();
    setState(() {
      _initialization = nextInitialization;
    });
  }

  @override
  void dispose() {
    _appCheckRetryTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _initialization,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: StartupMottoView(message: 'サービスを準備しています…'),
          );
        }
        if (snapshot.hasError) {
          return Scaffold(
            body: SafeArea(
              child: AppErrorView(
                icon: Icons.cloud_off,
                title: 'サービスを開始できませんでした',
                message: '通信状態を確認して再試行してください。繰り返す場合はサポートへ連絡してください。',
                primaryLabel: '再試行',
                onPrimary: _retry,
              ),
            ),
          );
        }
        return widget.initializedChild ?? const AppEntryGate();
      },
    );
  }
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Rowing Navigator',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      // 練習は日の出前後と夕方に集中する。暗い水面から真っ白な設定画面へ
      // 移ると、戻ったときしばらく水面が見えない。OS設定へ追従させる。
      darkTheme: buildAppDarkTheme(),
      themeMode: ThemeMode.system,
      home: const FirebaseBootstrap(),
    );
  }
}

/// ライセンス画面に、このアプリ自身のライセンス・NOTICE・音声クレジットを出す。
/// 読めなくてもアプリは止めない(ライセンス画面に出ないだけ)。
Stream<LicenseEntry> _appLicenses() async* {
  yield const LicenseEntryWithLineBreaks(
    ['Rowing Navigator 警告音声'],
    '$voiceCredit\n\n警告の読み上げ音声は VOICEVOX(ずんだもん)で作成しています。',
  );
  try {
    final text = await rootBundle.loadString('assets/fonts/YujiSyuku-OFL.txt');
    yield LicenseEntryWithLineBreaks(['Yuji Syuku(標語の毛筆フォント)'], text);
  } catch (error) {
    debugPrint('Font license is unavailable: $error');
  }
  try {
    final text =
        await rootBundle.loadString('assets/data/CDLA-Permissive-2.0.txt');
    yield LicenseEntryWithLineBreaks(
        ['Microsoft Global ML Building Footprints'],
        '桜川・霞ヶ浦周辺の建物外形を抽出・簡略化\n'
        'https://github.com/microsoft/GlobalMLBuildingFootprints\n\n$text');
  } catch (error) {
    debugPrint('Building data license is unavailable: $error');
  }
  yield LicenseEntryWithLineBreaks(
      ['国土地理院ベクトルタイル提供実験'],
      '桜川・霞ヶ浦の地形、建物、道路、橋面、工作物は、国土地理院ベクトルタイル提供実験のデータを加工して作成。\n'
      'https://maps.gsi.go.jp/development/vt.html\n'
      'https://www.gsi.go.jp/kikakuchousei/kikakuchousei40182.html');
  yield LicenseEntryWithLineBreaks(
      ['国土地理院 標高タイル'],
      '沿岸の地盤高と山並みは、国土地理院の標高タイル（DEM5A・DEM10B）を加工して作成。\n'
      'https://maps.gsi.go.jp/development/ichiran.html#dem');
  for (final asset in const ['NOTICE', 'LICENSE']) {
    try {
      final text = await rootBundle.loadString(asset);
      yield LicenseEntryWithLineBreaks(['Rowing Navigator'], text);
    } catch (error) {
      debugPrint('License asset $asset is unavailable: $error');
    }
  }
}
