import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:sqflite/sqflite.dart';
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

/// Browser implementation. Files are kept in the browser's local SQLite
/// database as base64-backed blobs; no dart:io filesystem path is used.
class LocalAttachmentService {
  LocalAttachmentService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();
  static const _maximumAttachmentBytes = 25 * 1024 * 1024;
  static const _blobPrefix = 'webblob:';
  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );

  Future<List<LocalAttachment>> addFiles({

    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final type = _safeSegment(entityType);
    final entity = _safeSegment(entityId);
    final selection = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: true,
      dialogTitle: 'اختيار مرفقات محلية',
    );
    if (selection == null) return const [];

    final db = await _database.database;
    final saved = <LocalAttachment>[];
    for (final picked in selection.files) {
      final bytes = picked.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw StateError('تعذر قراءة محتوى الملف ${picked.name} من المتصفح.');
      }
      if (bytes.length > _maximumAttachmentBytes) {
        throw ArgumentError('حجم المرفق ${picked.name} يتجاوز 25 ميغابايت.');
      }
      final id = _uuid.v4();
      final digest = sha256.convert(bytes).toString();
      final safeName = _safeFileName(picked.name);
      final relative = _blobPrefix + base64Encode(bytes);
      await db.insert('attachments', {
        'id': id,
        'entity_type': type,
        'entity_id': entity,
        'original_name': safeName,
        'relative_path': relative,
        'mime_type': null,
        'size_bytes': bytes.length,
        'sha256': digest,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
      saved.add(LocalAttachment(
        id: id,
        entityType: type,
        entityId: entity,
        originalName: safeName,
        path: '$_blobPrefix$id',
        sizeBytes: bytes.length,
        sha256: digest,
      ));
    }
    return saved;
  }

  Future<LocalAttachment> importBytes({
    required String id,
    required String entityType,
    required String entityId,
    required String originalName,
    required String mimeType,
    required List<int> bytes,
    required String expectedSha256,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    if (!_uuidPattern.hasMatch(id) || bytes.isEmpty) {
      throw ArgumentError('A valid attachment UUID and non-empty content are required.');
    }
    if (bytes.length > _maximumAttachmentBytes ||
        sha256.convert(bytes).toString() != expectedSha256.toLowerCase()) {
      throw const FormatException('The downloaded attachment failed its size or SHA-256 verification.');
    }

    final type = _safeSegment(entityType);
    final entity = _safeSegment(entityId);
    final db = await _database.database;
    final existing = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    final name = _safeFileName(originalName);
    final digest = sha256.convert(bytes).toString();
    if (existing.isNotEmpty) {
      final row = existing.first;
      if (row['entity_type'] != type || row['entity_id'] != entity) {
        throw StateError('Attachment ID already belongs to a different record.');
      }
      if (row['sha256']?.toString().toLowerCase() != digest) {
        throw const FormatException('The existing browser attachment has a different SHA-256 digest.');
      }
      try {
        final current = await _readRowBytes(row);
        if (sha256.convert(current).toString() == digest) return _fromRow(row);
      } catch (_) {
        // A matching metadata row with a corrupt/missing blob is repaired
        // from the authenticated server bytes after their SHA-256 check.
      }
      await db.update(
        'attachments',
        {
          'original_name': name,
          'relative_path': _blobPrefix + base64Encode(bytes),
          'mime_type': mimeType,
          'size_bytes': bytes.length,
          'sha256': digest,
        },
        where: 'id = ? AND entity_type = ? AND entity_id = ?',
        whereArgs: [id, type, entity],
      );
      return LocalAttachment(
        id: id,
        entityType: type,
        entityId: entity,
        originalName: name,
        path: '$_blobPrefix$id',
        sizeBytes: bytes.length,
        sha256: digest,
      );
    }

    await db.insert('attachments', {
      'id': id,
      'entity_type': type,
      'entity_id': entity,
      'original_name': name,
      'relative_path': _blobPrefix + base64Encode(bytes),
      'mime_type': mimeType,
      'size_bytes': bytes.length,
      'sha256': digest,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.abort);
    return LocalAttachment(
      id: id,
      entityType: type,
      entityId: entity,
      originalName: name,
      path: '$_blobPrefix$id',
      sizeBytes: bytes.length,
      sha256: digest,
    );
  }

  Future<List<LocalAttachment>> list({
    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [_safeSegment(entityType), _safeSegment(entityId)],
      orderBy: 'created_at DESC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  Future<LocalAttachment?> byId({
    required String id,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(rows.single);
  }

  /// Browser blobs are already stored in the local database, so there is no
  /// legacy filesystem migration to perform.
  Future<void> migrateLegacyAttachments() async {}

  Future<Uint8List> readBytes(
    LocalAttachment attachment, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'id = ? AND entity_type = ? AND entity_id = ?',
      whereArgs: [attachment.id, attachment.entityType, attachment.entityId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('المرفق غير موجود في تخزين المتصفح.');
    final bytes = await _readRowBytes(rows.first);
    if (bytes.length != attachment.sizeBytes ||
        sha256.convert(bytes).toString() != attachment.sha256) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
    return Uint8List.fromList(bytes);
  }

  Future<void> delete(
    String id, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final db = await _database.database;
    await db.delete('attachments', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<int>> _readRowBytes(Map<String, Object?> row) async {
    final stored = row['relative_path']?.toString() ?? '';
    if (!stored.startsWith(_blobPrefix)) {
      throw const FormatException('المرفق محفوظ بصيغة نظام ملفات ولا يمكن قراءته في المتصفح.');
    }
    late final List<int> bytes;
    try {
      bytes = base64Decode(stored.substring(_blobPrefix.length));
    } on FormatException {
      throw const FormatException('بيانات المرفق المحلية غير صالحة.');
    }
    if (bytes.length != row['size_bytes'] ||
        sha256.convert(bytes).toString() != row['sha256']) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
    return bytes;
  }

  LocalAttachment _fromRow(Map<String, Object?> row) => LocalAttachment(
        id: row['id'].toString(),
        entityType: row['entity_type'].toString(),
        entityId: row['entity_id'].toString(),
        originalName: row['original_name'].toString(),
        path: '$_blobPrefix${row['id']}',
        sizeBytes: (row['size_bytes'] as num).toInt(),
        sha256: row['sha256'].toString(),
      );

  Future<void> _requireActiveUser(String actorId, String actorUsername) async {
    final db = await _database.database;
    final rows = await db.query(
      'app_users',
      columns: ['id'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('الحساب غير نشط أو لا يطابق المستخدم المسجل.');
  }

  Future<void> _requireOperator(String actorId, String actorUsername) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'app_users',
      columns: ['role'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty || !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('إضافة المرفقات وحذفها يتطلب حساب مدير أو فني نشط.');
    }
  }

  String _safeSegment(String value) {
    final safe = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
    if (safe.isEmpty || safe == '.' || safe == '..') {
      throw ArgumentError('قيمة مرجع غير صالحة.');
    }
    return safe;
  }

  String _safeFileName(String value) {
    final name = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_\-.\u0600-\u06FF]'), '_');
    return name.isEmpty ? 'attachment' : name;
  }
}
,
  );

  Future<List<LocalAttachment>> addFiles({
    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final type = _safeSegment(entityType);
    final entity = _safeSegment(entityId);
    final selection = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: true,
      dialogTitle: 'اختيار مرفقات محلية',
    );
    if (selection == null) return const [];

    final db = await _database.database;
    final saved = <LocalAttachment>[];
    for (final picked in selection.files) {
      final bytes = picked.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw StateError('تعذر قراءة محتوى الملف ${picked.name} من المتصفح.');
      }
      if (bytes.length > _maximumAttachmentBytes) {
        throw ArgumentError('حجم المرفق ${picked.name} يتجاوز 25 ميغابايت.');
      }
      final id = _uuid.v4();
      final digest = sha256.convert(bytes).toString();
      final safeName = _safeFileName(picked.name);
      final relative = _blobPrefix + base64Encode(bytes);
      await db.insert('attachments', {
        'id': id,
        'entity_type': type,
        'entity_id': entity,
        'original_name': safeName,
        'relative_path': relative,
        'mime_type': null,
        'size_bytes': bytes.length,
        'sha256': digest,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
      saved.add(LocalAttachment(
        id: id,
        entityType: type,
        entityId: entity,
        originalName: safeName,
        path: '$_blobPrefix$id',
        sizeBytes: bytes.length,
        sha256: digest,
      ));
    }
    return saved;
  }

  Future<LocalAttachment> importBytes({
    required String id,
    required String entityType,
    required String entityId,
    required String originalName,
    required String mimeType,
    required List<int> bytes,
    required String expectedSha256,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    if (id.trim().isEmpty || bytes.isEmpty) {
      throw ArgumentError('Attachment ID and content are required.');
    }
    if (bytes.length > _maximumAttachmentBytes ||
        sha256.convert(bytes).toString() != expectedSha256.toLowerCase()) {
      throw const FormatException('The downloaded attachment failed its size or SHA-256 verification.');
    }

    final type = _safeSegment(entityType);
    final entity = _safeSegment(entityId);
    final db = await _database.database;
    final existing = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    final name = _safeFileName(originalName);
    final digest = sha256.convert(bytes).toString();
    if (existing.isNotEmpty) {
      final row = existing.first;
      if (row['entity_type'] != type || row['entity_id'] != entity) {
        throw StateError('Attachment ID already belongs to a different record.');
      }
      if (row['sha256']?.toString().toLowerCase() != digest) {
        throw const FormatException('The existing browser attachment has a different SHA-256 digest.');
      }
      try {
        final current = await _readRowBytes(row);
        if (sha256.convert(current).toString() == digest) return _fromRow(row);
      } catch (_) {
        // A matching metadata row with a corrupt/missing blob is repaired
        // from the authenticated server bytes after their SHA-256 check.
      }
      await db.update(
        'attachments',
        {
          'original_name': name,
          'relative_path': _blobPrefix + base64Encode(bytes),
          'mime_type': mimeType,
          'size_bytes': bytes.length,
          'sha256': digest,
        },
        where: 'id = ? AND entity_type = ? AND entity_id = ?',
        whereArgs: [id, type, entity],
      );
      return LocalAttachment(
        id: id,
        entityType: type,
        entityId: entity,
        originalName: name,
        path: '$_blobPrefix$id',
        sizeBytes: bytes.length,
        sha256: digest,
      );
    }

    await db.insert('attachments', {
      'id': id,
      'entity_type': type,
      'entity_id': entity,
      'original_name': name,
      'relative_path': _blobPrefix + base64Encode(bytes),
      'mime_type': mimeType,
      'size_bytes': bytes.length,
      'sha256': digest,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.abort);
    return LocalAttachment(
      id: id,
      entityType: type,
      entityId: entity,
      originalName: name,
      path: '$_blobPrefix$id',
      sizeBytes: bytes.length,
      sha256: digest,
    );
  }

  Future<List<LocalAttachment>> list({
    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [_safeSegment(entityType), _safeSegment(entityId)],
      orderBy: 'created_at DESC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  Future<LocalAttachment?> byId({
    required String id,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(rows.single);
  }

  /// Browser blobs are already stored in the local database, so there is no
  /// legacy filesystem migration to perform.
  Future<void> migrateLegacyAttachments() async {}

  Future<Uint8List> readBytes(
    LocalAttachment attachment, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'id = ? AND entity_type = ? AND entity_id = ?',
      whereArgs: [attachment.id, attachment.entityType, attachment.entityId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('المرفق غير موجود في تخزين المتصفح.');
    final bytes = await _readRowBytes(rows.first);
    if (bytes.length != attachment.sizeBytes ||
        sha256.convert(bytes).toString() != attachment.sha256) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
    return Uint8List.fromList(bytes);
  }

  Future<void> delete(
    String id, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final db = await _database.database;
    await db.delete('attachments', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<int>> _readRowBytes(Map<String, Object?> row) async {
    final stored = row['relative_path']?.toString() ?? '';
    if (!stored.startsWith(_blobPrefix)) {
      throw const FormatException('المرفق محفوظ بصيغة نظام ملفات ولا يمكن قراءته في المتصفح.');
    }
    late final List<int> bytes;
    try {
      bytes = base64Decode(stored.substring(_blobPrefix.length));
    } on FormatException {
      throw const FormatException('بيانات المرفق المحلية غير صالحة.');
    }
    if (bytes.length != row['size_bytes'] ||
        sha256.convert(bytes).toString() != row['sha256']) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
    return bytes;
  }

  LocalAttachment _fromRow(Map<String, Object?> row) => LocalAttachment(
        id: row['id'].toString(),
        entityType: row['entity_type'].toString(),
        entityId: row['entity_id'].toString(),
        originalName: row['original_name'].toString(),
        path: '$_blobPrefix${row['id']}',
        sizeBytes: (row['size_bytes'] as num).toInt(),
        sha256: row['sha256'].toString(),
      );

  Future<void> _requireActiveUser(String actorId, String actorUsername) async {
    final db = await _database.database;
    final rows = await db.query(
      'app_users',
      columns: ['id'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('الحساب غير نشط أو لا يطابق المستخدم المسجل.');
  }

  Future<void> _requireOperator(String actorId, String actorUsername) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'app_users',
      columns: ['role'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty || !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('إضافة المرفقات وحذفها يتطلب حساب مدير أو فني نشط.');
    }
  }

  String _safeSegment(String value) {
    final safe = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
    if (safe.isEmpty || safe == '.' || safe == '..') {
      throw ArgumentError('قيمة مرجع غير صالحة.');
    }
    return safe;
  }

  String _safeFileName(String value) {
    final name = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_\-.\u0600-\u06FF]'), '_');
    return name.isEmpty ? 'attachment' : name;
  }
}
,
  );

  Future<List<LocalAttachment>> addFiles({
    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final type = _safeSegment(entityType);
    final entity = _safeSegment(entityId);
    final selection = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: true,
      dialogTitle: 'اختيار مرفقات محلية',
    );
    if (selection == null) return const [];

    final db = await _database.database;
    final saved = <LocalAttachment>[];
    for (final picked in selection.files) {
      final bytes = picked.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw StateError('تعذر قراءة محتوى الملف ${picked.name} من المتصفح.');
      }
      if (bytes.length > _maximumAttachmentBytes) {
        throw ArgumentError('حجم المرفق ${picked.name} يتجاوز 25 ميغابايت.');
      }
      final id = _uuid.v4();
      final digest = sha256.convert(bytes).toString();
      final safeName = _safeFileName(picked.name);
      final relative = _blobPrefix + base64Encode(bytes);
      await db.insert('attachments', {
        'id': id,
        'entity_type': type,
        'entity_id': entity,
        'original_name': safeName,
        'relative_path': relative,
        'mime_type': null,
        'size_bytes': bytes.length,
        'sha256': digest,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
      saved.add(LocalAttachment(
        id: id,
        entityType: type,
        entityId: entity,
        originalName: safeName,
        path: '$_blobPrefix$id',
        sizeBytes: bytes.length,
        sha256: digest,
      ));
    }
    return saved;
  }

  Future<LocalAttachment> importBytes({
    required String id,
    required String entityType,
    required String entityId,
    required String originalName,
    required String mimeType,
    required List<int> bytes,
    required String expectedSha256,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    if (!_uuidPattern.hasMatch(id) || bytes.isEmpty) {
      throw ArgumentError('A valid attachment UUID and non-empty content are required.');
    }
    if (bytes.length > _maximumAttachmentBytes ||
        sha256.convert(bytes).toString() != expectedSha256.toLowerCase()) {
      throw const FormatException('The downloaded attachment failed its size or SHA-256 verification.');
    }

    final type = _safeSegment(entityType);
    final entity = _safeSegment(entityId);
    final db = await _database.database;
    final existing = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    final name = _safeFileName(originalName);
    final digest = sha256.convert(bytes).toString();
    if (existing.isNotEmpty) {
      final row = existing.first;
      if (row['entity_type'] != type || row['entity_id'] != entity) {
        throw StateError('Attachment ID already belongs to a different record.');
      }
      if (row['sha256']?.toString().toLowerCase() != digest) {
        throw const FormatException('The existing browser attachment has a different SHA-256 digest.');
      }
      try {
        final current = await _readRowBytes(row);
        if (sha256.convert(current).toString() == digest) return _fromRow(row);
      } catch (_) {
        // A matching metadata row with a corrupt/missing blob is repaired
        // from the authenticated server bytes after their SHA-256 check.
      }
      await db.update(
        'attachments',
        {
          'original_name': name,
          'relative_path': _blobPrefix + base64Encode(bytes),
          'mime_type': mimeType,
          'size_bytes': bytes.length,
          'sha256': digest,
        },
        where: 'id = ? AND entity_type = ? AND entity_id = ?',
        whereArgs: [id, type, entity],
      );
      return LocalAttachment(
        id: id,
        entityType: type,
        entityId: entity,
        originalName: name,
        path: '$_blobPrefix$id',
        sizeBytes: bytes.length,
        sha256: digest,
      );
    }

    await db.insert('attachments', {
      'id': id,
      'entity_type': type,
      'entity_id': entity,
      'original_name': name,
      'relative_path': _blobPrefix + base64Encode(bytes),
      'mime_type': mimeType,
      'size_bytes': bytes.length,
      'sha256': digest,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.abort);
    return LocalAttachment(
      id: id,
      entityType: type,
      entityId: entity,
      originalName: name,
      path: '$_blobPrefix$id',
      sizeBytes: bytes.length,
      sha256: digest,
    );
  }

  Future<List<LocalAttachment>> list({
    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [_safeSegment(entityType), _safeSegment(entityId)],
      orderBy: 'created_at DESC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  Future<LocalAttachment?> byId({
    required String id,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(rows.single);
  }

  /// Browser blobs are already stored in the local database, so there is no
  /// legacy filesystem migration to perform.
  Future<void> migrateLegacyAttachments() async {}

  Future<Uint8List> readBytes(
    LocalAttachment attachment, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'id = ? AND entity_type = ? AND entity_id = ?',
      whereArgs: [attachment.id, attachment.entityType, attachment.entityId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('المرفق غير موجود في تخزين المتصفح.');
    final bytes = await _readRowBytes(rows.first);
    if (bytes.length != attachment.sizeBytes ||
        sha256.convert(bytes).toString() != attachment.sha256) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
    return Uint8List.fromList(bytes);
  }

  Future<void> delete(
    String id, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final db = await _database.database;
    await db.delete('attachments', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<int>> _readRowBytes(Map<String, Object?> row) async {
    final stored = row['relative_path']?.toString() ?? '';
    if (!stored.startsWith(_blobPrefix)) {
      throw const FormatException('المرفق محفوظ بصيغة نظام ملفات ولا يمكن قراءته في المتصفح.');
    }
    late final List<int> bytes;
    try {
      bytes = base64Decode(stored.substring(_blobPrefix.length));
    } on FormatException {
      throw const FormatException('بيانات المرفق المحلية غير صالحة.');
    }
    if (bytes.length != row['size_bytes'] ||
        sha256.convert(bytes).toString() != row['sha256']) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
    return bytes;
  }

  LocalAttachment _fromRow(Map<String, Object?> row) => LocalAttachment(
        id: row['id'].toString(),
        entityType: row['entity_type'].toString(),
        entityId: row['entity_id'].toString(),
        originalName: row['original_name'].toString(),
        path: '$_blobPrefix${row['id']}',
        sizeBytes: (row['size_bytes'] as num).toInt(),
        sha256: row['sha256'].toString(),
      );

  Future<void> _requireActiveUser(String actorId, String actorUsername) async {
    final db = await _database.database;
    final rows = await db.query(
      'app_users',
      columns: ['id'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('الحساب غير نشط أو لا يطابق المستخدم المسجل.');
  }

  Future<void> _requireOperator(String actorId, String actorUsername) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'app_users',
      columns: ['role'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty || !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('إضافة المرفقات وحذفها يتطلب حساب مدير أو فني نشط.');
    }
  }

  String _safeSegment(String value) {
    final safe = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
    if (safe.isEmpty || safe == '.' || safe == '..') {
      throw ArgumentError('قيمة مرجع غير صالحة.');
    }
    return safe;
  }

  String _safeFileName(String value) {
    final name = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_\-.\u0600-\u06FF]'), '_');
    return name.isEmpty ? 'attachment' : name;
  }
}
,
  );

  Future<List<LocalAttachment>> addFiles({
    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final type = _safeSegment(entityType);
    final entity = _safeSegment(entityId);
    final selection = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: true,
      dialogTitle: 'اختيار مرفقات محلية',
    );
    if (selection == null) return const [];

    final db = await _database.database;
    final saved = <LocalAttachment>[];
    for (final picked in selection.files) {
      final bytes = picked.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw StateError('تعذر قراءة محتوى الملف ${picked.name} من المتصفح.');
      }
      if (bytes.length > _maximumAttachmentBytes) {
        throw ArgumentError('حجم المرفق ${picked.name} يتجاوز 25 ميغابايت.');
      }
      final id = _uuid.v4();
      final digest = sha256.convert(bytes).toString();
      final safeName = _safeFileName(picked.name);
      final relative = _blobPrefix + base64Encode(bytes);
      await db.insert('attachments', {
        'id': id,
        'entity_type': type,
        'entity_id': entity,
        'original_name': safeName,
        'relative_path': relative,
        'mime_type': null,
        'size_bytes': bytes.length,
        'sha256': digest,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
      saved.add(LocalAttachment(
        id: id,
        entityType: type,
        entityId: entity,
        originalName: safeName,
        path: '$_blobPrefix$id',
        sizeBytes: bytes.length,
        sha256: digest,
      ));
    }
    return saved;
  }

  Future<LocalAttachment> importBytes({
    required String id,
    required String entityType,
    required String entityId,
    required String originalName,
    required String mimeType,
    required List<int> bytes,
    required String expectedSha256,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    if (id.trim().isEmpty || bytes.isEmpty) {
      throw ArgumentError('Attachment ID and content are required.');
    }
    if (bytes.length > _maximumAttachmentBytes ||
        sha256.convert(bytes).toString() != expectedSha256.toLowerCase()) {
      throw const FormatException('The downloaded attachment failed its size or SHA-256 verification.');
    }

    final type = _safeSegment(entityType);
    final entity = _safeSegment(entityId);
    final db = await _database.database;
    final existing = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    final name = _safeFileName(originalName);
    final digest = sha256.convert(bytes).toString();
    if (existing.isNotEmpty) {
      final row = existing.first;
      if (row['entity_type'] != type || row['entity_id'] != entity) {
        throw StateError('Attachment ID already belongs to a different record.');
      }
      if (row['sha256']?.toString().toLowerCase() != digest) {
        throw const FormatException('The existing browser attachment has a different SHA-256 digest.');
      }
      try {
        final current = await _readRowBytes(row);
        if (sha256.convert(current).toString() == digest) return _fromRow(row);
      } catch (_) {
        // A matching metadata row with a corrupt/missing blob is repaired
        // from the authenticated server bytes after their SHA-256 check.
      }
      await db.update(
        'attachments',
        {
          'original_name': name,
          'relative_path': _blobPrefix + base64Encode(bytes),
          'mime_type': mimeType,
          'size_bytes': bytes.length,
          'sha256': digest,
        },
        where: 'id = ? AND entity_type = ? AND entity_id = ?',
        whereArgs: [id, type, entity],
      );
      return LocalAttachment(
        id: id,
        entityType: type,
        entityId: entity,
        originalName: name,
        path: '$_blobPrefix$id',
        sizeBytes: bytes.length,
        sha256: digest,
      );
    }

    await db.insert('attachments', {
      'id': id,
      'entity_type': type,
      'entity_id': entity,
      'original_name': name,
      'relative_path': _blobPrefix + base64Encode(bytes),
      'mime_type': mimeType,
      'size_bytes': bytes.length,
      'sha256': digest,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.abort);
    return LocalAttachment(
      id: id,
      entityType: type,
      entityId: entity,
      originalName: name,
      path: '$_blobPrefix$id',
      sizeBytes: bytes.length,
      sha256: digest,
    );
  }

  Future<List<LocalAttachment>> list({
    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [_safeSegment(entityType), _safeSegment(entityId)],
      orderBy: 'created_at DESC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  Future<LocalAttachment?> byId({
    required String id,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(rows.single);
  }

  /// Browser blobs are already stored in the local database, so there is no
  /// legacy filesystem migration to perform.
  Future<void> migrateLegacyAttachments() async {}

  Future<Uint8List> readBytes(
    LocalAttachment attachment, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'id = ? AND entity_type = ? AND entity_id = ?',
      whereArgs: [attachment.id, attachment.entityType, attachment.entityId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('المرفق غير موجود في تخزين المتصفح.');
    final bytes = await _readRowBytes(rows.first);
    if (bytes.length != attachment.sizeBytes ||
        sha256.convert(bytes).toString() != attachment.sha256) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
    return Uint8List.fromList(bytes);
  }

  Future<void> delete(
    String id, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final db = await _database.database;
    await db.delete('attachments', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<int>> _readRowBytes(Map<String, Object?> row) async {
    final stored = row['relative_path']?.toString() ?? '';
    if (!stored.startsWith(_blobPrefix)) {
      throw const FormatException('المرفق محفوظ بصيغة نظام ملفات ولا يمكن قراءته في المتصفح.');
    }
    late final List<int> bytes;
    try {
      bytes = base64Decode(stored.substring(_blobPrefix.length));
    } on FormatException {
      throw const FormatException('بيانات المرفق المحلية غير صالحة.');
    }
    if (bytes.length != row['size_bytes'] ||
        sha256.convert(bytes).toString() != row['sha256']) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
    return bytes;
  }

  LocalAttachment _fromRow(Map<String, Object?> row) => LocalAttachment(
        id: row['id'].toString(),
        entityType: row['entity_type'].toString(),
        entityId: row['entity_id'].toString(),
        originalName: row['original_name'].toString(),
        path: '$_blobPrefix${row['id']}',
        sizeBytes: (row['size_bytes'] as num).toInt(),
        sha256: row['sha256'].toString(),
      );

  Future<void> _requireActiveUser(String actorId, String actorUsername) async {
    final db = await _database.database;
    final rows = await db.query(
      'app_users',
      columns: ['id'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('الحساب غير نشط أو لا يطابق المستخدم المسجل.');
  }

  Future<void> _requireOperator(String actorId, String actorUsername) async {
    await _requireActiveUser(actorId, actorUsername);
    final db = await _database.database;
    final rows = await db.query(
      'app_users',
      columns: ['role'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty || !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('إضافة المرفقات وحذفها يتطلب حساب مدير أو فني نشط.');
    }
  }

  String _safeSegment(String value) {
    final safe = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
    if (safe.isEmpty || safe == '.' || safe == '..') {
      throw ArgumentError('قيمة مرجع غير صالحة.');
    }
    return safe;
  }

  String _safeFileName(String value) {
    final name = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_\-.\u0600-\u06FF]'), '_');
    return name.isEmpty ? 'attachment' : name;
  }
}
