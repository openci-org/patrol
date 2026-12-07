import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

typedef DeviceStep = ({
  String test,
  int index,
  String device,
  String action,
  String phase,
});

/// Synchronizes device-local Flutter actions. Only the step identity and its
/// outcome cross this socket; finders and callbacks stay in the app process.
class MultiDeviceCoordinator {
  MultiDeviceCoordinator(
    this.names, {
    required void Function(String) log,
    Duration timeout = const Duration(minutes: 5),
  }) : _log = log,
       _timeout = timeout;

  final Set<String> names;
  final void Function(String) _log;
  final Duration _timeout;
  final _aborted = Completer<String>();
  final _finished = <String>{};
  final _arrivals = <String>{};
  DeviceStep? _step;
  DeviceStep? _lastReleased;
  Completer<void>? _release;
  Timer? _timer;
  String? _error;

  Future<String> get aborted => _aborted.future;
  String? get error => _error;

  /// Long-polls the app's existing loopback service through adb forward. A
  /// fresh instrumentation token separates consecutive native test processes.
  Future<void> drive(
    String role,
    Uri endpoint,
    String token,
    Future<void> stop,
  ) async {
    final client = http.Client();
    final headers = {'authorization': token};
    var stopped = false;
    unawaited(
      stop.then((_) {
        stopped = true;
        client.close();
      }),
    );
    final idle = Stopwatch()..start();
    try {
      while (!stopped && error == null) {
        if (idle.elapsed > _timeout) {
          abort('Timed out waiting for $role to publish its next device step.');
          return;
        }
        http.Response? result;
        try {
          result = await client
              .get(endpoint, headers: headers)
              .timeout(const Duration(seconds: 5));
        } on http.ClientException {
          // Instrumentation has started but the Flutter app service may not be listening yet.
        } on TimeoutException {
          // A process restart can leave an in-flight request unanswered.
        }
        if (stopped) {
          return;
        }
        if (result == null || result.statusCode == 204) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          continue;
        }
        if (result.statusCode != 200) {
          throw StateError(
            'PatrolAppService returned HTTP ${result.statusCode} from $endpoint. '
            'Use the same multi-device fork for patrol and patrol_cli.',
          );
        }
        final message = jsonDecode(result.body);
        if (message case {
          'test': final String test,
          'index': final int index,
          'error': final String reason,
        }) {
          abort('$role failed in $test (step $index): $reason');
          return;
        }
        if (message case {
          'test': final String test,
          'index': final int index,
          'device': final String device,
          'action': final String action,
          'phase': final String phase,
        }) {
          final step = (
            test: test,
            index: index,
            device: device,
            action: action,
            phase: phase,
          );
          await Future.any([arrive(role, step), stop]);
          if (stopped || error != null) {
            return;
          }
          final ack = jsonEncode({
            'id': '$index:$phase',
            'execute': role == device,
          });
          // If a reply is lost, GET returns either the same pending phase or
          // its successor. The app consumes each acknowledgment only once.
          http.Response response;
          try {
            response = await client
                .post(endpoint, headers: headers, body: ack)
                .timeout(const Duration(seconds: 5));
          } on http.ClientException {
            continue;
          } on TimeoutException {
            continue;
          }
          if (response.statusCode != 200) {
            throw StateError(
              'Device did not acknowledge $step (HTTP ${response.statusCode}).',
            );
          }
          if (phase == 'finish') {
            return;
          }
          idle.reset();
        } else {
          throw StateError('Invalid device step from $role');
        }
      }
    } on Object catch (e) {
      if (!stopped) {
        abort('$role: $e');
      }
    } finally {
      client.close();
    }
  }

  void finished(String name) {
    _finished.add(name);
    if (_step != null) {
      abort('$name exited while waiting for $_step');
    }
  }

  // Wait for native teardown and Flutter's end-of-test assertions on every
  // device before launching another case, including for unscoped tests.
  Future<void> completeTest(String role, String selector) => arrive(role, (
    test: selector,
    index: -1,
    device: '',
    action: '',
    phase: 'nativeFinished',
  ));

  void abort(String reason) {
    if (_error != null) {
      return;
    }
    _error = reason;
    _aborted.complete(reason);
    _releaseRound();
  }

  void _releaseRound() {
    _timer?.cancel();
    _release?.complete();
    _release = null;
    _step = null;
    _arrivals.clear();
  }

  Future<void> arrive(String role, DeviceStep step) async {
    if (_error != null) {
      return;
    }
    // ADB can drop a response after the barrier released. Repeating the same
    // arrival must return the same permission even if a peer already advanced.
    if (step == _lastReleased) {
      return;
    }
    if (_finished.isNotEmpty) {
      abort('$role reached $step after ${_finished.join(', ')} exited');
      return;
    }
    if (step.phase != 'finish' &&
        step.phase != 'nativeFinished' &&
        !names.contains(step.device)) {
      abort(
        'Unknown device "${step.device}" in ${step.test}. Available: ${names.join(', ')}',
      );
      return;
    }
    if (_step == null) {
      _step = step;
      _release = Completer<void>();
      _timer = Timer(_timeout, () {
        final missing = names.where((name) => !_arrivals.contains(name));
        abort('Timed out waiting for ${missing.join(', ')} at $step');
      });
    }
    if (_step != step) {
      abort('Device steps diverged: $role reported $step, expected $_step');
      return;
    }
    _arrivals.add(role);
    final released = _release!.future;
    if (_arrivals.length == names.length) {
      if (step.phase == 'before') {
        _log('[${step.device}] ${step.test}: ${step.action}');
      }
      _lastReleased = step;
      _releaseRound();
    }
    await released;
  }

  void close() => _releaseRound();
}
