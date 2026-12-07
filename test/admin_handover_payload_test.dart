import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/admin_handover_payload.dart';

void main() {
  group('admin handover nominee payload', () {
    test('decodes the nominated user's pending request', () {
      final row = decodeMyPendingAdminHandover([
        {
          'request_id': 'request-123',
          'source_project_ref': 'sourceprojectref0001',
          'target_project_ref': 'targetprojectref0001',
          'proposed_admin_email': 'new-admin@example.com',
        },
      ]);

      expect(row, isNotNull);
      expect(row!['request_id'], 'request-123');
      expect(row['target_project_ref'], 'targetprojectref0001');
    });

    test('returns null when the authenticated user has no pending nomination', () {
      expect(decodeMyPendingAdminHandover([]), isNull);
    });

    test('returns null for an unexpected non-list RPC response', () {
      expect(decodeMyPendingAdminHandover(null), isNull);
      expect(decodeMyPendingAdminHandover('unexpected'), isNull);
    });

    test('rejects a malformed row without a request identity', () {
      expect(
        () => decodeMyPendingAdminHandover([{'target_project_ref': 'target'}]),
        throwsFormatException,
      );
    });
  });
}
