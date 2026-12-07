import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/backup_validator.dart';

void main() {
  group('Asset Flow SQLite backup validation', () {
    const v2Tables = ['records', 'app_meta', 'users', 'catalog_entries'];
    const legacyTables = ['records', 'app_meta', 'users'];
    const recordColumns = ['bucket', 'id', 'payload', 'updated_at'];
    const appMetaColumns = ['key', 'value'];
    const userColumns = [
      'id',
      'email',
      'display_name',
      'role',
      'salt',
      'password_hash',
      'created_at',
    ];
    const catalogColumns = ['category', 'value'];

    String? validate({
      String integrity = 'ok',
      List<String>? tables,
      List<String>? records,
      List<String>? meta,
      List<String>? users,
      List<String>? catalog,
      int version = 2,
    }) {
      return validateAssetFlowBackupSchema(
        integrityResult: integrity,
        tableNames: tables ?? v2Tables,
        recordColumns: records ?? recordColumns,
        appMetaColumns: meta ?? appMetaColumns,
        userColumns: users ?? userColumns,
        catalogColumns: catalog ?? catalogColumns,
        schemaVersion: version,
      );
    }

    test('accepts a healthy current database with all required tables', () {
      expect(validate(), isNull);
    });

    test('accepts a healthy legacy version 1 backup for automatic upgrade', () {
      expect(validate(tables: legacyTables, version: 1), isNull);
    });

    test('rejects a database that fails SQLite integrity check', () {
      expect(
        validate(integrity: 'database disk image is malformed'),
        contains('غير سليمة'),
      );
    });

    test('rejects a database missing a required application table', () {
      expect(
        validate(tables: ['records', 'app_meta']),
        contains('الجداول الأساسية'),
      );
    });

    test('rejects a database with an incomplete records table', () {
      expect(
        validate(records: ['bucket', 'id', 'payload']),
        contains('جدول السجلات'),
      );
    });

    test('rejects an incomplete app metadata table', () {
      expect(
        validate(meta: ['key']),
        contains('إعدادات التطبيق'),
      );
    });

    test('rejects an incomplete users table', () {
      expect(
        validate(users: ['id', 'email', 'display_name']),
        contains('جدول المستخدمين'),
      );
    });

    test('rejects a version 2 backup missing its catalog table', () {
      expect(
        validate(tables: legacyTables),
        contains('كتالوج المواد'),
      );
    });

    test('rejects a version 2 backup with incomplete catalog columns', () {
      expect(
        validate(catalog: ['category']),
        contains('جدول الكتالوج'),
      );
    });

    test('accepts uppercase SQLite integrity result', () {
      expect(validate(integrity: 'OK'), isNull);
    });

    test('rejects a database with an unknown future schema version', () {
      expect(
        validate(version: 3),
        contains('أحدث من التطبيق الحالي'),
      );
    });

    test('rejects a database without a valid schema version', () {
      expect(
        validate(version: 0),
        contains('إصدار مخطط قاعدة البيانات'),
      );
    });
  });

  group('Asset Flow SQLite backup record validation', () {
    test('accepts valid JSON records whose payload IDs match SQLite IDs', () {
      expect(
        validateAssetFlowBackupRecords([
          {
            'bucket': 'devices',
            'id': 'device-1',
            'payload': '{"id":"device-1","name":"حاسوب"}',
          },
        ]),
        isNull,
      );
    });

    test('rejects SQLite keys padded with whitespace even when payload IDs are trimmed', () {
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': 'devices', 'id': ' device-1 ', 'payload': '{"id":"device-1"}'},
        ]),
        contains('مسافات زائدة'),
      );
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': ' devices ', 'id': 'device-1', 'payload': '{"id":"device-1"}'},
        ]),
        contains('مسافات زائدة'),
      );
    });

    test('rejects non-string SQLite bucket and ID values', () {
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': 7, 'id': 'device-1', 'payload': '{"id":"device-1"}'},
        ]),
        contains('يجب أن يكونا نصّين'),
      );
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': 'devices', 'id': 123, 'payload': '{"id":"123"}'},
        ]),
        contains('يجب أن يكونا نصّين'),
      );
    });

    test('rejects records with empty bucket or ID', () {
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': '', 'id': 'device-1', 'payload': '{"id":"device-1"}'},
        ]),
        contains('تفتقد نوع السجل'),
      );
    });

    test('rejects records with an empty SQLite ID', () {
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': 'devices', 'id': '  ', 'payload': '{"id":"device-1"}'},
        ]),
        contains('تفتقد نوع السجل'),
      );
    });

    test('rejects null payload values instead of accepting an empty record', () {
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': 'devices', 'id': 'device-1', 'payload': null},
        ]),
        contains('ليس JSON صالحاً'),
      );
    });

    test('rejects malformed JSON payloads', () {
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': 'devices', 'id': 'device-1', 'payload': '{invalid'},
        ]),
        contains('ليس JSON صالحاً'),
      );
    });

    test('rejects non-object JSON payloads', () {
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': 'devices', 'id': 'device-1', 'payload': '[]'},
        ]),
        contains('كائناً JSON'),
      );
    });

    test('rejects payload IDs that differ from SQLite primary keys', () {
      expect(
        validateAssetFlowBackupRecords([
          {
            'bucket': 'devices',
            'id': 'device-1',
            'payload': '{"id":"device-2"}',
          },
        ]),
        contains('لا يطابق'),
      );
    });

    test('rejects non-string payload IDs even when their text matches SQLite IDs', () {
      expect(
        validateAssetFlowBackupRecords([
          {
            'bucket': 'devices',
            'id': '123',
            'payload': '{"id":123,"name":"حاسوب"}',
          },
        ]),
        contains('لا يطابق'),
      );
    });

    test('rejects payload IDs that only match after whitespace trimming', () {
      expect(
        validateAssetFlowBackupRecords([
          {
            'bucket': 'devices',
            'id': 'device-1',
            'payload': '{"id":" device-1 ","name":"حاسوب"}',
          },
        ]),
        contains('لا يطابق'),
      );
    });

    test('rejects payload objects that do not contain an ID', () {
      expect(
        validateAssetFlowBackupRecords([
          {
            'bucket': 'devices',
            'id': 'device-1',
            'payload': '{"name":"حاسوب"}',
          },
        ]),
        contains('لا يطابق'),
      );
    });

    test('rejects boolean payload IDs instead of coercing them to text', () {
      expect(
        validateAssetFlowBackupRecords([
          {
            'bucket': 'devices',
            'id': 'true',
            'payload': '{"id":true}',
          },
        ]),
        contains('لا يطابق'),
      );
    });

    test('rejects non-string payload storage values', () {
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': 'devices', 'id': 'device-1', 'payload': 42},
        ]),
        contains('كائناً JSON'),
      );
    });

    test('rejects duplicate composite record keys in crafted backups', () {
      expect(
        validateAssetFlowBackupRecords([
          {
            'bucket': 'devices',
            'id': 'device-1',
            'payload': '{"id":"device-1","name":"حاسوب"}',
          },
          {
            'bucket': 'devices',
            'id': 'device-1',
            'payload': '{"id":"device-1","name":"حاسوب آخر"}',
          },
        ]),
        contains('معرّف سجل مكرر'),
      );
    });

    test('allows the same ID in different record buckets', () {
      expect(
        validateAssetFlowBackupRecords([
          {'bucket': 'devices', 'id': 'shared-1', 'payload': '{"id":"shared-1"}'},
          {'bucket': 'networks', 'id': 'shared-1', 'payload': '{"id":"shared-1"}'},
        ]),
        isNull,
      );
    });
  });
}
