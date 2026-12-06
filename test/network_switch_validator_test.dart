import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/network_switch_validator.dart';

void main() {
  group('Network switch port validation', () {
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
  });
}
