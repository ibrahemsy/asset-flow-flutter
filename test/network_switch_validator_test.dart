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

    test('rejects assigning a device already connected to another switch', () {
      expect(
        () => validateDeviceAssignmentsAcrossSwitches(
          {
            'id': 'switch-new',
            'portMappings': [
              {'portNumber': '1', 'deviceId': 'pc-already-linked'},
            ],
          },
          existingSwitches: [
            {
              'id': 'switch-existing',
              'portMappings': [
                {'portNumber': '8', 'deviceId': 'pc-already-linked'},
              ],
            },
          ],
        ),
        throwsArgumentError,
      );
    });

    test('allows retaining a device while updating its current switch', () {
      expect(
        () => validateDeviceAssignmentsAcrossSwitches(
          {
            'id': 'switch-existing',
            'portMappings': [
              {'portNumber': '9', 'deviceId': 'pc-1'},
            ],
          },
          existingSwitches: [
            {
              'id': 'switch-existing',
              'portMappings': [
                {'portNumber': '8', 'deviceId': 'pc-1'},
              ],
            },
          ],
        ),
        returnsNormally,
      );
    });

    test('detects cross-switch duplicates in legacy snake_case mappings', () {
      expect(
        () => validateDeviceAssignmentsAcrossSwitches(
          {
            'id': 'switch-new',
            'port_mappings': [
              {'port_number': '1', 'device_id': 'pc-legacy'},
            ],
          },
          existingSwitches: [
            {
              'id': 'switch-legacy',
              'port_mappings': [
                {'port_number': '4', 'device_id': 'pc-legacy'},
              ],
            },
          ],
        ),
        throwsArgumentError,
      );
    });


    test('validates populated legacy mappings when the current alias is empty', () {
      expect(
        () => validateNetworkSwitch({
          'portsCount': 8,
          'portMappings': <dynamic>[],
          'port_mappings': [
            {'port_number': '2', 'device_id': 'pc-1'},
            {'port_number': '2', 'device_id': 'pc-2'},
          ],
        }),
        throwsArgumentError,
      );
    });

    test('checks legacy references when the current mapping alias is empty', () {
      expect(
        () => validateSwitchDeviceReferences(
          {
            'portMappings': <dynamic>[],
            'port_mappings': [
              {'port_number': '1', 'device_id': 'missing-device'},
            ],
          },
          knownDeviceIds: {'known-device'},
        ),
        throwsArgumentError,
      );
    });

    test('detects cross-switch duplicates when either current alias is empty', () {
      expect(
        () => validateDeviceAssignmentsAcrossSwitches(
          {
            'id': 'switch-new',
            'portMappings': <dynamic>[],
            'port_mappings': [
              {'port_number': '1', 'device_id': 'pc-shared'},
            ],
          },
          existingSwitches: [
            {
              'id': 'switch-old',
              'portMappings': <dynamic>[],
              'port_mappings': [
                {'port_number': '4', 'device_id': 'pc-shared'},
              ],
            },
          ],
        ),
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

    test('validates legacy snake_case switch fields and rejects duplicate ports', () {
      expect(
        () => validateNetworkSwitch(
          {
            'id': 'legacy-switch',
            'switch_number': 'SW-LEGACY',
            'ports_count': 8,
            'port_mappings': [
              {'port_number': '3', 'device_id': 'pc-1'},
              {'port_number': '3', 'device_id': 'pc-2'},
            ],
          },
        ),
        throwsArgumentError,
      );
    });

    test('rejects legacy snake_case references to missing inventory devices', () {
      expect(
        () => validateSwitchDeviceReferences(
          {
            'port_mappings': [
              {'port_number': '1', 'device_id': 'missing-device'},
            ],
          },
          knownDeviceIds: {'known-device'},
        ),
        throwsArgumentError,
      );
    });

    test('detects a deleted device when one alias is empty and the other is populated', () {
      final updated = detachDeviceFromSwitchMappings(
        {
          'portMappings': [
            {
              'portNumber': '5',
              'deviceId': '',
              'device_id': 'pc-legacy',
              'connectedDevice': '',
              'connected_device': 'Historical workstation',
            },
          ],
        },
        deviceId: 'pc-legacy',
        fallbackName: 'Office PC',
      );

      final mapping = (updated['portMappings'] as List).single;
      expect(mapping['deviceId'], isEmpty);
      expect(mapping['device_id'], isEmpty);
      expect(mapping['connected_device'], 'Historical workstation');
    });

    test('updates both mapping aliases when a legacy record contains both', () {
      final updated = detachDeviceFromSwitchMappings(
        {
          'portMappings': [
            {'portNumber': '2', 'deviceId': 'pc-1', 'connectedDevice': ''},
          ],
          'port_mappings': [
            {'port_number': '2', 'device_id': 'pc-1', 'connected_device': ''},
          ],
        },
        deviceId: 'pc-1',
        fallbackName: 'Office PC',
      );

      final camel = updated['portMappings'] as List;
      final snake = updated['port_mappings'] as List;
      expect(camel.single['deviceId'], isEmpty);
      expect(camel.single['connectedDevice'], 'Office PC');
      expect(snake.single['device_id'], isEmpty);
      expect(snake.single['connected_device'], 'Office PC');
    });
    
    test('rejects equivalent numeric ports written with leading zeroes', () {
      expect(
        () => validateNetworkSwitch({
          'portsCount': 8,
          'portMappings': [
            {'portNumber': '01', 'deviceId': 'pc-1'},
            {'portNumber': '1', 'deviceId': 'pc-2'},
          ],
        }),
        throwsArgumentError,
      );
    });

    test('rejects non-numeric, zero and negative assigned port numbers', () {
      for (final invalidPort in ['LAN-1', '0', '-1']) {
        expect(
          () => validateNetworkSwitch({
            'portsCount': 8,
            'portMappings': [
              {'portNumber': invalidPort, 'deviceId': 'pc-1'},
            ],
          }),
          throwsArgumentError,
          reason: 'Port $invalidPort must not be accepted',
        );
      }
    });

    test('rejects non-map port mapping entries instead of silently accepting them', () {
      expect(
        () => validateNetworkSwitch({
          'portsCount': 8,
          'portMappings': ['invalid-entry'],
        }),
        throwsArgumentError,
      );
    });

    test('trims switch identifiers before checking duplicate numbers', () {
      expect(
        () => validateNetworkSwitch(
          {'id': 'switch-new', 'switchNumber': ' SW-01 ', 'portsCount': 8},
          existing: [
            {'id': 'switch-old', 'switchNumber': 'sw-01', 'portsCount': 8},
          ],
        ),
        throwsArgumentError,
      );
    });

  });
}
