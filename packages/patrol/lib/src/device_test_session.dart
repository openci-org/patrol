import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';
import 'package:shelf/shelf.dart' as shelf;

@internal
class DeviceTestSession {
  DeviceTestSession(this.test);

  final String test;
  static const _channel = OptionalMethodChannel('pl.leancode.patrol/main');
  late final Future<String> _token = _loadToken();
  static DeviceTestSession? _active;
  var _index = 0;
  var _busy = false;
  var _reportedFailure = false;
  String? _sessionToken;
  Map<String, Object>? _pending;
  String? _lastAcknowledged;
  Completer<bool>? _permission;
  var _changed = Completer<void>();

  Future<String> _loadToken() async {
    final token = await _channel.invokeMethod<String>('getMultiDeviceToken');
    if (token == null) {
      throw StateError(
        'Run a device-scoped test with patrol test --devices '
        'deviceA=<android-id>,deviceB=<android-id>.',
      );
    }
    _sessionToken = token;
    _active = this;
    return token;
  }

  Future<void> step(
    String device,
    String action,
    FutureOr<void> Function() execute,
  ) async {
    if (_busy) {
      throw StateError('Await each device step before starting another.');
    }
    _busy = true;
    try {
      final selected = await _arrive(device, action, 'before');
      if (selected) {
        await execute();
      }
      await _arrive(device, action, 'after');
      _index++;
    } catch (error) {
      await fail(error);
      rethrow;
    } finally {
      _busy = false;
    }
  }

  Future<void> finish() async {
    if (_busy) {
      throw StateError(
        'A device step was still running when the test returned.',
      );
    }
    await _arrive('', '', 'finish');
  }

  Future<bool> _arrive(String device, String action, String phase) => _publish({
    'test': test,
    'index': _index,
    'device': device,
    'action': action,
    'phase': phase,
  });

  Future<bool> _publish(
    Map<String, Object> message, {
    Duration timeout = const Duration(minutes: 6),
  }) async {
    await _token;
    final permission = Completer<bool>();
    _permission = permission;
    _pending = message;
    _changed.complete();
    _changed = Completer<void>();
    return permission.future.timeout(timeout);
  }

  Future<void> fail(Object error) async {
    if (_reportedFailure) {
      return;
    }
    _reportedFailure = true;
    try {
      await _publish({
        'test': test,
        'index': _index,
        'error': error.toString(),
      }, timeout: const Duration(seconds: 3));
    } on Object {
      // Preserve the original Flutter failure when the CLI has already exited.
    }
  }

  void close() {
    if (identical(_active, this)) {
      _active = null;
      _pending = null;
      _changed.complete();
    }
  }

  /// Serves the current step through the existing device-local PatrolAppService.
  /// The CLI acknowledges its exact phase before the local callback can proceed.
  static Future<shelf.Response> handle(shelf.Request request) async {
    final session = _active;
    if (session == null ||
        request.headers['authorization'] != session._sessionToken) {
      return shelf.Response(204);
    }
    if (request.method == 'GET') {
      if (session._pending == null) {
        await session._changed.future.timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
      }
      final message = session._pending;
      return message == null
          ? shelf.Response(204)
          : shelf.Response.ok(jsonEncode(message));
    }
    if (request.method != 'POST') {
      return shelf.Response(405);
    }
    final ack = jsonDecode(await request.readAsString());
    if (ack case {'id': final String id, 'execute': final bool execute}) {
      if (id == session._lastAcknowledged) {
        return shelf.Response.ok('');
      }
      final current = session._pending;
      if (current != null && id == '${current['index']}:${current['phase']}') {
        session
          .._lastAcknowledged = id
          .._pending = null
          .._permission!.complete(execute);
        return shelf.Response.ok('');
      }
    }
    return shelf.Response(409, body: 'No matching pending device step.');
  }
}
