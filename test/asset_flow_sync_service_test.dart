import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/asset_flow_sync_service.dart';

void main() {
  group('AssetFlowSyncService.localCustodyOutboxWarnings', () {
    test('does not warn when every local document exists centrally', () {
      final warnings = AssetFlowSyncService.localCustodyOutboxWarnings(
        localRows: [
          {'id': 'doc-1', 'document_number': 'HND-001'},
          {'id': 'local-id', 'document_number': 'HND-002'},
        ],
        remoteRows: [
          {'id': 'doc-1', 'document_number': 'HND-001'},
          {'id': 'remote-id', 'document_number': 'HND-002'},
        ],
      );

      expect(warnings, isEmpty);
    });

    test('warns with a count and document identifiers for local-only records', () {
      final warnings = AssetFlowSyncService.localCustodyOutboxWarnings(
        localRows: [
          {'id': 'local-1', 'document_number': 'HND-LOCAL-001'},
          {'id': 'local-2', 'document_number': 'TRF-LOCAL-002'},
          {'id': 'local-3', 'document_number': 'RET-LOCAL-003'},
        ],
        remoteRows: [
          {'id': 'remote-1', 'document_number': 'HND-CENTRAL-001'},
        ],
      );

      expect(warnings, hasLength(1));
      expect(warnings.single, contains('3'));
      expect(warnings.single, contains('HND-LOCAL-001'));
      expect(warnings.single, contains('TRF-LOCAL-002'));
      expect(warnings.single, contains('RET-LOCAL-003'));
      expect(warnings.single, contains('لم تُرسل إلى الخادم'));
    });

    test('does not report a local record without an identifier', () {
      final warnings = AssetFlowSyncService.localCustodyOutboxWarnings(
        localRows: [
          {'document_number': 'HND-NO-ID'},
          {'id': '', 'document_number': 'HND-EMPTY-ID'},
        ],
        remoteRows: const [],
      );

      expect(warnings, isEmpty);
    });
  });

  group('AssetFlowSyncSummary alerts', () {
    AssetFlowSyncSummary summary({
      List<String> failures = const [],
      List<String> warnings = const [],
    }) =>
        AssetFlowSyncSummary(
          pushed: 0,
          pulled: 0,
          unchanged: 0,
          skipped: 0,
          failures: failures,
          warnings: warnings,
          resourcesProcessed: 0,
        );

    test('distinguishes warnings from synchronization failures', () {
      final warningOnly = summary(warnings: const ['local custody remains offline']);

      expect(warningOnly.hasWarnings, isTrue);
      expect(warningOnly.hasFailures, isFalse);
      expect(warningOnly.hasAlerts, isTrue);
    });

    test('reports failures and warnings as alerts', () {
      final failed = summary(failures: const ['network unavailable']);

      expect(failed.hasFailures, isTrue);
      expect(failed.hasAlerts, isTrue);
    });

    test('has no alerts when synchronization is clean', () {
      final clean = summary();

      expect(clean.hasWarnings, isFalse);
      expect(clean.hasFailures, isFalse);
      expect(clean.hasAlerts, isFalse);
    });
  });
}
