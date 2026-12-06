/// Validates the minimum SQLite structure required to safely restore an
/// Asset Flow database snapshot.
String? validateAssetFlowBackupSchema({
  required String integrityResult,
  required Iterable<String> tableNames,
  required Iterable<String> recordColumns,
}) {
  if (integrityResult.trim().toLowerCase() != 'ok') {
    return 'قاعدة البيانات الاحتياطية غير سليمة: $integrityResult';
  }

  final tables = tableNames.toSet();
  const requiredTables = {'records', 'app_meta', 'users'};
  if (!tables.containsAll(requiredTables)) {
    return 'الملف ليس نسخة احتياطية صالحة من Asset Flow؛ بعض الجداول الأساسية مفقودة';
  }

  final columns = recordColumns.toSet();
  const requiredColumns = {'bucket', 'id', 'payload', 'updated_at'};
  if (!columns.containsAll(requiredColumns)) {
    return 'بنية جدول السجلات في النسخة الاحتياطية غير مكتملة';
  }

  return null;
}
