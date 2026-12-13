import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/local_device_scan.dart';

void main() {
  group('Local USB barcode row lookup', () {
    final rows = <Map<String, Object?>>[
      {'id': '1', 'name': 'Laptop A', 'barcode': 'BC-100', 'asset_number': 'AST-1', 'serial_number': 'SN-1'},
      {'id': '2', 'name': 'Screen B', 'barcode': 'BC-200', 'asset_number': 'AST-2', 'serial_number': 'SN-2'},
    ];

    test('matches barcode, asset number and serial number exactly', () {
      expect(findDeviceRowsByScannedIdentifier(rows, ' bc-100 ').single['id'], '1');
      expect(findDeviceRowsByScannedIdentifier(rows, 'AST-2').single['id'], '2');
      expect(findDeviceRowsByScannedIdentifier(rows, 'sn-1').single['id'], '1');
    });

    test('does not treat partial text as a scanned identifier', () {
      expect(findDeviceRowsByScannedIdentifier(rows, 'BC-10'), isEmpty);
      expect(findDeviceRowsByScannedIdentifier(rows, 'Laptop'), isEmpty);
    });

    test('returns all duplicates so the UI can refuse ambiguous scans', () {
      final duplicated = [
        ...rows,
        {'id': '3', 'barcode': 'BC-100'},
      ];
      expect(findDeviceRowsByScannedIdentifier(duplicated, 'bc-100'), hasLength(2));
    });

    test('ignores blank identifiers and blank scan input', () {
      final blank = [{'id': '4', 'barcode': '   ', 'asset_number': null, 'serial_number': ''}];
      expect(findDeviceRowsByScannedIdentifier(blank, '   '), isEmpty);
      expect(findDeviceRowsByScannedIdentifier(blank, ''), isEmpty);
    });
  });
}
