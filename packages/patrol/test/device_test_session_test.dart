import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/src/device_test_session.dart';
import 'package:shelf/shelf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pl.leancode.patrol/main');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final endpoint = Uri.parse('http://localhost/multiDeviceStep');

  Future<Response> request(
    String method, {
    String token = 'run',
    Object? body,
  }) => DeviceTestSession.handle(
    Request(
      method,
      endpoint,
      headers: {'authorization': token},
      body: body == null ? null : jsonEncode(body),
    ),
  );

  Future<Response> ack(String id, {required bool execute}) =>
      request('POST', body: {'id': id, 'execute': execute});

  Future<Map<String, Object?>> currentStep() async =>
      jsonDecode(await (await request('GET')).readAsString())
          as Map<String, Object?>;

  late DeviceTestSession session;
  setUp(() {
    session = DeviceTestSession('messages');
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getMultiDeviceToken');
      return 'run';
    });
  });
  tearDown(() {
    session.close();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'runs the local action once, only after the matching acknowledgment',
    () async {
      var taps = 0;
      final complete = session.step('A', 'tap', () => taps++);
      await Future<void>.delayed(Duration.zero);
      expect((await request('GET', token: 'another-run')).statusCode, 204);
      expect(await currentStep(), {
        'test': 'messages',
        'index': 0,
        'device': 'A',
        'action': 'tap',
        'phase': 'before',
      });
      expect((await ack('1:before', execute: true)).statusCode, 409);
      expect(taps, 0);
      expect((await ack('0:before', execute: true)).statusCode, 200);
      expect((await ack('0:before', execute: true)).statusCode, 200);
      expect(taps, 1);
      expect((await ack('0:after', execute: false)).statusCode, 200);
      await complete;

      final finish = session.finish();
      expect((await currentStep())['phase'], 'finish');
      await ack('1:finish', execute: false);
      await finish;
      session.close();
      expect((await request('GET')).statusCode, 204);
    },
  );

  test(
    'a peer waits through both phases and skips the other device action',
    () async {
      var taps = 0;
      final complete = session.step('A', 'tap', () => taps++);
      await Future<void>.delayed(Duration.zero);
      await ack('0:before', execute: false);
      expect((await currentStep())['phase'], 'after');
      await ack('0:after', execute: false);
      await complete;
      expect(taps, 0);
    },
  );

  test(
    'explains how to launch a scoped test when run on a single device',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      await expectLater(
        session.step('A', 'tap', () {}),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('--devices'),
          ),
        ),
      );
    },
  );
}
