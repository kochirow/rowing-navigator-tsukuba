import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/services/navigation_lease.dart';
import 'package:rowing_navigator/services/geo_service.dart';
import 'package:geolocator/geolocator.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('rowing/navigation');
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
  test('T18 plugin owns notification until confirmation', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final service = GeoService();
    AndroidSettings settings() =>
        service.locationSettingsForTesting(LocationAccuracy.high)
            as AndroidSettings;
    expect(settings().foregroundNotificationConfig, isNotNull);
    service.independentNavigation = true;
    expect(settings().foregroundNotificationConfig, isNull);
  });
  testWidgets('T18 background release requires live native acknowledgement',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var held = true;
    final calls = <String>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call.method);
      return {
        'held': held,
        'foreground': true,
        'enabled': true,
        'permission': true
      };
    });
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final lease = NavigationLease((_, details) {
      throw StateError('logger');
    });
    lease.begin('a', () {});
    await tester.pump();
    expect(lease.independent, isTrue);
    expect(lease.canReconnect, isTrue);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(lease.canReconnect, lease.independent);
    held = false;
    final verification = lease.verify();
    await tester.pump();
    await verification;
    expect(lease.canReconnect, isFalse);
    lease.end();
    await tester.pump();
    expect(calls.last, 'stop');
    expect(calls.where((e) => e == 'start').length, lease.independent ? 1 : 0);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('ending during startup ignores a late promotion', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final delayed = Completer<Object?>();
    final calls = <String>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call.method);
      if (call.method == 'start') return delayed.future;
      return null;
    });
    final lease = NavigationLease((_, __) {});
    final pending = lease.begin('cancel', () => fail('unexpected reconnect'));
    await tester.pump();
    lease.end();
    delayed.complete({
      'foreground': true,
      'held': true,
      'permission': true,
      'enabled': true
    });
    await tester.pump();
    await pending;
    await tester.pump(const Duration(seconds: 16));
    expect(calls, ['begin', 'start', 'stop']);
    expect(lease.canReconnect, isFalse);
    expect(lease.independent, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final timeout in [false, true]) {
    testWidgets(
        'T18 failed start (timeout=$timeout) selects plugin for this session',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final delayed = Completer<Object?>();
      final calls = <String>[];
      bool? pluginForeground = true;
      final events = <Map<String, dynamic>>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async {
        calls.add(call.method);
        if (call.method == 'start') {
          if (timeout) return delayed.future;
          throw PlatformException(
              code: 'navigation', message: 'SecurityException');
        }
        return call.method == 'snapshot'
            ? {'pluginForeground': pluginForeground}
            : null;
      });
      final lease = NavigationLease((_, details) => events.add(details));
      final pending = lease.begin('b', () {});
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await pending;
      expect(calls, ['begin', 'start', 'fallback']);
      expect(
          events.singleWhere((e) => e['action'] == 'selected'),
          containsPair(
              'reason', timeout ? 'TimeoutException' : 'SecurityException'));
      delayed.complete({
        'foreground': true,
        'held': true,
        'permission': true,
        'enabled': true
      });
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      lease.lifecycle(() {});
      await tester.pump();
      expect(lease.unavailable.value, isFalse);
      pluginForeground = null;
      await tester.pump(const Duration(seconds: 15));
      expect(lease.unavailable.value, isTrue);
      expect(lease.independent, isFalse);
      expect(lease.canReconnect, isFalse);
      lease.end();
      await tester.pump();
      debugDefaultTargetPlatformOverride = null;
    });
  }
  test('iOS counts fixes and limits repeated diagnostics', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final events = <String>[];
    final lease = NavigationLease((type, _) => events.add(type));
    await lease.begin('c', () {});
    for (var i = 0; i < 100; i++) {
      lease.recordAccepted(i.isEven);
      lease.pollLog('gps_position_poll_skipped', {});
    }
    lease.end();
    expect(lease.summary['pollSkipped'], 100);
    expect(lease.summary['streamAccepted'], 50);
    expect(lease.summary['pollAccepted'], 50);
    expect(events,
        ['navigation_lease', 'gps_position_poll_skipped', 'navigation_lease']);
  });
}
