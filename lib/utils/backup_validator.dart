/// Validates the SQLite schema required by the current Asset Flow release.
///
/// Version 1 backups are accepted for compatibility and upgraded by SQLite
/// when opened by the application. Version 2+ backups must include the
/// persistent catalog table.
String? validateAssetFlowBackupSchema({
  required String integrityResult,
  required Iterable<String> tableNames,
  required Iterable<String> recordColumns,
  required Iterable<String> appMetaColumns,
  required Iterable<String> userColumns,
  required Iterable<String> catalogColumns,
  required int schemaVersion,
}) {
  if (integrityResult.trim().toLowerCase() != 'ok') {
    return 'قاعدة البيانات الاحتياطية غير سليمة: $integrityResult';
  }

  final tables = tableNames.toSet();
  const requiredTables = {'records', 'app_meta', 'users'};
  if (!tables.containsAll(requiredTables)) {
    return 'الملف ليس نسخة احتياطية صالحة من Asset Flow؛ بعض الجداول الأساسية مفقودة';
  }

  const requiredRecordColumns = {'bucket', 'id', 'payload', 'updated_at'};
  if (!recordColumns.toSet().containsAll(requiredRecordColumns)) {
    return 'بنية جدول السجلات في النسخة الاحتياطية غير مكتملة';
  }

  const requiredMetaColumns = {'key', 'value'};
  if (!appMetaColumns.toSet().containsAll(requiredMetaColumns)) {
    return 'بنية جدول إعدادات التطبيق في النسخة الاحتياطية غير مكتملة';
  }

  const requiredUserColumns = {
    'id',
    'email',
    'display_name',
    'role',
    'salt',
    'password_hash',
    'created_at',
  };
  if (!userColumns.toSet().containsAll(requiredUserColumns)) {
    return 'بنية جدول المستخدمين في النسخة الاحتياطية غير مكتملة';
  }

  if (schemaVersion >= 2) {
    if (!tables.contains('catalog_entries')) {
      return 'جدول كتالوج المواد والموديلات مفقود من النسخة الاحتياطية';
    }
    if (!catalogColumns.toSet().containsAll({'category', 'value'})) {
      return 'بنية جدول الكتالوج في النسخة الاحتياطية غير مكتملة';
    }
  }

  return null;
}
