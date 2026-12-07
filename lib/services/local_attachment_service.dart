import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

class LocalAttachment {
  const LocalAttachment({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.originalName,
    required this.path,
    required this.sizeBytes,
    required this.sha256,
  });

  final String id;
  final String entityType;
  final String entityId;
  final String originalName;
  final String path;
  final int sizeBytes;
  final String sha256;
}

/// Stores attachments inside the app's local data folder and indexes them in SQLite.
class LocalAttachmentService {
  LocalAttachmentService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();

  Future<List<LocalAttachment>> addFiles({
    required String entityType,
    required String entityId,
  }) async {
    if (entityType.trim().isEmpty || entityId.trim().isEmpty) {
      throw ArgumentError('نوع السجل ومعرّفه مطلوبان.');
    }
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: false,
      dialogTitle: 'اختيار مرفقات محلية',
    );
    if (result == null) return const [];

    final root = await getApplicationSupportDirectory();
    final safeType = _safeSegment(entityType);
    final safeId = _safeSegment(entityId);
    final folder = Directory(p.join(root.path, 'attachments', safeType, safeId));
    await folder.create(recursive: true);

    final db = await _database.database;
    final saved = <LocalAttachment>[];
    for (final picked in result.files) {
      final sourcePath = picked.path;
      if (sourcePath == null) continue;
      final source = File(sourcePath);
      if (!await source.exists()) continue;

      final id = _uuid.v4();
      final safeName = _safeFileName(picked.name);
      final storedName = '${id}_${safeName}';
      final destination = await source.copy(p.join(folder.path, storedName));
      final bytes = await destination.readAsBytes();
      final digest = sha256.convert(bytes).toString();
      final relative = p.relative(destination.path, from: root.path);
      final item = LocalAttachment(
        id: id,
        entityType: safeType,
        entityId: safeId,
        originalName: picked.name,
        path: destination.path,
        sizeBytes: bytes.length,
        sha256: digest,
      );

      try {
        await db.insert('attachments', {
          'id': id,
          'entity_type': safeType,
          'entity_id': safeId,
          'original_name': picked.name,
          'relative_path': relative,
          'mime_type': null,
          'size_bytes': bytes.length,
          'sha256': digest,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.abort);
        saved.add(item);
      } catch (_) {
        await destination.delete();
        rethrow;
      }
    }
    return saved;
  }

  Future<List<LocalAttachment>> list({
    required String entityType,
    required String entityId,
  }) async {
    final root = await getApplicationSupportDirectory();
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [_safeSegment(entityType), _safeSegment(entityId)],
      orderBy: 'created_at DESC',
    );
    return rows.map((row) {
      final relative = row['relative_path'] as String;
      final absolute = p.normalize(p.join(root.path, relative));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
      }
      return LocalAttachment(
        id: row['id'] as String,
        entityType: row['entity_type'] as String,
        entityId: row['entity_id'] as String,
        originalName: row['original_name'] as String,
        path: absolute,
        sizeBytes: row['size_bytes'] as int,
        sha256: row['sha256'] as String,
      );
    }).toList();
  }

  Future<void> delete(String id) async {
    final root = await getApplicationSupportDirectory();
    final db = await _database.database;
    final rows = await db.query('attachments', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return;
    final relative = rows.first['relative_path'] as String;
    final absolute = p.normalize(p.join(root.path, relative));
    if (!p.isWithin(root.path, absolute)) {
      throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
    }
    await db.delete('attachments', where: 'id = ?', whereArgs: [id]);
    final file = File(absolute);
    if (await file.exists()) await file.delete();
  }

  String _safeSegment(String value) {
    final safe = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
    if (safe.isEmpty || safe == '.' || safe == '..') {
      throw ArgumentError('قيمة مسار غير صالحة.');
    }
    return safe;
  }

  String _safeFileName(String value) {
    final name = p.basename(value).replaceAll(RegExp(r'[^a-zA-Z0-9_\-.\u0600-\u06FF]'), '_');
    return name.isEmpty ? 'attachment' : name;
  }
}
