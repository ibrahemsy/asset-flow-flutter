import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/network_switch_validator.dart';
import 'package:asset_flow_flutter/utils/device_switch_link_cleanup.dart';

void main() {
  group('Network switch port validation', () {
    test('rejects duplicate switch numbers regardless of letter case', () {
      expect(
        () => validateNetworkSwitch(
          {'id': 'switch-2', 'switchNumber': 'SW-01', 'portsCount': 8},
          existing: [
            {'id': 'switch-1', 'switchNumber': 'sw-01', 'portsCount': 8},
          ],
        ),
        throwsArgumentError,
      );
    });

    test('allows updating the same switch number on its own record', () {
      expect(
        () => validateNetworkSwitch(
          {'id': 'switch-1', 'switchNumber': 'SW-01', 'portsCount': 8},
          existing: [
            {'id': 'switch-1', 'switchNumber': 'sw-01', 'portsCount': 8},
          ],
        ),
        returnsNormally,
      );
    });

    test('detaches a deleted device but preserves its port and label', () {
      final updated = detachDeviceFromSwitchMappings(
        {
          'id': 'sw-1',
          'portMappings': [
            {'portNumber': '3', 'deviceId': 'pc-1', 'connectedDevice': ''},
            {'portNumber': '4', 'deviceId': 'pc-2', 'connectedDevice': 'Printer'},
          ],
        },
        deviceId: 'pc-1',
        fallbackName: 'Office PC',
      );

      final mappings = updated['portMappings'] as List;
      expect(mappings[0]['portNumber'], '3');
      expect(mappings[0]['deviceId'], isEmpty);
      expect(mappings[0]['connectedDevice'], 'Office PC');
      expect(mappings[1]['deviceId'], 'pc-2');
      expect(mappings[1]['connectedDevice'], 'Printer');
    });

    test('detaches deleted devices in legacy snake_case switch records', () {
      final updated = detachDeviceFromSwitchMappings(
        {
          'id': 'sw-legacy',
          'port_mappings': [
            {
              'port_number': '7',
              'device_id': 'pc-legacy',
              'connected_device': '',
            },
            {
              'port_number': '8',
              'device_id': 'pc-other',
              'connected_device': 'Printer',
            },
          ],
        },
        deviceId: 'pc-legacy',
        fallbackName: 'Legacy Office PC',
      );

      expect(updated.containsKey('portMappings'), isFalse);
      final mappings = updated['port_mappings'] as List;
      expect(mappings[0]['port_number'], '7');
      expect(mappings[0]['device_id'], isEmpty);
      expect(mappings[0]['connected_device'], 'Legacy Office PC');
      expect(mappings[1]['device_id'], 'pc-other');
      expect(mappings[1]['connected_device'], 'Printer');
    });

    test('accepts valid unique port assignments', () {
      expect(
        () => validateNetworkSwitch({
          'portsCount': 24,
          'portMappings': [
            {'portNumber': '1', 'deviceId': 'pc-1'},
            {'portNumber': '24', 'deviceId': 'pc-2'},
          ],
        }),
        returnsNormally,
      );
    });

    test('allows devices to be registered before a port is assigned', () {
      expect(
        () => validateNetworkSwitch({
          'portsCount': 8,
          'portMappings': [
            {'portNumber': '', 'deviceId': 'pc-1'},
            {'portNumber': '', 'deviceId': 'pc-2'},
          ],
        }),
        returnsNormally,
      );
    });

    test('rejects more port mappings than the physical switch capacity even when ports are unassigned', () {
      expect(
        () => validateNetworkSwitch({
          'portsCount': 8,
          'portMappings': List.generate(
            9,
            (index) => {'portNumber': '', 'deviceId': 'pc-$index'},
          ),
        }),
        throwsArgumentError,
      );
    });

    test('rejects duplicate port numbers', () {
      expect(
        () => validateNetworkSwitch({
          'portsCount': 24,
          'portMappings': [
            {'portNumber': '4', 'deviceId': 'pc-1'},
            {'portNumber': '4', 'deviceId': 'pc-2'},
          ],
        }),
        throwsArgumentError,
      );
    });

    test('rejects port numbers beyond switch capacity', () {
      expect(
        () => validateNetworkSwitch({
          'portsCount': 8,
          'portMappings': [{'portNumber': '9', 'deviceId': 'pc-1'}],
        }),
        throwsArgumentError,
      );
    });

    test('rejects assigning one device to multiple ports', () {
      expect(
        () => validateNetworkSwitch({
          'portsCount': 24,
          'portMappings': [
            {'portNumber': '1', 'deviceId': 'pc-1'},
            {'portNumber': '2', 'deviceId': 'pc-1'},
          ],
        }),
        throwsArgumentError,
      );
    });

    test('rejects malformed switch capacity and mapping structures', () {
      expect(() => validateNetworkSwitch({'portsCount': 0}), throwsArgumentError);
      expect(
        () => validateNetworkSwitch({
          'portsCount': 8,
          'portMappings': 'not-a-list',
        }),
        throwsArgumentError,
      );
    });

    test('rejects switch ports linked to missing inventory devices', () {
      expect(
        () => validateSwitchDeviceReferences(
          {
            'portMappings': [
              {'portNumber': '1', 'deviceId': 'missing-device'},
            ],
          },
          knownDeviceIds: {'known-device'},
        ),
        throwsArgumentError,
      );
    });

    test('allows unassigned ports and valid inventory device references', () {
      expect(
        () => validateSwitchDeviceReferences(
          {
            'portMappings': [
              {'portNumber': '1', 'deviceId': 'known-device'},
              {'portNumber': '', 'deviceId': ''},
            ],
          },
          knownDeviceIds: {'known-device'},
        ),
        returnsNormally,
      );
    });
  });
}
