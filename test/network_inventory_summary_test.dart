import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/network_inventory_summary.dart';

void main() {
  group('Network inventory summary', () {
    test('aggregates switches, capacities, assigned ports and directory counts', () {
      final summary = NetworkInventorySummary.from(
        switches: [
          {
            'portsCount': 24,
            'portMappings': [
              {'portNumber': 1, 'deviceId': 'device-1'},
              {'portNumber': 2, 'deviceId': 'device-2'},
              {'portNumber': 3, 'deviceId': ''},
            ],
          },
          {
            'ports_count': '8',
            'port_mappings': [
              {'port_number': 1, 'device_id': 'device-3'},
            ],
          },
        ],
        networkCount: 4,
        phoneCount: 17,
      );

      expect(summary.switchCount, 2);
      expect(summary.networkCount, 4);
      expect(summary.phoneCount, 17);
      expect(summary.totalPorts, 32);
      expect(summary.assignedPorts, 3);
      expect(summary.availablePorts, 29);
    });

    test('supports legacy mappings when current mappings are empty', () {
      final summary = NetworkInventorySummary.from(
        switches: [
          {
            'portsCount': 12,
            'portMappings': <dynamic>[],
            'port_mappings': [
              {'device_id': 'device-legacy'},
            ],
          },
        ],
        networkCount: 1,
        phoneCount: 0,
      );

      expect(summary.assignedPorts, 1);
      expect(summary.availablePorts, 11);
    });

    test('ignores malformed port counts and non-map mappings safely', () {
      final summary = NetworkInventorySummary.from(
        switches: [
          {
            'portsCount': 'unknown',
            'portMappings': ['invalid', null, {'deviceId': '  '}],
          },
        ],
        networkCount: 0,
        phoneCount: 0,
      );

      expect(summary.totalPorts, 0);
      expect(summary.assignedPorts, 0);
      expect(summary.availablePorts, 0);
    });

    test('never reports negative available capacity', () {
      final summary = NetworkInventorySummary.from(
        switches: [
          {
            'portsCount': 2,
            'portMappings': [
              {'deviceId': 'device-1'},
              {'deviceId': 'device-2'},
              {'deviceId': 'device-3'},
            ],
          },
        ],
        networkCount: 0,
        phoneCount: 0,
      );

      expect(summary.assignedPorts, 3);
      expect(summary.availablePorts, 0);
    });
  });
}
