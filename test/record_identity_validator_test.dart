import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/record_identity_validator.dart';

void main() {
  group('Business record identifier validation', () {
    test('rejects duplicate custody card numbers', () {
      expect(
        () => validateUniqueRecordField(
          candidate: {'id': 'new', 'cardNumber': 'CARD-10'},
          existing: [{'id': 'old', 'cardNumber': 'CARD-10'}],
          field: 'cardNumber',
          label: 'رقم بطاقة العهدة',
        ),
        throwsArgumentError,
      );
    });

    test('rejects duplicate movement references', () {
      expect(
        () => validateUniqueRecordField(
          candidate: {'id': 'new', 'referenceNumber': 'MOV-10'},
          existing: [{'id': 'old', 'referenceNumber': 'MOV-10'}],
          field: 'referenceNumber',
          label: 'رقم سند الحركة',
        ),
        throwsArgumentError,
      );
    });

    test('rejects duplicate maintenance ticket numbers', () {
      expect(
        () => validateUniqueRecordField(
          candidate: {'id': 'new', 'ticketNumber': 'TKT-10'},
          existing: [{'id': 'old', 'ticketNumber': 'TKT-10'}],
          field: 'ticketNumber',
          label: 'رقم بلاغ الصيانة',
        ),
        throwsArgumentError,
      );
    });

    test('rejects duplicate phone directory numbers', () {
      expect(
        () => validateUniqueRecordField(
          candidate: {'id': 'new', 'phoneNumber': '011-1234567'},
          existing: [{'id': 'old', 'phoneNumber': '011-1234567'}],
          field: 'phoneNumber',
          label: 'رقم الهاتف',
        ),
        throwsArgumentError,
      );
    });

    test('allows case-insensitive same-record updates and ignores blanks', () {
      expect(
        () => validateUniqueRecordField(
          candidate: {'id': 'same', 'cardNumber': ' card-10 '},
          existing: [{'id': 'same', 'cardNumber': 'CARD-10'}],
          field: 'cardNumber',
          label: 'رقم بطاقة العهدة',
        ),
        returnsNormally,
      );
      expect(
        () => validateUniqueRecordField(
          candidate: {'id': 'new', 'cardNumber': ''},
          existing: [{'id': 'old', 'cardNumber': ''}],
          field: 'cardNumber',
          label: 'رقم بطاقة العهدة',
        ),
        returnsNormally,
      );
    });
    test('rejects phone numbers with different visual separators', () {
      expect(
        () => validateUniqueRecordField(
          candidate: {'id': 'new', 'phoneNumber': '+963 11 123-4567'},
          existing: [{'id': 'old', 'phoneNumber': '+963(11)1234567'}],
          field: 'phoneNumber',
          label: 'رقم الهاتف',
        ),
        throwsArgumentError,
      );
    });

    test('normalizes Arabic and Persian numerals to the same phone identity', () {
      expect(
        normalizePhoneIdentity('+٩٦٣ ١١ ١٢٣٤٥٦٧'),
        normalizePhoneIdentity('+۹۶۳-۱۱-۱۲۳۴۵۶۷'),
      );
      expect(
        () => validateUniqueRecordField(
          candidate: {'id': 'new', 'phoneNumber': '٠١١١٢٣٤٥٦٧'},
          existing: [{'id': 'old', 'phoneNumber': '011-1234567'}],
          field: 'phoneNumber',
          label: 'رقم الهاتف',
        ),
        throwsArgumentError,
      );
    });

    test('preserves the leading plus and leading zeroes', () {
      expect(normalizePhoneIdentity('+٠١١ ١٢٣'), '+011123');
      expect(normalizePhoneIdentity('٠١١ ١٢٣'), '011123');
    });

    test('allows an unchanged phone number when updating its own record', () {
      expect(
        () => validateUniqueRecordField(
          candidate: {'id': 'phone-1', 'phoneNumber': '٠١١ ١٢٣٤٥٦٧'},
          existing: [{'id': 'phone-1', 'phoneNumber': '011-1234567'}],
          field: 'phoneNumber',
          label: 'رقم الهاتف',
        ),
        returnsNormally,
      );
    });

    test('ignores an empty normalized phone identifier', () {
      expect(
        () => validateUniqueRecordField(
          candidate: {'id': 'new', 'phoneNumber': ' - ( ) '},
          existing: [{'id': 'old', 'phoneNumber': ''}],
          field: 'phoneNumber',
          label: 'رقم الهاتف',
        ),
        returnsNormally,
      );
    });

  });
}
