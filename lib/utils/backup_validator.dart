import 'dart:convert';

/// Validates the SQLite schema required by the current Asset Flow release.
///
/// Version 1 backups are accepted for compatibility and upgraded by SQLite
/// when opened by the application. Version 2 backups include the persistent
/// catalog table. Unknown future versions are rejected to avoid downgrading.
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

  if (schemaVersion < 1) {
    return 'إصدار مخطط قاعدة البيانات الاحتياطية غير صالح';
  }
  if (schemaVersion > 2) {
    return 'هذه النسخة أُنشئت بإصدار أحدث من التطبيق الحالي؛ حدّث التطبيق قبل الاستعادة';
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

/// Checks that each stored record is valid JSON and carries the same ID as
/// its SQLite primary key. This prevents a structurally valid but unusable
/// backup from crashing data loading after restoration.
String? validateAssetFlowBackupRecords(
  Iterable<Map<String, Object?>> rows,
) {
  var rowNumber = 0;
  final seenRecordKeys = <String>{};
  for (final row in rows) {
    rowNumber++;
    final rawBucket = row['bucket'];
    final rawId = row['id'];
    if (rawBucket is! String || rawId is! String) {
      return 'نوع السجل ومعرّف السجل في الصف $rowNumber يجب أن يكونا نصّين';
    }
    if (rawBucket.trim().isEmpty || rawId.trim().isEmpty) {
      return 'بيانات السجل رقم $rowNumber تفتقد نوع السجل أو معرّفه';
    }
    if (rawBucket != rawBucket.trim() || rawId != rawId.trim()) {
      return 'نوع السجل ومعرّفه في الصف $rowNumber يجب ألا يحتويَا على مسافات زائدة';
    }
    final bucket = rawBucket;
    final id = rawId;
    // SQLite uses (bucket, id) as the composite primary key. Validate it
    // explicitly as a backup may have been crafted with a weaker schema.
    final recordKey = jsonEncode([bucket, id]);
    if (!seenRecordKeys.add(recordKey)) {
      return 'النسخة الاحتياطية تحتوي على معرّف سجل مكرر ضمن النوع نفسه في الصف $rowNumber';
    }

    dynamic decoded;
    try {
      decoded = jsonDecode((row['payload'] ?? '').toString());
    } on FormatException {
      return 'محتوى السجل رقم $rowNumber ليس JSON صالحاً';
    }
    if (decoded is! Map) {
      return 'محتوى السجل رقم $rowNumber يجب أن يكون كائناً JSON';
    }

    // The payload ID must exactly match the SQLite primary key. Trimming here
    // would accept a crafted backup whose row key and decoded model identity
    // differ, causing later lookups/updates to target a different record.
    final payloadId = decoded['id'];
    final sqliteId = row['id'];
    // IDs in the application model are strings. Do not coerce JSON numbers,
    // booleans, or other values to text: a crafted backup must preserve both
    // the exact identity value and its type.
    if (payloadId is! String || payloadId != id) {
      return 'معرّف السجل رقم $rowNumber لا يطابق معرّفه داخل البيانات';
    }
  }
  return null;
}
