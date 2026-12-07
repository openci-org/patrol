import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:patrol_cli/src/android/multi_device_coordinator.dart';
import 'package:test/test.dart';

DeviceStep step(String device, {int index = 0, String phase = 'before'}) => (
  test: 'messages',
  index: index,
  device: device,
  action: 'tap',
  phase: phase,
);

// Represents the loopback app service that adb forwards for one device.
Future<Uri> serve(Future<void> Function(HttpRequest) handle) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    expect(request.headers.value('authorization'), 'test-token');
    await handle(request);
    await request.response.close();
  });
  addTearDown(() => server.close(force: true));
  return Uri.parse('http://127.0.0.1:${server.port}/multiDeviceStep');
}

void main() {
  late MultiDeviceCoordinator group;
  setUp(() => group = MultiDeviceCoordinator({'A', 'B'}, log: (_) {}));
  tearDown(() => group.close());

  test(
    'waits for both participants and tolerates a repeated arrival',
    () async {
      var released = false;
      final before = group.arrive('A', step('A')).then((_) => released = true);
      await Future<void>.delayed(Duration.zero);
      expect(released, isFalse);
      await group.arrive('B', step('A'));
      await before;
      expect(released, isTrue);

      final after = group.arrive('B', step('A', phase: 'after'));
      await group.arrive('A', step('A')); // Previously released phase.
      await group.arrive('A', step('A', phase: 'after'));
      await after;
      expect(group.error, isNull);
    },
  );

  test(
    'different device steps release both participants with an error',
    () async {
      await Future.wait([
        group.arrive('A', step('A')),
        group.arrive('B', step('B')),
      ]);
      expect(group.error, contains('diverged'));
    },
  );

  test('an unknown target fails with the available names', () async {
    await group.arrive('A', step('C'));
    expect(group.error, contains('Available: A, B'));
  });

  test('a test ending early releases its peer', () async {
    final waiting = group.arrive('A', step('B'));
    group.finished('B');
    await waiting;
    expect(group.error, contains('B exited'));
  });

  test('a native success cannot skip a step on the other device', () async {
    final complete = group.completeTest('B', 'ExampleTest#messages');
    await group.arrive('A', step('A'));
    await complete;
    expect(group.error, contains('diverged'));
  });

  test('bounds a missing participant wait and identifies the device', () async {
    final timed = MultiDeviceCoordinator(
      {'A', 'B'},
      log: (_) {},
      timeout: const Duration(milliseconds: 20),
    );
    addTearDown(timed.close);
    await timed.arrive('A', step('A'));
    expect(timed.error, contains('Timed out waiting for B'));
  });

  test(
    'reports a device-local assertion and releases the waiting peer',
    () async {
      final waiting = group.arrive('A', step('B', phase: 'after'));
      final endpoint = await serve((request) async {
        request.response.write(
          jsonEncode({
            'test': 'messages',
            'index': 0,
            'error': 'message missing',
          }),
        );
      });
      final stop = Completer<void>();
      await group.drive('B', endpoint, 'test-token', stop.future);
      stop.complete();
      await waiting;
      expect(group.error, 'B failed in messages (step 0): message missing');
    },
  );

  test(
    'drives both local services and grants each action only to its owner',
    () async {
      final steps = [
        step('A'),
        step('A', phase: 'after'),
        step('B', index: 1),
        step('B', index: 1, phase: 'after'),
        step('', index: 2, phase: 'finish'),
      ];
      final stop = Completer<void>();
      addTearDown(stop.complete);
      final actions = <String>[];
      await Future.wait(
        ['A', 'B'].map((name) async {
          var position = 0;
          final endpoint = await serve((request) async {
            final current = steps[position];
            if (request.method == 'GET') {
              request.response.write(
                jsonEncode({
                  'test': current.test,
                  'index': current.index,
                  'device': current.device,
                  'action': current.action,
                  'phase': current.phase,
                }),
              );
            } else {
              expect(request.method, 'POST');
              final ack =
                  jsonDecode(await utf8.decoder.bind(request).join())
                      as Map<String, dynamic>;
              expect(ack['id'], '${current.index}:${current.phase}');
              expect(ack['execute'], name == current.device);
              if (current.phase == 'before' && ack['execute'] == true) {
                actions.add(name);
              }
              position++;
            }
          });
          await group.drive(name, endpoint, 'test-token', stop.future);
          expect(position, steps.length);
        }),
      );
      expect(actions, ['A', 'B']);
      expect(group.error, isNull);
    },
  );
}
