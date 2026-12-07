import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/network_switch_port_payload.dart';

void main() {
  group('Supabase network switch port payload', () {
    test('allows multiple registered devices before physical port assignment', () {
      final rows = buildNetworkSwitchPortPayload(
        switchId: 'switch-1',
        portsCount: 24,
        mappings: [
          {'deviceId': 'pc-1', 'connectedDevice': 'Office PC'},
          {'deviceId': 'printer-1', 'connectedDevice': 'Printer'},
        ],
      );

      expect(rows, hasLength(2));
      expect(rows[0]['port_number'], isNull);
      expect(rows[1]['port_number'], isNull);
      expect(rows[0]['device_id'], 'pc-1');
      expect(rows[1]['device_id'], 'printer-1');
      expect(rows[0]['id'], isNot(rows[1]['id']));
    });

    test('preserves an unassigned port when another port is numbered', () {
      final rows = buildNetworkSwitchPortPayload(
        switchId: 'switch-1',
        portsCount: 8,
        mappings: [
          {'id': 'port-pending', 'deviceId': 'pc-1', 'portNumber': ''},
          {'id': 'port-assigned', 'deviceId': 'pc-2', 'portNumber': '4'},
        ],
      );

      expect(rows[0]['id'], 'port-pending');
      expect(rows[0]['port_number'], isNull);
      expect(rows[1]['port_number'], 4);
    });

    test('rejects duplicate assigned port numbers', () {
      expect(
        () => buildNetworkSwitchPortPayload(
          switchId: 'switch-1',
          portsCount: 8,
          mappings: [
            {'portNumber': '3'},
            {'portNumber': '3'},
          ],
        ),
        throwsArgumentError,
      );
    });

    test('allows multiple unassigned ports but rejects duplicate device links', () {
      expect(
        () => buildNetworkSwitchPortPayload(
          switchId: 'switch-1',
          portsCount: 8,
          mappings: [
            {'portNumber': '', 'deviceId': 'pc-1'},
            {'portNumber': '', 'deviceId': 'pc-1'},
          ],
        ),
        throwsArgumentError,
      );
    });

    test('rejects a port number outside the physical capacity', () {
      expect(
        () => buildNetworkSwitchPortPayload(
          switchId: 'switch-1',
          portsCount: 8,
          mappings: [{'portNumber': '9'}],
        ),
        throwsArgumentError,
      );
    });

    test('rejects too many registered ports even when numbers are pending', () {
      expect(
        () => buildNetworkSwitchPortPayload(
          switchId: 'switch-1',
          portsCount: 1,
          mappings: [{'portNumber': ''}, {'portNumber': ''}],
        ),
        throwsArgumentError,
      );
    });

    test('rejects non-numeric assigned port numbers and malformed mappings', () {
      expect(
        () => buildNetworkSwitchPortPayload(
          switchId: 'switch-1',
          portsCount: 8,
          mappings: [{'portNumber': 'LAN-A'}],
        ),
        throwsArgumentError,
      );
      expect(
        () => buildNetworkSwitchPortPayload(
          switchId: 'switch-1',
          portsCount: 8,
          mappings: ['not-a-map'],
        ),
        throwsArgumentError,
      );
    });
  });
}
