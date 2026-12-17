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
  test('T18 plugin configuration remains the default', () {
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
}
