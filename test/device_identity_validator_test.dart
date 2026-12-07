import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/device_identity_validator.dart';

void main() {
  group('Device identity validation', () {
    final existing = [
      {
        'id': 'device-1',
        'serialNumber': 'SN-100',
        'barcode': 'BC-100',
        'assetNumber': 'ASSET-100',
      },
    ];

    test('rejects duplicate serial numbers regardless of case and whitespace', () {
      expect(
        () => validateDeviceIdentity(
          {'id': 'device-2', 'serialNumber': ' sn-100 '},
          existing,
        ),
        throwsArgumentError,
      );
    });

    test('rejects duplicate barcodes', () {
      expect(
        () => validateDeviceIdentity(
          {'id': 'device-2', 'barcode': 'BC-100'},
          existing,
        ),
        throwsArgumentError,
      );
    });

    test('rejects duplicate asset numbers', () {
      expect(
        () => validateDeviceIdentity(
          {'id': 'device-2', 'assetNumber': 'ASSET-100'},
          existing,
        ),
        throwsArgumentError,
      );
    });

    test('allows updating the same device record', () {
      expect(
        () => validateDeviceIdentity(
          {
            'id': 'device-1',
            'serialNumber': 'SN-100',
            'barcode': 'BC-100',
            'assetNumber': 'ASSET-100',
          },
          existing,
        ),
        returnsNormally,
      );
    });

    test('ignores empty optional identifiers', () {
      expect(
        () => validateDeviceIdentity(
          {'id': 'device-2', 'serialNumber': '', 'barcode': null, 'assetNumber': '  '},
          existing,
        ),
        returnsNormally,
      );
    });

    test('allows distinct inventory identities', () {
      expect(
        () => validateDeviceIdentity(
          {
            'id': 'device-2',
            'serialNumber': 'SN-200',
            'barcode': 'BC-200',
            'assetNumber': 'ASSET-200',
          },
          existing,
        ),
        returnsNormally,
      );
    });

    test('rejects duplicate barcodes regardless of case and whitespace', () {
      expect(
        () => validateDeviceIdentity(
          {'id': 'device-2', 'barcode': ' bc-100 '},
          existing,
        ),
        throwsArgumentError,
      );
    });

    test('rejects duplicate asset numbers regardless of case and whitespace', () {
      expect(
        () => validateDeviceIdentity(
          {'id': 'device-2', 'assetNumber': ' asset-100 '},
          existing,
        ),
        throwsArgumentError,
      );
    });

    test('does not reject an identity that belongs to the same record ID', () {
      expect(
        () => validateDeviceIdentity(
          {'id': ' device-1 ', 'serialNumber': 'SN-100'},
          existing,
        ),
        returnsNormally,
      );
    });
  });
}
