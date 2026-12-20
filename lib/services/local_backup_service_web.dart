import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'local_backup_crypto.dart';
import 'local_database.dart';

/// Browser backup format. The IndexedDB-backed SQLite tables (including
/// browser attachment blobs) are exported into one password-encrypted ZIP.
class LocalBackupService {
  LocalBackupService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _entryName = 'database/asset_flow_web.json';
  static const _format = 'asset-flow-web-backup-v1';
  static const _maximumInputBytes = 128 * 1024 * 1024;
  static const _maximumExpandedBytes = 512 * 1024 * 1024;
  static const _maximumFiles = 2048;

  Future<String?> exportDatabase({
    required String password,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireAdministrator(actorId: actorId, actorUsername: actorUsername);
    final db = await _database.database;
    final tables = await _tableNames(db);
    final exported = <Map<String, Object?>>[];

    for (final table in tables) {
      final rows = await db.query(table);
      exported.add({
        'name': table,
        'rows': rows.map((row) => row.map(
          (key, value) => MapEntry(key, _encodeValue(value)),
        )).toList(growable: false),
      });
    }

    final versionRows = await db.rawQuery('PRAGMA user_version');
    final schemaVersion = versionRows.isEmpty ? 0 : versionRows.first.values.first;
    final payload = utf8.encode(jsonEncode({
      'format': _format,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'databaseSchemaVersion': schemaVersion,
      'tables': exported,
    }));
    if (payload.length > _maximumExpandedBytes) {
      throw StateError('حجم قاعدة المتصفح يتجاوز الحد المسموح للنسخ الاحتياطي.');
    }
    final archive = Archive()
      ..addFile(ArchiveFile(_entryName, payload.length, payload));
    final zipped = ZipEncoder().encode(archive);
    if (zipped == null) throw StateError('تعذر إنشاء أرشيف نسخة المتصفح.');
    final encrypted = await LocalBackupCrypto.encrypt(zipped, password: password);
    return FilePicker.saveFile(
      dialogTitle: 'حفظ النسخة الاحتياطية المشفرة للمتصفح',
      fileName: 'asset_flow_web_backup.afwebbackup',
      type: FileType.custom,
      allowedExtensions: ['afwebbackup'],
      bytes: encrypted,
    );
  }

  Future<bool> restoreDatabase({
    String? password,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireAdministrator(actorId: actorId, actorUsername: actorUsername);
    final selection = await FilePicker.pickFiles(
      dialogTitle: 'اختيار نسخة المتصفح للاستعادة',
      type: FileType.custom,
      allowedExtensions: ['afwebbackup'],
      allowMultiple: false,
      withData: true,
    );
    if (selection == null) return false;
    final encrypted = selection.files.single.bytes;
    if (encrypted == null || encrypted.isEmpty) {
      throw const FormatException('تعذر قراءة ملف النسخة الاحتياطية من المتصفح.');
    }
    if (encrypted.length > _maximumInputBytes) {
      throw const FormatException('حجم النسخة الاحتياطية يتجاوز الحد المسموح.');
    }

    final archiveBytes = await LocalBackupCrypto.decrypt(
      encrypted,
      password: password ?? '',
    );
    final archive = ZipDecoder().decodeBytes(archiveBytes);
    if (archive.files.length > _maximumFiles) {
      throw const FormatException('تحتوي النسخة على عدد ملفات يتجاوز الحد المسموح.');
    }
    ArchiveFile? dataFile;
    var expandedBytes = 0;
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final normalized = file.name.replaceAll(r'\', '/');
      if (normalized.startsWith('/') ||
          normalized.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
        throw const FormatException('تحتوي النسخة على مسار داخلي غير آمن.');
      }
      expandedBytes += file.size;
      if (expandedBytes > _maximumExpandedBytes) {
        throw const FormatException('حجم محتوى النسخة بعد فك الضغط يتجاوز الحد المسموح.');
      }
      if (normalized == _entryName) {
        if (dataFile != null) {
          throw const FormatException('النسخة تحتوي على ملف قاعدة مكرر.');
        }
        dataFile = file;
      } else {
        throw FormatException('ملف غير متوقع داخل نسخة المتصفح: $normalized');
      }
    }
    if (dataFile == null) {
      throw const FormatException('لم يتم العثور على بيانات قاعدة المتصفح داخل النسخة.');
    }

    final decodedBytes = dataFile.content;
    if (decodedBytes is! List<int>) {
      throw const FormatException('بيانات قاعدة المتصفح غير صالحة.');
    }
    final root = jsonDecode(utf8.decode(decodedBytes));
    if (root is! Map || root['format'] != _format || root['tables'] is! List) {
      throw const FormatException('صيغة نسخة المتصفح غير معروفة أو غير مدعومة.');
    }

    final db = await _database.database;
    final currentTables = (await _tableNames(db)).toSet();
    final incoming = <String, List<Map<String, Object?>>>{};
    for (final rawTable in root['tables'] as List) {
      if (rawTable is! Map ||
          rawTable['name'] is! String ||
          rawTable['rows'] is! List) {
        throw const FormatException('سجل جدول غير صالح داخل النسخة.');
      }
      final table = rawTable['name'] as String;
      if (!_isSafeIdentifier(table) || !currentTables.contains(table)) {
        throw FormatException('جدول غير مدعوم في نسخة المتصفح: $table');
      }
      if (incoming.containsKey(table)) {
        throw FormatException('النسخة تحتوي على جدول مكرر: $table');
      }

      final columns = (await db.rawQuery('PRAGMA table_info("$table")'))
          .map((row) => row['name'].toString())
          .toSet();
      final records = <Map<String, Object?>>[];
      for (final rawRow in rawTable['rows'] as List) {
        if (rawRow is! Map) {
          throw FormatException('صف غير صالح داخل الجدول $table.');
        }
        final row = <String, Object?>{};
        for (final entry in rawRow.entries) {
          final column = entry.key.toString();
          if (!_isSafeIdentifier(column) || !columns.contains(column)) {
            throw FormatException('عمود غير مدعوم داخل الجدول $table: $column');
          }
          row[column] = _decodeValue(entry.value);
        }
        if (row.isNotEmpty) records.add(row);
      }
      incoming[table] = records;
    }

    if (!incoming.containsKey('app_users')) {
      throw const FormatException('النسخة لا تحتوي على حسابات المستخدمين.');
    }

    await db.transaction((txn) async {
      await txn.execute('PRAGMA defer_foreign_keys = ON');
      final orderedTables = incoming.keys.toList()..sort();
      for (final table in orderedTables.reversed) {
        await txn.delete(table);
      }
      for (final table in orderedTables) {
        for (final row in incoming[table]!) {
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
        }
      }
      final violations = await txn.rawQuery('PRAGMA foreign_key_check');
      if (violations.isNotEmpty) {
        throw StateError('تعذر استعادة النسخة بسبب علاقات غير متطابقة بين السجلات.');
      }
    });
    return true;
  }

  Future<List<String>> _tableNames(Database db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
    );
    return rows
        .map((row) => row['name'].toString())
        .where(_isSafeIdentifier)
        .toList(growable: false);
  }

  Object? _encodeValue(Object? value) {
    if (value is Uint8List) {
      return {'__asset_flow_blob__': base64Encode(value)};
    }
    if (value is List<int>) {
      return {'__asset_flow_blob__': base64Encode(value)};
    }
    if (value == null || value is String || value is num || value is bool) {
      return value;
    }
    return value.toString();
  }

  Object? _decodeValue(Object? value) {
    if (value is Map && value['__asset_flow_blob__'] is String) {
      return Uint8List.fromList(base64Decode(value['__asset_flow_blob__'] as String));
    }
    if (value is List) return value.map(_decodeValue).toList(growable: false);
    return value;
  }

  bool _isSafeIdentifier(String value) =>
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(value);

  Future<void> _requireAdministrator({
    required String actorId,
    required String actorUsername,
  }) async {
    final db = await _database.database;
    final rows = await db.query(
      'app_users',
      columns: ['id'],
      where: "id = ? AND username = ? COLLATE NOCASE AND role = 'director' AND is_active = 1",
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('النسخ الاحتياطي والاستعادة يتطلبان حساب مدير نظام نشط.');
    }
  }
}
