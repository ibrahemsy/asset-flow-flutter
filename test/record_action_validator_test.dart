import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/record_action_validator.dart';

void main() {
  group('Pending record action validation', () {
    const validActions = <String, List<String>>{
      'devices': ['add_device', 'delete_device'],
      'custody_cards': ['add_custody', 'delete_custody'],
      'movements': ['add_movement', 'delete_movement'],
      'maintenance_tickets': ['add_ticket', 'delete_ticket'],
      'phone_directory': ['add_phone', 'delete_phone'],
      'telecom_networks': ['add_network', 'delete_network'],
      'network_switches': ['save_network_switch', 'delete_network_switch'],
    };

    test('accepts every action currently emitted by the database service', () {
      for (final entry in validActions.entries) {
        for (final action in entry.value) {
          expect(isSupportedRecordAction(entry.key, action), isTrue,
              reason: '${entry.key} / $action');
        }
      }
    });

    test('rejects an action assigned to a different collection', () {
      expect(isSupportedRecordAction('devices', 'delete_network'), isFalse);
      expect(isSupportedRecordAction('network_switches', 'add_device'), isFalse);
    });

    test('rejects unknown, empty, and unsupported actions', () {
      expect(isSupportedRecordAction('devices', 'delete_everything'), isFalse);
      expect(isSupportedRecordAction('unknown', 'add_device'), isFalse);
      expect(isSupportedRecordAction('devices', ''), isFalse);
    });
  });
}
