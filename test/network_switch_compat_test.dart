import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/network_switch_compat.dart';

void main() {
  group('readSwitchPortMappings', () {
    test('reads current camelCase mappings without changing their values', () {
      final result = readSwitchPortMappings({
        'portMappings': [
          {'portNumber': '3', 'pointNumber': 'A3', 'deviceId': 'device-1', 'connectionType': 'external'},
        ],
      });
      expect(result, hasLength(1));
      expect(result.single['portNumber'], '3');
      expect(result.single['deviceId'], 'device-1');
      expect(result.single['connectionType'], 'external');
    });

    test('normalizes legacy snake_case switch and port mappings', () {
      final result = readSwitchPortMappings({
        'port_mappings': [
          {
            'port_number': '8',
            'point_number': 'P-8',
            'office_location': 'الطابق الثاني',
            'connected_device': 'حاسوب قديم',
            'connection_type': 'internal',
            'device_id': 'device-8',
          },
        ],
      });
      expect(result, hasLength(1));
      expect(result.single['portNumber'], '8');
      expect(result.single['pointNumber'], 'P-8');
      expect(result.single['officeLocation'], 'الطابق الثاني');
      expect(result.single['connectedDevice'], 'حاسوب قديم');
      expect(result.single['connectionType'], 'internal');
      expect(result.single['deviceId'], 'device-8');
    });

    test('prefers populated camelCase values when both aliases exist', () {
      final result = readSwitchPortMappings({
        'portMappings': [
          {'portNumber': '5', 'port_number': '2', 'deviceId': 'new-id', 'device_id': 'old-id'},
        ],
      });
      expect(result.single['portNumber'], '5');
      expect(result.single['deviceId'], 'new-id');
    });


    test('uses populated legacy mapping list when current alias is empty', () {
      final result = readSwitchPortMappings({
        'portMappings': <dynamic>[],
        'port_mappings': [
          {'port_number': '6', 'device_id': 'legacy-device'},
        ],
      });
      expect(result, hasLength(1));
      expect(result.single['portNumber'], '6');
      expect(result.single['deviceId'], 'legacy-device');
    });

    test('falls back to populated legacy field when current alias is blank', () {
      final result = readSwitchPortMappings({
        'portMappings': [
          {
            'portNumber': '',
            'deviceId': null,
            'connectionType': ' ',
            'port_number': '9',
            'device_id': 'legacy-9',
            'connection_type': 'external',
          },
        ],
      });
      expect(result.single['portNumber'], '9');
      expect(result.single['deviceId'], 'legacy-9');
      expect(result.single['connectionType'], 'external');
    });

    test('keeps current populated values when legacy aliases are also populated', () {
      final result = readSwitchPortMappings({
        'portMappings': [
          {'portNumber': '4', 'port_number': '7', 'deviceId': 'current', 'device_id': 'legacy'},
        ],
      });
      expect(result.single['portNumber'], '4');
      expect(result.single['deviceId'], 'current');
    });

    test('returns an empty list for missing or malformed mappings', () {
      expect(readSwitchPortMappings({}), isEmpty);
      expect(readSwitchPortMappings({'portMappings': 'invalid'}), isEmpty);
    });
  });
}
