import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/services/resilient_stream_supervisor.dart';

void main() {
  for (final protected in [true, false]) {
    test('T01 T04 pause between timer and cancellation, protected=$protected',
        () async {
      final streams = <StreamController<int>>[];
      var allow = true;
      final values = <int>[];
      final s = ResilientStreamSupervisor<int>(
          silenceTimeout: const Duration(milliseconds: 20),
          retryBackoff: const [Duration(milliseconds: 80)],
          canReconnect: () => allow);
      await s.start(
          streamFactory: () {
            final c = StreamController<int>(sync: true);
            streams.add(c);
            return c.stream;
          },
          onData: values.add);
      await Future<void>.delayed(const Duration(milliseconds: 45));
      allow = protected;
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(streams.length, protected ? 2 : 1);
      if (!protected) expect(streams.first.hasListener, isTrue);
      streams.last.add(1);
      allow = true;
      s.resumePending();
      expect(values, [1]);
      expect(streams.length, protected ? 2 : 1);
      allow = false;
      await streams.last.close();
      allow = true;
      s.resumePending();
      s.resumePending();
      await Future<void>.delayed(Duration.zero);
      expect(streams.length, protected ? 3 : 2);
      streams.last.add(2);
      expect(values, [1, 2]);
      await s.stop();
      for (final c in streams) {
        await c.close();
      }
    });
  }
}
