import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/features/home_map/widgets/warning_audio_volume_sheet.dart';
import 'package:rowing_navigator/services/warning_audio_volume_settings_service.dart';
import 'package:rowing_navigator/theme/app_theme.dart';
import 'package:rowing_navigator/voice/voice_sound.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('rowing/voice-sound');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('音の加工が使えなくても通話の処理を止めない', () async {
    SharedPreferences.setMockInitialValues({});
    await VoiceSound.open();
    await VoiceSound.talk(true);
    expect(await VoiceSound.summary(), '音の加工: 使えません');
    await VoiceSound.close();
  });

  test('風の低減が止まった理由を、エラーと処理の遅れで分けて出す', () async {
    var stats = <String, Object>{};
    messenger.setMockMethodCallHandler(channel, (_) async => stats);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<String> summary({bool failed = false, bool stopped = false}) {
      stats = {
        'renderSeconds': 436,
        'limitedPermille': 4,
        'isolationReady': true,
        'isolationStopped': stopped,
        'isolationFailed': failed,
        'isolationBlocks': 100,
        'isolationAverageMs': 0.75,
        'isolationWorstMs': 5.0,
      };
      return VoiceSound.summary();
    }

    expect(await summary(), contains('風の低減 平均0.8・最大5.0ミリ秒'));
    expect(await summary(failed: true, stopped: true), contains('停止(エラー)'));
    expect(
        await summary(stopped: true), contains('停止(処理が間に合わない) 平均0.8・最大5.0ミリ秒'));
    stats = {
      'renderSeconds': 9,
      'limitedPermille': 0,
      'isolationBuiltIn': true
    };
    expect(await VoiceSound.summary(), contains('風の低減 標準の雑音低減'));
  });

  test('声の音量は警告音と別に保存し、0%は次回へ残さない', () async {
    SharedPreferences.setMockInitialValues({});
    final sent = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'volume') sent.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await VoiceVolume.instance.set(0.6);
    await VoiceVolume.instance.set(0);
    expect(sent, [0.6, 0.0]);
    expect(
        await WarningAudioVolumeSettingsService('voice_app_volume_v1').load(),
        0.6);
    expect(await WarningAudioVolumeSettingsService().load(), 1);
  });

  testWidgets('警告音と通話の声を別々に調節できる', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final warning = WarningAudioVolume()..value = 0.8;
    final voice = WarningAudioVolume()..value = 0.5;
    await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () => showVolumeSheet(context,
                    warning: warning,
                    onWarningChanged: (v) async => warning.value = v,
                    voice: voice,
                    onVoiceChanged: (v) async => voice.value = v),
                child: const Text('開く')))));
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();
    expect(find.text('80%'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    await tester.tap(find.byTooltip('通話の声を消音'));
    await tester.pumpAndSettle();
    expect(voice.value, 0);
    expect(warning.value, 0.8);
    expect(tester.takeException(), isNull);
  });
}
