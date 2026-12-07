import 'package:dispose_scope/dispose_scope.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:test/test.dart';

import '../src/fixtures.dart';
import '../src/mocks.dart';

void main() {
  late DeviceFinder deviceFinder;

  setUp(() {
    final processManager = MockProcessManager();
    final disposeScope = DisposeScope();
    final logger = MockLogger();
    deviceFinder = DeviceFinder(
      processManager: processManager,
      parentDisposeScope: disposeScope,
      logger: logger,
    );
  });

  group('named test devices', () {
    const flutter = FlutterCommand('flutter');
    const second = Device(
      name: 'other',
      id: 'emulator-5556',
      targetPlatform: TargetPlatform.android,
      real: false,
    );

    test(
      'maps aliases even when discovery returns the devices in a different order',
      () async {
        final finder = MockDeviceFinder();
        when(
          () => finder.find(any(), flutterCommand: flutter),
        ).thenAnswer((_) async => [second, androidDevice]);
        final devices = await finder.findForTest([
          'A=$androidDeviceId',
          'B=${second.id}',
        ], flutterCommand: flutter);
        expect(devices, {'A': androidDevice, 'B': second});
      },
    );

    test('rejects two aliases for the same physical device', () async {
      final finder = MockDeviceFinder();
      when(
        () => finder.find(any(), flutterCommand: flutter),
      ).thenAnswer((_) async => [androidDevice]);
      await expectLater(
        finder.findForTest([
          'A=$androidDeviceId',
          'B=$androidDeviceName',
        ], flutterCommand: flutter),
        throwsA(isA<ToolExit>()),
      );
    });
  });

  group('findDevicesToUse()', () {
    test('throws when no devices are attached', () {
      expect(
        () =>
            deviceFinder.findDevicesToUse(attachedDevices: [], wantDevices: []),
        throwsA(
          isA<ToolExit>().having(
            (err) => err.message,
            'message',
            'No devices attached',
          ),
        ),
      );
    });

    test(
      'returns the first device when 1 device is attached and no devices are '
      'wanted',
      () {
        final devicesToUse = deviceFinder.findDevicesToUse(
          attachedDevices: [androidDevice],
          wantDevices: [],
        );

        expect(devicesToUse, [androidDevice]);
      },
    );

    test(
      'returns the device when 1 device is attached and it is also wanted',
      () {
        final devicesToUse = deviceFinder.findDevicesToUse(
          attachedDevices: [androidDevice],
          wantDevices: [androidDeviceId],
        );

        expect(devicesToUse, [androidDevice]);
      },
    );

    test('throws when the wanted device is not attached', () {
      expect(
        () => deviceFinder.findDevicesToUse(
          attachedDevices: [androidDevice],
          wantDevices: [iosDeviceName],
        ),
        throwsA(
          isA<ToolExit>().having(
            (err) => err.message,
            'message',
            'Device $iosDeviceName is not attached',
          ),
        ),
      );
    });

    test('returns the wanted device from the pool of attached devices', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [androidDeviceId],
      );

      expect(devicesToUse, [androidDevice]);
    });

    test('returns the wanted devices from the pool of attached devices', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [androidDeviceId, iosDeviceName],
      );

      expect(devicesToUse, [androidDevice, iosDevice]);
    });

    test("throws when 'all' is not the only wanted device", () {
      expect(
        () => deviceFinder.findDevicesToUse(
          attachedDevices: [androidDevice, iosDevice],
          wantDevices: ['all', iosDeviceName],
        ),
        throwsA(
          isA<ToolExit>().having(
            (err) => err.message,
            'description',
            "No other devices can be specified when using 'all'",
          ),
        ),
      );
    });

    test('finds Android device by its id', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [androidDeviceId],
      );

      expect(devicesToUse, [androidDevice]);
    });

    test('finds Android device by its name', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [androidDeviceName],
      );

      expect(devicesToUse, [androidDevice]);
    });

    test('finds iOS device by its id', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [iosDeviceId],
      );

      expect(devicesToUse, [iosDevice]);
    });

    test('finds iOS device by its name', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [iosDeviceName],
      );

      expect(devicesToUse, [iosDevice]);
    });
  });

  group('Device.bundledForTest()', () {
    test('returns a synthetic web device for chrome', () {
      final device = Device.bundledForTest('chrome');

      expect(
        device,
        isA<Device>()
            .having((d) => d.name, 'name', 'Chrome')
            .having((d) => d.id, 'id', 'chrome')
            .having(
              (d) => d.targetPlatform,
              'targetPlatform',
              TargetPlatform.web,
            )
            .having((d) => d.real, 'real', true),
      );
    });

    test('is case-insensitive and trims whitespace', () {
      expect(Device.bundledForTest(' Chrome '), isNotNull);
    });

    test('returns null for a device that is not bundled', () {
      expect(Device.bundledForTest('emulator-5554'), isNull);
    });
  });
}
