import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/backup_validator.dart';

void main() {
  group('Asset Flow SQLite backup validation', () {
    const tables = ['records', 'app_meta', 'users'];
    const columns = ['bucket', 'id', 'payload', 'updated_at'];

    test('accepts a healthy database with required tables and columns', () {
      expect(
        validateAssetFlowBackupSchema(
          integrityResult: 'ok',
          tableNames: tables,
          recordColumns: columns,
        ),
        isNull,
      );
    });

    test('rejects a database that fails SQLite integrity check', () {
      expect(
        validateAssetFlowBackupSchema(
          integrityResult: 'database disk image is malformed',
          tableNames: tables,
          recordColumns: columns,
        ),
        contains('غير سليمة'),
      );
    });

    test('rejects a database missing a required application table', () {
      expect(
        validateAssetFlowBackupSchema(
          integrityResult: 'ok',
          tableNames: ['records', 'app_meta'],
          recordColumns: columns,
        ),
        contains('الجداول الأساسية'),
      );
    });

    test('rejects a database with an incomplete records table', () {
      expect(
        validateAssetFlowBackupSchema(
          integrityResult: 'ok',
          tableNames: tables,
          recordColumns: ['bucket', 'id', 'payload'],
        ),
        contains('غير مكتملة'),
      );
    });

    test('accepts uppercase SQLite integrity result', () {
      expect(
        validateAssetFlowBackupSchema(
          integrityResult: 'OK',
          tableNames: tables,
          recordColumns: columns,
        ),
        isNull,
      );
    });
  });
}
