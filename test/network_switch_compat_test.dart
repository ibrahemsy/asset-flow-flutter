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

    test('returns an empty list for missing or malformed mappings', () {
      expect(readSwitchPortMappings({}), isEmpty);
      expect(readSwitchPortMappings({'portMappings': 'invalid'}), isEmpty);
    });
  });
}
