import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'local_attachment_crypto.dart';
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

/// Stores attachment files locally. Windows stores their bytes as
/// AES-256-GCM ciphertext derived from the local database key.
class LocalAttachmentService {
  LocalAttachmentService({
    LocalDatabase? database,
    Future<Directory> Function()? supportDirectoryProvider,
  })  : _database = database ?? LocalDatabase.instance,
        _supportDirectoryProvider =
            supportDirectoryProvider ?? getApplicationSupportDirectory;

  final LocalDatabase _database;
  final Future<Directory> Function() _supportDirectoryProvider;
  static const _uuid = Uuid();
  static const int _maximumAttachmentBytes = 25 * 1024 * 1024;
  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );

  Future<Directory> _supportDirectory() => _supportDirectoryProvider();

  Future<List<LocalAttachment>> addFiles({

    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    if (entityType.trim().isEmpty || entityId.trim().isEmpty) {
      throw ArgumentError('نوع السجل ومعرّفه مطلوبان.');
    }
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: false,
      dialogTitle: 'اختيار مرفقات محلية',
    );
    if (result == null) return const [];

    final root = await _supportDirectory();
    final safeType = _safeSegment(entityType);
    final safeId = _safeSegment(entityId);
    final folder = Directory(p.join(root.path, 'attachments', safeType, safeId));
    await folder.create(recursive: true);

    final db = await _database.database;
    final key = await _readEncryptionKeyIfEnabled();
    final saved = <LocalAttachment>[];
    for (final picked in result.files) {
      final sourcePath = picked.path;
      if (sourcePath == null) continue;
      final source = File(sourcePath);
      if (!await source.exists()) continue;
      if (await source.length() > _maximumAttachmentBytes) {
        throw ArgumentError('حجم المرفق ${picked.name} يتجاوز 25 ميغابايت.');
      }

      final id = _uuid.v4();
      final safeName = _safeFileName(picked.name);
      final storedName = '${id}_${safeName}';
      final destination = File(p.join(folder.path, storedName));
      final clearBytes = await source.readAsBytes();
      final storedBytes = key == null
          ? clearBytes
          : await LocalAttachmentCrypto.encrypt(clearBytes, databaseKey: key);
      await destination.writeAsBytes(storedBytes, flush: true);
      final digest = sha256.convert(clearBytes).toString();
      final relative = p.relative(destination.path, from: root.path);
      final item = LocalAttachment(
        id: id,
        entityType: safeType,
        entityId: safeId,
        originalName: picked.name,
        path: destination.path,
        sizeBytes: clearBytes.length,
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
          'size_bytes': clearBytes.length,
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

  /// Imports a verified server attachment into the local attachment vault.
  /// The same attachment UUID is retained across devices; local encryption and
  /// integrity metadata are applied before the local DB row is committed.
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
    if (!_uuidPattern.hasMatch(id) ||
        entityType.trim().isEmpty || entityId.trim().isEmpty) {
      throw ArgumentError('A valid attachment UUID and entity reference are required.');
    }
    if (bytes.isEmpty || bytes.length > _maximumAttachmentBytes) {
      throw ArgumentError('Attachment content must be between 1 byte and 25 megabytes.');
    }
    if (sha256.convert(bytes).toString() != expectedSha256.toLowerCase()) {
      throw const FormatException('The downloaded attachment failed its SHA-256 verification.');
    }

    final safeType = _safeSegment(entityType);
    final safeId = _safeSegment(entityId);
    final safeName = _safeFileName(originalName);
    final root = await _supportDirectory();
    final folder = Directory(p.join(root.path, 'attachments', safeType, safeId));
    await folder.create(recursive: true);
    final destination = File(p.join(folder.path, '${id}_$safeName'));
    final relative = p.relative(destination.path, from: root.path);
    final digest = sha256.convert(bytes).toString();
    final db = await _database.database;

    final existing = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final row = existing.single;
      if (row['entity_type'] != safeType || row['entity_id'] != safeId) {
        throw StateError('Attachment ID already belongs to a different record.');
      }
      if (row['sha256']?.toString().toLowerCase() != digest) {
        throw const FormatException('The existing local attachment has a different SHA-256 digest.');
      }

      // A matching metadata row can outlive its file (disk cleanup, interrupted
      // restore or corruption). Verify the current bytes first; repair only
      // when the server copy has the same authenticated digest.
      final oldRelative = row['relative_path']?.toString() ?? '';
      final oldPath = p.normalize(p.join(root.path, oldRelative));
      if (oldRelative.isNotEmpty && p.isWithin(root.path, oldPath)) {
        final current = LocalAttachment(
          id: id,
          entityType: safeType,
          entityId: safeId,
          originalName: row['original_name']?.toString() ?? safeName,
          path: oldPath,
          sizeBytes: (row['size_bytes'] as num).toInt(),
          sha256: row['sha256'].toString(),
        );
        try {
          final currentBytes = await readBytes(
            current,
            actorId: actorId,
            actorUsername: actorUsername,
          );
          if (sha256.convert(currentBytes).toString() == digest) return current;
        } catch (_) {
          // Continue to verified replacement from the central copy below.
        }
      }

      final key = await _readEncryptionKeyIfEnabled();
      final storedBytes = key == null
          ? Uint8List.fromList(bytes)
          : await LocalAttachmentCrypto.encrypt(bytes, databaseKey: key);
      final temporary = File('${destination.path}.${_uuid.v4()}.restore');
      final backup = File('${destination.path}.${_uuid.v4()}.backup');
      await temporary.writeAsBytes(storedBytes, flush: true);
      var backedUp = false;
      try {
        if (await destination.exists()) {
          await destination.rename(backup.path);
          backedUp = true;
        }
        await temporary.rename(destination.path);
        await db.update(
          'attachments',
          {
            'original_name': safeName,
            'relative_path': relative,
            'mime_type': mimeType,
            'size_bytes': bytes.length,
            'sha256': digest,
          },
          where: 'id = ? AND entity_type = ? AND entity_id = ?',
          whereArgs: [id, safeType, safeId],
        );
        if (backedUp && await backup.exists()) await backup.delete();
        if (oldRelative.isNotEmpty && oldPath != destination.path &&
            p.isWithin(root.path, oldPath)) {
          final stale = File(oldPath);
          if (await stale.exists()) await stale.delete();
        }
      } catch (_) {
        if (await destination.exists()) await destination.delete();
        if (backedUp && await backup.exists()) await backup.rename(destination.path);
        rethrow;
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }

      return LocalAttachment(
        id: id,
        entityType: safeType,
        entityId: safeId,
        originalName: safeName,
        path: destination.path,
        sizeBytes: bytes.length,
        sha256: digest,
      );
    }

    final key = await _readEncryptionKeyIfEnabled();
    final storedBytes = key == null
        ? Uint8List.fromList(bytes)
        : await LocalAttachmentCrypto.encrypt(bytes, databaseKey: key);
    await destination.writeAsBytes(storedBytes, flush: true);
    try {
      await db.insert('attachments', {
        'id': id,
        'entity_type': safeType,
        'entity_id': safeId,
        'original_name': safeName,
        'relative_path': relative,
        'mime_type': mimeType,
        'size_bytes': bytes.length,
        'sha256': digest,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
    } catch (_) {
      if (await destination.exists()) await destination.delete();
      rethrow;
    }

    return LocalAttachment(
      id: id,
      entityType: safeType,
      entityId: safeId,
      originalName: safeName,
      path: destination.path,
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
    final root = await _supportDirectory();
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [_safeSegment(entityType), _safeSegment(entityId)],
      orderBy: 'created_at DESC',
    );
    final key = await _readEncryptionKeyIfEnabled();
    final items = <LocalAttachment>[];
    for (final row in rows) {
      final relative = row['relative_path'] as String;
      final absolute = p.normalize(p.join(root.path, relative));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
      }
      if (key != null) {
        await _ensureEncrypted(
          File(absolute),
          key,
          expectedSize: row['size_bytes'] as int,
          expectedSha256: row['sha256'] as String,
        );
      }
      items.add(LocalAttachment(
        id: row['id'] as String,
        entityType: row['entity_type'] as String,
        entityId: row['entity_id'] as String,
        originalName: row['original_name'] as String,
        path: absolute,
        sizeBytes: row['size_bytes'] as int,
        sha256: row['sha256'] as String,
      ));
    }
    return items;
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
    if (rows.isEmpty) return null;

    final row = rows.single;
    final relative = (row['relative_path'] as String).replaceAll('\\', '/');
    if (relative.isEmpty ||
        relative.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
    }
    final root = await _supportDirectory();
    final absolute = p.normalize(p.join(root.path, relative));
    if (!p.isWithin(root.path, absolute)) {
      throw const FormatException('مسار مرفق خارج مجلد البيانات المحلي.');
    }
    return LocalAttachment(
      id: row['id'] as String,
      entityType: row['entity_type'] as String,
      entityId: row['entity_id'] as String,
      originalName: row['original_name'] as String,
      path: absolute,
      sizeBytes: (row['size_bytes'] as num).toInt(),
      sha256: row['sha256'] as String,
    );
  }

  /// Migrates all legacy plaintext attachment files before the workspace or
  /// a backup is allowed to use them on an encrypted Windows installation.
  Future<void> migrateLegacyAttachments() async {
    if (!_database.encryptionEnabled) return;
    final key = await _database.readEncryptionKey();
    if (key == null) {
      throw StateError('مفتاح تشفير المرفقات غير متاح؛ أُوقف ترحيل المرفقات.');
    }
    final root = await _supportDirectory();
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      columns: ['relative_path', 'size_bytes', 'sha256'],
    );
    for (final row in rows) {
      final relative = (row['relative_path'] as String).replaceAll('\\', '/');
      if (relative.isEmpty ||
          !relative.startsWith('attachments/') ||
          relative.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
        throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
      }
      final absolute = p.normalize(p.join(root.path, relative));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('مسار مرفق خارج مجلد البيانات المحلي.');
      }
      await _ensureEncrypted(
        File(absolute),
        key,
        expectedSize: row['size_bytes'] as int,
        expectedSha256: row['sha256'] as String,
      );
    }
  }

  /// Reads and authenticates an attachment without exposing plaintext at rest.
  Future<Uint8List> readBytes(
    LocalAttachment attachment, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final file = File(attachment.path);
    if (!await file.exists()) {
      throw const FileSystemException('ملف المرفق غير موجود.');
    }
    final key = await _readEncryptionKeyIfEnabled();
    if (key != null) {
      await _ensureEncrypted(
        file,
        key,
        expectedSize: attachment.sizeBytes,
        expectedSha256: attachment.sha256,
      );
    }
    final stored = await file.readAsBytes();
    final clear = LocalAttachmentCrypto.isEncrypted(stored)
        ? await LocalAttachmentCrypto.decrypt(
            stored,
            databaseKey: key ?? '',
          )
        : stored;
    _validateClearBytes(
      clear,
      expectedSize: attachment.sizeBytes,
      expectedSha256: attachment.sha256,
    );
    return Uint8List.fromList(clear);
  }

  Future<void> delete(
    String id, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final root = await _supportDirectory();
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
    for (final suffix in ['.encrypted-staging', '.plaintext-recovery']) {
      final sidecar = File('$absolute$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
  }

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
    if (rows.isEmpty ||
        !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('إضافة المرفقات وحذفها يتطلب حساب مدير أو فني نشط.');
    }
  }

  Future<String?> _readEncryptionKeyIfEnabled() async {
    if (!_database.encryptionEnabled) return null;
    final key = await _database.readEncryptionKey();
    if (key == null) {
      throw StateError('مفتاح تشفير المرفقات غير متاح.');
    }
    return key;
  }

  Future<void> _ensureEncrypted(
    File file,
    String key, {
    required int expectedSize,
    required String expectedSha256,
  }) async {
    final staging = File('${file.path}.encrypted-staging');
    final recovery = File('${file.path}.plaintext-recovery');

    if (!await file.exists()) {
      if (await staging.exists() &&
          await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
        await staging.rename(file.path);
        if (await recovery.exists()) await recovery.delete();
        return;
      }
      if (await recovery.exists()) {
        await recovery.rename(file.path);
      } else {
        throw const FileSystemException('ملف مرفق مفقود ولا توجد نسخة استرداد.');
      }
    }

    final currentBytes = await file.readAsBytes();
    if (LocalAttachmentCrypto.isEncrypted(currentBytes)) {
      final clear = await LocalAttachmentCrypto.decrypt(currentBytes, databaseKey: key);
      _validateClearBytes(
        clear,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      if (await recovery.exists()) await recovery.delete();
      if (await staging.exists()) await staging.delete();
      return;
    }

    _validateClearBytes(
      currentBytes,
      expectedSize: expectedSize,
      expectedSha256: expectedSha256,
    );

    if (await recovery.exists()) {
      final previous = await recovery.readAsBytes();
      _validateClearBytes(
        previous,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      await recovery.delete();
    }

    if (await staging.exists() &&
        !await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
      await staging.delete();
    }
    if (!await staging.exists()) {
      final encrypted = await LocalAttachmentCrypto.encrypt(
        currentBytes,
        databaseKey: key,
      );
      await staging.writeAsBytes(encrypted, flush: true);
    }
    if (!await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
      throw StateError('فشل التحقق من المرفق المشفر المرحلي؛ لم يتم تغيير الملف الأصلي.');
    }

    await file.rename(recovery.path);
    try {
      await staging.rename(file.path);
      if (!await _isValidEncrypted(file, key, expectedSize, expectedSha256)) {
        throw StateError('فشل التحقق من المرفق بعد تثبيت التشفير.');
      }
      await recovery.delete();
    } catch (_) {
      if (await file.exists()) await file.delete();
      if (await recovery.exists()) await recovery.rename(file.path);
      rethrow;
    }
  }

  Future<bool> _isValidEncrypted(
    File file,
    String key,
    int expectedSize,
    String expectedSha256,
  ) async {
    if (!await file.exists()) return false;
    try {
      final stored = await file.readAsBytes();
      if (!LocalAttachmentCrypto.isEncrypted(stored)) return false;
      final clear = await LocalAttachmentCrypto.decrypt(stored, databaseKey: key);
      _validateClearBytes(
        clear,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void _validateClearBytes(
    List<int> bytes, {
    required int expectedSize,
    required String expectedSha256,
  }) {
    if (bytes.length != expectedSize ||
        sha256.convert(bytes).toString() != expectedSha256) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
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
,
  );

  Future<Directory> _supportDirectory() => _supportDirectoryProvider();

  Future<List<LocalAttachment>> addFiles({
    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    if (entityType.trim().isEmpty || entityId.trim().isEmpty) {
      throw ArgumentError('نوع السجل ومعرّفه مطلوبان.');
    }
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: false,
      dialogTitle: 'اختيار مرفقات محلية',
    );
    if (result == null) return const [];

    final root = await _supportDirectory();
    final safeType = _safeSegment(entityType);
    final safeId = _safeSegment(entityId);
    final folder = Directory(p.join(root.path, 'attachments', safeType, safeId));
    await folder.create(recursive: true);

    final db = await _database.database;
    final key = await _readEncryptionKeyIfEnabled();
    final saved = <LocalAttachment>[];
    for (final picked in result.files) {
      final sourcePath = picked.path;
      if (sourcePath == null) continue;
      final source = File(sourcePath);
      if (!await source.exists()) continue;

      final id = _uuid.v4();
      final safeName = _safeFileName(picked.name);
      final storedName = '${id}_${safeName}';
      final destination = File(p.join(folder.path, storedName));
      final clearBytes = await source.readAsBytes();
      final storedBytes = key == null
          ? clearBytes
          : await LocalAttachmentCrypto.encrypt(clearBytes, databaseKey: key);
      await destination.writeAsBytes(storedBytes, flush: true);
      final digest = sha256.convert(clearBytes).toString();
      final relative = p.relative(destination.path, from: root.path);
      final item = LocalAttachment(
        id: id,
        entityType: safeType,
        entityId: safeId,
        originalName: picked.name,
        path: destination.path,
        sizeBytes: clearBytes.length,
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
          'size_bytes': clearBytes.length,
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

  /// Imports a verified server attachment into the local attachment vault.
  /// The same attachment UUID is retained across devices; local encryption and
  /// integrity metadata are applied before the local DB row is committed.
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
    if (id.trim().isEmpty || entityType.trim().isEmpty || entityId.trim().isEmpty) {
      throw ArgumentError('Attachment ID and entity reference are required.');
    }
    if (bytes.isEmpty || sha256.convert(bytes).toString() != expectedSha256.toLowerCase()) {
      throw const FormatException('The downloaded attachment failed its SHA-256 verification.');
    }

    final safeType = _safeSegment(entityType);
    final safeId = _safeSegment(entityId);
    final safeName = _safeFileName(originalName);
    final root = await _supportDirectory();
    final folder = Directory(p.join(root.path, 'attachments', safeType, safeId));
    await folder.create(recursive: true);
    final destination = File(p.join(folder.path, '${id}_$safeName'));
    final relative = p.relative(destination.path, from: root.path);
    final digest = sha256.convert(bytes).toString();
    final db = await _database.database;

    final existing = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final row = existing.single;
      if (row['entity_type'] != safeType || row['entity_id'] != safeId) {
        throw StateError('Attachment ID already belongs to a different record.');
      }
      if (row['sha256']?.toString().toLowerCase() != digest) {
        throw const FormatException('The existing local attachment has a different SHA-256 digest.');
      }

      // A matching metadata row can outlive its file (disk cleanup, interrupted
      // restore or corruption). Verify the current bytes first; repair only
      // when the server copy has the same authenticated digest.
      final oldRelative = row['relative_path']?.toString() ?? '';
      final oldPath = p.normalize(p.join(root.path, oldRelative));
      if (oldRelative.isNotEmpty && p.isWithin(root.path, oldPath)) {
        final current = LocalAttachment(
          id: id,
          entityType: safeType,
          entityId: safeId,
          originalName: row['original_name']?.toString() ?? safeName,
          path: oldPath,
          sizeBytes: (row['size_bytes'] as num).toInt(),
          sha256: row['sha256'].toString(),
        );
        try {
          final currentBytes = await readBytes(
            current,
            actorId: actorId,
            actorUsername: actorUsername,
          );
          if (sha256.convert(currentBytes).toString() == digest) return current;
        } catch (_) {
          // Continue to verified replacement from the central copy below.
        }
      }

      final key = await _readEncryptionKeyIfEnabled();
      final storedBytes = key == null
          ? Uint8List.fromList(bytes)
          : await LocalAttachmentCrypto.encrypt(bytes, databaseKey: key);
      final temporary = File('${destination.path}.${_uuid.v4()}.restore');
      final backup = File('${destination.path}.${_uuid.v4()}.backup');
      await temporary.writeAsBytes(storedBytes, flush: true);
      var backedUp = false;
      try {
        if (await destination.exists()) {
          await destination.rename(backup.path);
          backedUp = true;
        }
        await temporary.rename(destination.path);
        await db.update(
          'attachments',
          {
            'original_name': safeName,
            'relative_path': relative,
            'mime_type': mimeType,
            'size_bytes': bytes.length,
            'sha256': digest,
          },
          where: 'id = ? AND entity_type = ? AND entity_id = ?',
          whereArgs: [id, safeType, safeId],
        );
        if (backedUp && await backup.exists()) await backup.delete();
        if (oldRelative.isNotEmpty && oldPath != destination.path &&
            p.isWithin(root.path, oldPath)) {
          final stale = File(oldPath);
          if (await stale.exists()) await stale.delete();
        }
      } catch (_) {
        if (await destination.exists()) await destination.delete();
        if (backedUp && await backup.exists()) await backup.rename(destination.path);
        rethrow;
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }

      return LocalAttachment(
        id: id,
        entityType: safeType,
        entityId: safeId,
        originalName: safeName,
        path: destination.path,
        sizeBytes: bytes.length,
        sha256: digest,
      );
    }

    final key = await _readEncryptionKeyIfEnabled();
    final storedBytes = key == null
        ? Uint8List.fromList(bytes)
        : await LocalAttachmentCrypto.encrypt(bytes, databaseKey: key);
    await destination.writeAsBytes(storedBytes, flush: true);
    try {
      await db.insert('attachments', {
        'id': id,
        'entity_type': safeType,
        'entity_id': safeId,
        'original_name': safeName,
        'relative_path': relative,
        'mime_type': mimeType,
        'size_bytes': bytes.length,
        'sha256': digest,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
    } catch (_) {
      if (await destination.exists()) await destination.delete();
      rethrow;
    }

    return LocalAttachment(
      id: id,
      entityType: safeType,
      entityId: safeId,
      originalName: safeName,
      path: destination.path,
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
    final root = await _supportDirectory();
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [_safeSegment(entityType), _safeSegment(entityId)],
      orderBy: 'created_at DESC',
    );
    final key = await _readEncryptionKeyIfEnabled();
    final items = <LocalAttachment>[];
    for (final row in rows) {
      final relative = row['relative_path'] as String;
      final absolute = p.normalize(p.join(root.path, relative));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
      }
      if (key != null) {
        await _ensureEncrypted(
          File(absolute),
          key,
          expectedSize: row['size_bytes'] as int,
          expectedSha256: row['sha256'] as String,
        );
      }
      items.add(LocalAttachment(
        id: row['id'] as String,
        entityType: row['entity_type'] as String,
        entityId: row['entity_id'] as String,
        originalName: row['original_name'] as String,
        path: absolute,
        sizeBytes: row['size_bytes'] as int,
        sha256: row['sha256'] as String,
      ));
    }
    return items;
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
    if (rows.isEmpty) return null;

    final row = rows.single;
    final relative = (row['relative_path'] as String).replaceAll('\\', '/');
    if (relative.isEmpty ||
        relative.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
    }
    final root = await _supportDirectory();
    final absolute = p.normalize(p.join(root.path, relative));
    if (!p.isWithin(root.path, absolute)) {
      throw const FormatException('مسار مرفق خارج مجلد البيانات المحلي.');
    }
    return LocalAttachment(
      id: row['id'] as String,
      entityType: row['entity_type'] as String,
      entityId: row['entity_id'] as String,
      originalName: row['original_name'] as String,
      path: absolute,
      sizeBytes: (row['size_bytes'] as num).toInt(),
      sha256: row['sha256'] as String,
    );
  }

  /// Migrates all legacy plaintext attachment files before the workspace or
  /// a backup is allowed to use them on an encrypted Windows installation.
  Future<void> migrateLegacyAttachments() async {
    if (!_database.encryptionEnabled) return;
    final key = await _database.readEncryptionKey();
    if (key == null) {
      throw StateError('مفتاح تشفير المرفقات غير متاح؛ أُوقف ترحيل المرفقات.');
    }
    final root = await _supportDirectory();
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      columns: ['relative_path', 'size_bytes', 'sha256'],
    );
    for (final row in rows) {
      final relative = (row['relative_path'] as String).replaceAll('\\', '/');
      if (relative.isEmpty ||
          !relative.startsWith('attachments/') ||
          relative.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
        throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
      }
      final absolute = p.normalize(p.join(root.path, relative));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('مسار مرفق خارج مجلد البيانات المحلي.');
      }
      await _ensureEncrypted(
        File(absolute),
        key,
        expectedSize: row['size_bytes'] as int,
        expectedSha256: row['sha256'] as String,
      );
    }
  }

  /// Reads and authenticates an attachment without exposing plaintext at rest.
  Future<Uint8List> readBytes(
    LocalAttachment attachment, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final file = File(attachment.path);
    if (!await file.exists()) {
      throw const FileSystemException('ملف المرفق غير موجود.');
    }
    final key = await _readEncryptionKeyIfEnabled();
    if (key != null) {
      await _ensureEncrypted(
        file,
        key,
        expectedSize: attachment.sizeBytes,
        expectedSha256: attachment.sha256,
      );
    }
    final stored = await file.readAsBytes();
    final clear = LocalAttachmentCrypto.isEncrypted(stored)
        ? await LocalAttachmentCrypto.decrypt(
            stored,
            databaseKey: key ?? '',
          )
        : stored;
    _validateClearBytes(
      clear,
      expectedSize: attachment.sizeBytes,
      expectedSha256: attachment.sha256,
    );
    return Uint8List.fromList(clear);
  }

  Future<void> delete(
    String id, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final root = await _supportDirectory();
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
    for (final suffix in ['.encrypted-staging', '.plaintext-recovery']) {
      final sidecar = File('$absolute$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
  }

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
    if (rows.isEmpty ||
        !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('إضافة المرفقات وحذفها يتطلب حساب مدير أو فني نشط.');
    }
  }

  Future<String?> _readEncryptionKeyIfEnabled() async {
    if (!_database.encryptionEnabled) return null;
    final key = await _database.readEncryptionKey();
    if (key == null) {
      throw StateError('مفتاح تشفير المرفقات غير متاح.');
    }
    return key;
  }

  Future<void> _ensureEncrypted(
    File file,
    String key, {
    required int expectedSize,
    required String expectedSha256,
  }) async {
    final staging = File('${file.path}.encrypted-staging');
    final recovery = File('${file.path}.plaintext-recovery');

    if (!await file.exists()) {
      if (await staging.exists() &&
          await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
        await staging.rename(file.path);
        if (await recovery.exists()) await recovery.delete();
        return;
      }
      if (await recovery.exists()) {
        await recovery.rename(file.path);
      } else {
        throw const FileSystemException('ملف مرفق مفقود ولا توجد نسخة استرداد.');
      }
    }

    final currentBytes = await file.readAsBytes();
    if (LocalAttachmentCrypto.isEncrypted(currentBytes)) {
      final clear = await LocalAttachmentCrypto.decrypt(currentBytes, databaseKey: key);
      _validateClearBytes(
        clear,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      if (await recovery.exists()) await recovery.delete();
      if (await staging.exists()) await staging.delete();
      return;
    }

    _validateClearBytes(
      currentBytes,
      expectedSize: expectedSize,
      expectedSha256: expectedSha256,
    );

    if (await recovery.exists()) {
      final previous = await recovery.readAsBytes();
      _validateClearBytes(
        previous,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      await recovery.delete();
    }

    if (await staging.exists() &&
        !await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
      await staging.delete();
    }
    if (!await staging.exists()) {
      final encrypted = await LocalAttachmentCrypto.encrypt(
        currentBytes,
        databaseKey: key,
      );
      await staging.writeAsBytes(encrypted, flush: true);
    }
    if (!await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
      throw StateError('فشل التحقق من المرفق المشفر المرحلي؛ لم يتم تغيير الملف الأصلي.');
    }

    await file.rename(recovery.path);
    try {
      await staging.rename(file.path);
      if (!await _isValidEncrypted(file, key, expectedSize, expectedSha256)) {
        throw StateError('فشل التحقق من المرفق بعد تثبيت التشفير.');
      }
      await recovery.delete();
    } catch (_) {
      if (await file.exists()) await file.delete();
      if (await recovery.exists()) await recovery.rename(file.path);
      rethrow;
    }
  }

  Future<bool> _isValidEncrypted(
    File file,
    String key,
    int expectedSize,
    String expectedSha256,
  ) async {
    if (!await file.exists()) return false;
    try {
      final stored = await file.readAsBytes();
      if (!LocalAttachmentCrypto.isEncrypted(stored)) return false;
      final clear = await LocalAttachmentCrypto.decrypt(stored, databaseKey: key);
      _validateClearBytes(
        clear,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void _validateClearBytes(
    List<int> bytes, {
    required int expectedSize,
    required String expectedSha256,
  }) {
    if (bytes.length != expectedSize ||
        sha256.convert(bytes).toString() != expectedSha256) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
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
,
  );

  Future<Directory> _supportDirectory() => _supportDirectoryProvider();

  Future<List<LocalAttachment>> addFiles({
    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    if (entityType.trim().isEmpty || entityId.trim().isEmpty) {
      throw ArgumentError('نوع السجل ومعرّفه مطلوبان.');
    }
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: false,
      dialogTitle: 'اختيار مرفقات محلية',
    );
    if (result == null) return const [];

    final root = await _supportDirectory();
    final safeType = _safeSegment(entityType);
    final safeId = _safeSegment(entityId);
    final folder = Directory(p.join(root.path, 'attachments', safeType, safeId));
    await folder.create(recursive: true);

    final db = await _database.database;
    final key = await _readEncryptionKeyIfEnabled();
    final saved = <LocalAttachment>[];
    for (final picked in result.files) {
      final sourcePath = picked.path;
      if (sourcePath == null) continue;
      final source = File(sourcePath);
      if (!await source.exists()) continue;
      if (await source.length() > _maximumAttachmentBytes) {
        throw ArgumentError('حجم المرفق ${picked.name} يتجاوز 25 ميغابايت.');
      }

      final id = _uuid.v4();
      final safeName = _safeFileName(picked.name);
      final storedName = '${id}_${safeName}';
      final destination = File(p.join(folder.path, storedName));
      final clearBytes = await source.readAsBytes();
      final storedBytes = key == null
          ? clearBytes
          : await LocalAttachmentCrypto.encrypt(clearBytes, databaseKey: key);
      await destination.writeAsBytes(storedBytes, flush: true);
      final digest = sha256.convert(clearBytes).toString();
      final relative = p.relative(destination.path, from: root.path);
      final item = LocalAttachment(
        id: id,
        entityType: safeType,
        entityId: safeId,
        originalName: picked.name,
        path: destination.path,
        sizeBytes: clearBytes.length,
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
          'size_bytes': clearBytes.length,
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

  /// Imports a verified server attachment into the local attachment vault.
  /// The same attachment UUID is retained across devices; local encryption and
  /// integrity metadata are applied before the local DB row is committed.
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
    if (!_uuidPattern.hasMatch(id) ||
        entityType.trim().isEmpty || entityId.trim().isEmpty) {
      throw ArgumentError('A valid attachment UUID and entity reference are required.');
    }
    if (bytes.isEmpty || bytes.length > _maximumAttachmentBytes) {
      throw ArgumentError('Attachment content must be between 1 byte and 25 megabytes.');
    }
    if (sha256.convert(bytes).toString() != expectedSha256.toLowerCase()) {
      throw const FormatException('The downloaded attachment failed its SHA-256 verification.');
    }

    final safeType = _safeSegment(entityType);
    final safeId = _safeSegment(entityId);
    final safeName = _safeFileName(originalName);
    final root = await _supportDirectory();
    final folder = Directory(p.join(root.path, 'attachments', safeType, safeId));
    await folder.create(recursive: true);
    final destination = File(p.join(folder.path, '${id}_$safeName'));
    final relative = p.relative(destination.path, from: root.path);
    final digest = sha256.convert(bytes).toString();
    final db = await _database.database;

    final existing = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final row = existing.single;
      if (row['entity_type'] != safeType || row['entity_id'] != safeId) {
        throw StateError('Attachment ID already belongs to a different record.');
      }
      if (row['sha256']?.toString().toLowerCase() != digest) {
        throw const FormatException('The existing local attachment has a different SHA-256 digest.');
      }

      // A matching metadata row can outlive its file (disk cleanup, interrupted
      // restore or corruption). Verify the current bytes first; repair only
      // when the server copy has the same authenticated digest.
      final oldRelative = row['relative_path']?.toString() ?? '';
      final oldPath = p.normalize(p.join(root.path, oldRelative));
      if (oldRelative.isNotEmpty && p.isWithin(root.path, oldPath)) {
        final current = LocalAttachment(
          id: id,
          entityType: safeType,
          entityId: safeId,
          originalName: row['original_name']?.toString() ?? safeName,
          path: oldPath,
          sizeBytes: (row['size_bytes'] as num).toInt(),
          sha256: row['sha256'].toString(),
        );
        try {
          final currentBytes = await readBytes(
            current,
            actorId: actorId,
            actorUsername: actorUsername,
          );
          if (sha256.convert(currentBytes).toString() == digest) return current;
        } catch (_) {
          // Continue to verified replacement from the central copy below.
        }
      }

      final key = await _readEncryptionKeyIfEnabled();
      final storedBytes = key == null
          ? Uint8List.fromList(bytes)
          : await LocalAttachmentCrypto.encrypt(bytes, databaseKey: key);
      final temporary = File('${destination.path}.${_uuid.v4()}.restore');
      final backup = File('${destination.path}.${_uuid.v4()}.backup');
      await temporary.writeAsBytes(storedBytes, flush: true);
      var backedUp = false;
      try {
        if (await destination.exists()) {
          await destination.rename(backup.path);
          backedUp = true;
        }
        await temporary.rename(destination.path);
        await db.update(
          'attachments',
          {
            'original_name': safeName,
            'relative_path': relative,
            'mime_type': mimeType,
            'size_bytes': bytes.length,
            'sha256': digest,
          },
          where: 'id = ? AND entity_type = ? AND entity_id = ?',
          whereArgs: [id, safeType, safeId],
        );
        if (backedUp && await backup.exists()) await backup.delete();
        if (oldRelative.isNotEmpty && oldPath != destination.path &&
            p.isWithin(root.path, oldPath)) {
          final stale = File(oldPath);
          if (await stale.exists()) await stale.delete();
        }
      } catch (_) {
        if (await destination.exists()) await destination.delete();
        if (backedUp && await backup.exists()) await backup.rename(destination.path);
        rethrow;
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }

      return LocalAttachment(
        id: id,
        entityType: safeType,
        entityId: safeId,
        originalName: safeName,
        path: destination.path,
        sizeBytes: bytes.length,
        sha256: digest,
      );
    }

    final key = await _readEncryptionKeyIfEnabled();
    final storedBytes = key == null
        ? Uint8List.fromList(bytes)
        : await LocalAttachmentCrypto.encrypt(bytes, databaseKey: key);
    await destination.writeAsBytes(storedBytes, flush: true);
    try {
      await db.insert('attachments', {
        'id': id,
        'entity_type': safeType,
        'entity_id': safeId,
        'original_name': safeName,
        'relative_path': relative,
        'mime_type': mimeType,
        'size_bytes': bytes.length,
        'sha256': digest,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
    } catch (_) {
      if (await destination.exists()) await destination.delete();
      rethrow;
    }

    return LocalAttachment(
      id: id,
      entityType: safeType,
      entityId: safeId,
      originalName: safeName,
      path: destination.path,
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
    final root = await _supportDirectory();
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [_safeSegment(entityType), _safeSegment(entityId)],
      orderBy: 'created_at DESC',
    );
    final key = await _readEncryptionKeyIfEnabled();
    final items = <LocalAttachment>[];
    for (final row in rows) {
      final relative = row['relative_path'] as String;
      final absolute = p.normalize(p.join(root.path, relative));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
      }
      if (key != null) {
        await _ensureEncrypted(
          File(absolute),
          key,
          expectedSize: row['size_bytes'] as int,
          expectedSha256: row['sha256'] as String,
        );
      }
      items.add(LocalAttachment(
        id: row['id'] as String,
        entityType: row['entity_type'] as String,
        entityId: row['entity_id'] as String,
        originalName: row['original_name'] as String,
        path: absolute,
        sizeBytes: row['size_bytes'] as int,
        sha256: row['sha256'] as String,
      ));
    }
    return items;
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
    if (rows.isEmpty) return null;

    final row = rows.single;
    final relative = (row['relative_path'] as String).replaceAll('\\', '/');
    if (relative.isEmpty ||
        relative.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
    }
    final root = await _supportDirectory();
    final absolute = p.normalize(p.join(root.path, relative));
    if (!p.isWithin(root.path, absolute)) {
      throw const FormatException('مسار مرفق خارج مجلد البيانات المحلي.');
    }
    return LocalAttachment(
      id: row['id'] as String,
      entityType: row['entity_type'] as String,
      entityId: row['entity_id'] as String,
      originalName: row['original_name'] as String,
      path: absolute,
      sizeBytes: (row['size_bytes'] as num).toInt(),
      sha256: row['sha256'] as String,
    );
  }

  /// Migrates all legacy plaintext attachment files before the workspace or
  /// a backup is allowed to use them on an encrypted Windows installation.
  Future<void> migrateLegacyAttachments() async {
    if (!_database.encryptionEnabled) return;
    final key = await _database.readEncryptionKey();
    if (key == null) {
      throw StateError('مفتاح تشفير المرفقات غير متاح؛ أُوقف ترحيل المرفقات.');
    }
    final root = await _supportDirectory();
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      columns: ['relative_path', 'size_bytes', 'sha256'],
    );
    for (final row in rows) {
      final relative = (row['relative_path'] as String).replaceAll('\\', '/');
      if (relative.isEmpty ||
          !relative.startsWith('attachments/') ||
          relative.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
        throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
      }
      final absolute = p.normalize(p.join(root.path, relative));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('مسار مرفق خارج مجلد البيانات المحلي.');
      }
      await _ensureEncrypted(
        File(absolute),
        key,
        expectedSize: row['size_bytes'] as int,
        expectedSha256: row['sha256'] as String,
      );
    }
  }

  /// Reads and authenticates an attachment without exposing plaintext at rest.
  Future<Uint8List> readBytes(
    LocalAttachment attachment, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final file = File(attachment.path);
    if (!await file.exists()) {
      throw const FileSystemException('ملف المرفق غير موجود.');
    }
    final key = await _readEncryptionKeyIfEnabled();
    if (key != null) {
      await _ensureEncrypted(
        file,
        key,
        expectedSize: attachment.sizeBytes,
        expectedSha256: attachment.sha256,
      );
    }
    final stored = await file.readAsBytes();
    final clear = LocalAttachmentCrypto.isEncrypted(stored)
        ? await LocalAttachmentCrypto.decrypt(
            stored,
            databaseKey: key ?? '',
          )
        : stored;
    _validateClearBytes(
      clear,
      expectedSize: attachment.sizeBytes,
      expectedSha256: attachment.sha256,
    );
    return Uint8List.fromList(clear);
  }

  Future<void> delete(
    String id, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final root = await _supportDirectory();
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
    for (final suffix in ['.encrypted-staging', '.plaintext-recovery']) {
      final sidecar = File('$absolute$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
  }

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
    if (rows.isEmpty ||
        !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('إضافة المرفقات وحذفها يتطلب حساب مدير أو فني نشط.');
    }
  }

  Future<String?> _readEncryptionKeyIfEnabled() async {
    if (!_database.encryptionEnabled) return null;
    final key = await _database.readEncryptionKey();
    if (key == null) {
      throw StateError('مفتاح تشفير المرفقات غير متاح.');
    }
    return key;
  }

  Future<void> _ensureEncrypted(
    File file,
    String key, {
    required int expectedSize,
    required String expectedSha256,
  }) async {
    final staging = File('${file.path}.encrypted-staging');
    final recovery = File('${file.path}.plaintext-recovery');

    if (!await file.exists()) {
      if (await staging.exists() &&
          await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
        await staging.rename(file.path);
        if (await recovery.exists()) await recovery.delete();
        return;
      }
      if (await recovery.exists()) {
        await recovery.rename(file.path);
      } else {
        throw const FileSystemException('ملف مرفق مفقود ولا توجد نسخة استرداد.');
      }
    }

    final currentBytes = await file.readAsBytes();
    if (LocalAttachmentCrypto.isEncrypted(currentBytes)) {
      final clear = await LocalAttachmentCrypto.decrypt(currentBytes, databaseKey: key);
      _validateClearBytes(
        clear,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      if (await recovery.exists()) await recovery.delete();
      if (await staging.exists()) await staging.delete();
      return;
    }

    _validateClearBytes(
      currentBytes,
      expectedSize: expectedSize,
      expectedSha256: expectedSha256,
    );

    if (await recovery.exists()) {
      final previous = await recovery.readAsBytes();
      _validateClearBytes(
        previous,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      await recovery.delete();
    }

    if (await staging.exists() &&
        !await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
      await staging.delete();
    }
    if (!await staging.exists()) {
      final encrypted = await LocalAttachmentCrypto.encrypt(
        currentBytes,
        databaseKey: key,
      );
      await staging.writeAsBytes(encrypted, flush: true);
    }
    if (!await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
      throw StateError('فشل التحقق من المرفق المشفر المرحلي؛ لم يتم تغيير الملف الأصلي.');
    }

    await file.rename(recovery.path);
    try {
      await staging.rename(file.path);
      if (!await _isValidEncrypted(file, key, expectedSize, expectedSha256)) {
        throw StateError('فشل التحقق من المرفق بعد تثبيت التشفير.');
      }
      await recovery.delete();
    } catch (_) {
      if (await file.exists()) await file.delete();
      if (await recovery.exists()) await recovery.rename(file.path);
      rethrow;
    }
  }

  Future<bool> _isValidEncrypted(
    File file,
    String key,
    int expectedSize,
    String expectedSha256,
  ) async {
    if (!await file.exists()) return false;
    try {
      final stored = await file.readAsBytes();
      if (!LocalAttachmentCrypto.isEncrypted(stored)) return false;
      final clear = await LocalAttachmentCrypto.decrypt(stored, databaseKey: key);
      _validateClearBytes(
        clear,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void _validateClearBytes(
    List<int> bytes, {
    required int expectedSize,
    required String expectedSha256,
  }) {
    if (bytes.length != expectedSize ||
        sha256.convert(bytes).toString() != expectedSha256) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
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
,
  );

  Future<Directory> _supportDirectory() => _supportDirectoryProvider();

  Future<List<LocalAttachment>> addFiles({
    required String entityType,
    required String entityId,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    if (entityType.trim().isEmpty || entityId.trim().isEmpty) {
      throw ArgumentError('نوع السجل ومعرّفه مطلوبان.');
    }
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: false,
      dialogTitle: 'اختيار مرفقات محلية',
    );
    if (result == null) return const [];

    final root = await _supportDirectory();
    final safeType = _safeSegment(entityType);
    final safeId = _safeSegment(entityId);
    final folder = Directory(p.join(root.path, 'attachments', safeType, safeId));
    await folder.create(recursive: true);

    final db = await _database.database;
    final key = await _readEncryptionKeyIfEnabled();
    final saved = <LocalAttachment>[];
    for (final picked in result.files) {
      final sourcePath = picked.path;
      if (sourcePath == null) continue;
      final source = File(sourcePath);
      if (!await source.exists()) continue;

      final id = _uuid.v4();
      final safeName = _safeFileName(picked.name);
      final storedName = '${id}_${safeName}';
      final destination = File(p.join(folder.path, storedName));
      final clearBytes = await source.readAsBytes();
      final storedBytes = key == null
          ? clearBytes
          : await LocalAttachmentCrypto.encrypt(clearBytes, databaseKey: key);
      await destination.writeAsBytes(storedBytes, flush: true);
      final digest = sha256.convert(clearBytes).toString();
      final relative = p.relative(destination.path, from: root.path);
      final item = LocalAttachment(
        id: id,
        entityType: safeType,
        entityId: safeId,
        originalName: picked.name,
        path: destination.path,
        sizeBytes: clearBytes.length,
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
          'size_bytes': clearBytes.length,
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

  /// Imports a verified server attachment into the local attachment vault.
  /// The same attachment UUID is retained across devices; local encryption and
  /// integrity metadata are applied before the local DB row is committed.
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
    if (id.trim().isEmpty || entityType.trim().isEmpty || entityId.trim().isEmpty) {
      throw ArgumentError('Attachment ID and entity reference are required.');
    }
    if (bytes.isEmpty || sha256.convert(bytes).toString() != expectedSha256.toLowerCase()) {
      throw const FormatException('The downloaded attachment failed its SHA-256 verification.');
    }

    final safeType = _safeSegment(entityType);
    final safeId = _safeSegment(entityId);
    final safeName = _safeFileName(originalName);
    final root = await _supportDirectory();
    final folder = Directory(p.join(root.path, 'attachments', safeType, safeId));
    await folder.create(recursive: true);
    final destination = File(p.join(folder.path, '${id}_$safeName'));
    final relative = p.relative(destination.path, from: root.path);
    final digest = sha256.convert(bytes).toString();
    final db = await _database.database;

    final existing = await db.query(
      'attachments',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final row = existing.single;
      if (row['entity_type'] != safeType || row['entity_id'] != safeId) {
        throw StateError('Attachment ID already belongs to a different record.');
      }
      if (row['sha256']?.toString().toLowerCase() != digest) {
        throw const FormatException('The existing local attachment has a different SHA-256 digest.');
      }

      // A matching metadata row can outlive its file (disk cleanup, interrupted
      // restore or corruption). Verify the current bytes first; repair only
      // when the server copy has the same authenticated digest.
      final oldRelative = row['relative_path']?.toString() ?? '';
      final oldPath = p.normalize(p.join(root.path, oldRelative));
      if (oldRelative.isNotEmpty && p.isWithin(root.path, oldPath)) {
        final current = LocalAttachment(
          id: id,
          entityType: safeType,
          entityId: safeId,
          originalName: row['original_name']?.toString() ?? safeName,
          path: oldPath,
          sizeBytes: (row['size_bytes'] as num).toInt(),
          sha256: row['sha256'].toString(),
        );
        try {
          final currentBytes = await readBytes(
            current,
            actorId: actorId,
            actorUsername: actorUsername,
          );
          if (sha256.convert(currentBytes).toString() == digest) return current;
        } catch (_) {
          // Continue to verified replacement from the central copy below.
        }
      }

      final key = await _readEncryptionKeyIfEnabled();
      final storedBytes = key == null
          ? Uint8List.fromList(bytes)
          : await LocalAttachmentCrypto.encrypt(bytes, databaseKey: key);
      final temporary = File('${destination.path}.${_uuid.v4()}.restore');
      final backup = File('${destination.path}.${_uuid.v4()}.backup');
      await temporary.writeAsBytes(storedBytes, flush: true);
      var backedUp = false;
      try {
        if (await destination.exists()) {
          await destination.rename(backup.path);
          backedUp = true;
        }
        await temporary.rename(destination.path);
        await db.update(
          'attachments',
          {
            'original_name': safeName,
            'relative_path': relative,
            'mime_type': mimeType,
            'size_bytes': bytes.length,
            'sha256': digest,
          },
          where: 'id = ? AND entity_type = ? AND entity_id = ?',
          whereArgs: [id, safeType, safeId],
        );
        if (backedUp && await backup.exists()) await backup.delete();
        if (oldRelative.isNotEmpty && oldPath != destination.path &&
            p.isWithin(root.path, oldPath)) {
          final stale = File(oldPath);
          if (await stale.exists()) await stale.delete();
        }
      } catch (_) {
        if (await destination.exists()) await destination.delete();
        if (backedUp && await backup.exists()) await backup.rename(destination.path);
        rethrow;
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }

      return LocalAttachment(
        id: id,
        entityType: safeType,
        entityId: safeId,
        originalName: safeName,
        path: destination.path,
        sizeBytes: bytes.length,
        sha256: digest,
      );
    }

    final key = await _readEncryptionKeyIfEnabled();
    final storedBytes = key == null
        ? Uint8List.fromList(bytes)
        : await LocalAttachmentCrypto.encrypt(bytes, databaseKey: key);
    await destination.writeAsBytes(storedBytes, flush: true);
    try {
      await db.insert('attachments', {
        'id': id,
        'entity_type': safeType,
        'entity_id': safeId,
        'original_name': safeName,
        'relative_path': relative,
        'mime_type': mimeType,
        'size_bytes': bytes.length,
        'sha256': digest,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
    } catch (_) {
      if (await destination.exists()) await destination.delete();
      rethrow;
    }

    return LocalAttachment(
      id: id,
      entityType: safeType,
      entityId: safeId,
      originalName: safeName,
      path: destination.path,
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
    final root = await _supportDirectory();
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [_safeSegment(entityType), _safeSegment(entityId)],
      orderBy: 'created_at DESC',
    );
    final key = await _readEncryptionKeyIfEnabled();
    final items = <LocalAttachment>[];
    for (final row in rows) {
      final relative = row['relative_path'] as String;
      final absolute = p.normalize(p.join(root.path, relative));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
      }
      if (key != null) {
        await _ensureEncrypted(
          File(absolute),
          key,
          expectedSize: row['size_bytes'] as int,
          expectedSha256: row['sha256'] as String,
        );
      }
      items.add(LocalAttachment(
        id: row['id'] as String,
        entityType: row['entity_type'] as String,
        entityId: row['entity_id'] as String,
        originalName: row['original_name'] as String,
        path: absolute,
        sizeBytes: row['size_bytes'] as int,
        sha256: row['sha256'] as String,
      ));
    }
    return items;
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
    if (rows.isEmpty) return null;

    final row = rows.single;
    final relative = (row['relative_path'] as String).replaceAll('\\', '/');
    if (relative.isEmpty ||
        relative.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
    }
    final root = await _supportDirectory();
    final absolute = p.normalize(p.join(root.path, relative));
    if (!p.isWithin(root.path, absolute)) {
      throw const FormatException('مسار مرفق خارج مجلد البيانات المحلي.');
    }
    return LocalAttachment(
      id: row['id'] as String,
      entityType: row['entity_type'] as String,
      entityId: row['entity_id'] as String,
      originalName: row['original_name'] as String,
      path: absolute,
      sizeBytes: (row['size_bytes'] as num).toInt(),
      sha256: row['sha256'] as String,
    );
  }

  /// Migrates all legacy plaintext attachment files before the workspace or
  /// a backup is allowed to use them on an encrypted Windows installation.
  Future<void> migrateLegacyAttachments() async {
    if (!_database.encryptionEnabled) return;
    final key = await _database.readEncryptionKey();
    if (key == null) {
      throw StateError('مفتاح تشفير المرفقات غير متاح؛ أُوقف ترحيل المرفقات.');
    }
    final root = await _supportDirectory();
    final db = await _database.database;
    final rows = await db.query(
      'attachments',
      columns: ['relative_path', 'size_bytes', 'sha256'],
    );
    for (final row in rows) {
      final relative = (row['relative_path'] as String).replaceAll('\\', '/');
      if (relative.isEmpty ||
          !relative.startsWith('attachments/') ||
          relative.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
        throw const FormatException('مسار مرفق غير آمن في قاعدة البيانات.');
      }
      final absolute = p.normalize(p.join(root.path, relative));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('مسار مرفق خارج مجلد البيانات المحلي.');
      }
      await _ensureEncrypted(
        File(absolute),
        key,
        expectedSize: row['size_bytes'] as int,
        expectedSha256: row['sha256'] as String,
      );
    }
  }

  /// Reads and authenticates an attachment without exposing plaintext at rest.
  Future<Uint8List> readBytes(
    LocalAttachment attachment, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireActiveUser(actorId, actorUsername);
    final file = File(attachment.path);
    if (!await file.exists()) {
      throw const FileSystemException('ملف المرفق غير موجود.');
    }
    final key = await _readEncryptionKeyIfEnabled();
    if (key != null) {
      await _ensureEncrypted(
        file,
        key,
        expectedSize: attachment.sizeBytes,
        expectedSha256: attachment.sha256,
      );
    }
    final stored = await file.readAsBytes();
    final clear = LocalAttachmentCrypto.isEncrypted(stored)
        ? await LocalAttachmentCrypto.decrypt(
            stored,
            databaseKey: key ?? '',
          )
        : stored;
    _validateClearBytes(
      clear,
      expectedSize: attachment.sizeBytes,
      expectedSha256: attachment.sha256,
    );
    return Uint8List.fromList(clear);
  }

  Future<void> delete(
    String id, {
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireOperator(actorId, actorUsername);
    final root = await _supportDirectory();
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
    for (final suffix in ['.encrypted-staging', '.plaintext-recovery']) {
      final sidecar = File('$absolute$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
  }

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
    if (rows.isEmpty ||
        !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('إضافة المرفقات وحذفها يتطلب حساب مدير أو فني نشط.');
    }
  }

  Future<String?> _readEncryptionKeyIfEnabled() async {
    if (!_database.encryptionEnabled) return null;
    final key = await _database.readEncryptionKey();
    if (key == null) {
      throw StateError('مفتاح تشفير المرفقات غير متاح.');
    }
    return key;
  }

  Future<void> _ensureEncrypted(
    File file,
    String key, {
    required int expectedSize,
    required String expectedSha256,
  }) async {
    final staging = File('${file.path}.encrypted-staging');
    final recovery = File('${file.path}.plaintext-recovery');

    if (!await file.exists()) {
      if (await staging.exists() &&
          await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
        await staging.rename(file.path);
        if (await recovery.exists()) await recovery.delete();
        return;
      }
      if (await recovery.exists()) {
        await recovery.rename(file.path);
      } else {
        throw const FileSystemException('ملف مرفق مفقود ولا توجد نسخة استرداد.');
      }
    }

    final currentBytes = await file.readAsBytes();
    if (LocalAttachmentCrypto.isEncrypted(currentBytes)) {
      final clear = await LocalAttachmentCrypto.decrypt(currentBytes, databaseKey: key);
      _validateClearBytes(
        clear,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      if (await recovery.exists()) await recovery.delete();
      if (await staging.exists()) await staging.delete();
      return;
    }

    _validateClearBytes(
      currentBytes,
      expectedSize: expectedSize,
      expectedSha256: expectedSha256,
    );

    if (await recovery.exists()) {
      final previous = await recovery.readAsBytes();
      _validateClearBytes(
        previous,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      await recovery.delete();
    }

    if (await staging.exists() &&
        !await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
      await staging.delete();
    }
    if (!await staging.exists()) {
      final encrypted = await LocalAttachmentCrypto.encrypt(
        currentBytes,
        databaseKey: key,
      );
      await staging.writeAsBytes(encrypted, flush: true);
    }
    if (!await _isValidEncrypted(staging, key, expectedSize, expectedSha256)) {
      throw StateError('فشل التحقق من المرفق المشفر المرحلي؛ لم يتم تغيير الملف الأصلي.');
    }

    await file.rename(recovery.path);
    try {
      await staging.rename(file.path);
      if (!await _isValidEncrypted(file, key, expectedSize, expectedSha256)) {
        throw StateError('فشل التحقق من المرفق بعد تثبيت التشفير.');
      }
      await recovery.delete();
    } catch (_) {
      if (await file.exists()) await file.delete();
      if (await recovery.exists()) await recovery.rename(file.path);
      rethrow;
    }
  }

  Future<bool> _isValidEncrypted(
    File file,
    String key,
    int expectedSize,
    String expectedSha256,
  ) async {
    if (!await file.exists()) return false;
    try {
      final stored = await file.readAsBytes();
      if (!LocalAttachmentCrypto.isEncrypted(stored)) return false;
      final clear = await LocalAttachmentCrypto.decrypt(stored, databaseKey: key);
      _validateClearBytes(
        clear,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void _validateClearBytes(
    List<int> bytes, {
    required int expectedSize,
    required String expectedSha256,
  }) {
    if (bytes.length != expectedSize ||
        sha256.convert(bytes).toString() != expectedSha256) {
      throw const FormatException('فشل التحقق من حجم المرفق أو بصمته.');
    }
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
