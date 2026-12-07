import 'dart:async';

import 'package:meta/meta.dart';
import 'package:patrol/src/custom_finders/patrol_integration_tester.dart';
import 'package:patrol/src/device_test_session.dart';

/// A named participant in a coordinated Patrol test.
///
/// Each participant runs the same test body. Await device steps in the same
/// order on all participants. The selected device evaluates its own Flutter
/// finders and completes the action before any participant continues.
class PatrolDevice {
  /// Creates the handle returned by [PatrolIntegrationTester.device].
  @internal
  PatrolDevice(this._name, this._tester, this._session);

  final String _name;
  final PatrolIntegrationTester _tester;
  final DeviceTestSession _session;

  /// Taps the first visible widget matching [selector] on this device.
  Future<void> tap(Object selector, {Duration? visibleTimeout}) =>
      _session.step(
        _name,
        'tap',
        () => _tester(selector).tap(visibleTimeout: visibleTimeout),
      );

  /// Waits for [selector] in this device's Flutter widget tree.
  Future<void> waitUntilVisible(Object selector, {Duration? timeout}) =>
      _session.step(_name, 'waitUntilVisible', () async {
        await _tester(selector).waitUntilVisible(timeout: timeout);
      });

  /// Runs a local Dart action, including native automation and assertions.
  Future<void> run(FutureOr<void> Function(PatrolIntegrationTester $) action) =>
      _session.step(_name, 'run', () => action(_tester));
}
