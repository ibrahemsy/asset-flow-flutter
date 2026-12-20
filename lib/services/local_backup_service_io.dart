import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'local_database.dart';
import 'local_backup_crypto.dart';
import 'local_attachment_crypto.dart';
import 'local_attachment_service.dart';
import 'local_backup_archive_validator.dart';

typedef BackupSupportDirectoryProvider = Future<Directory> Function();
typedef BackupSaveFile = Future<String?> Function({
  required String fileName,
  required List<int> bytes,
});
typedef BackupPickFile = Future<List<int>?> Function();
typedef BackupAttachmentMigration = Future<void> Function();

/// Portable ZIP snapshot containing SQLite and all locally stored attachments.
/// File-system and picker boundaries are injectable so export/restore can be
/// exercised end-to-end without opening native Windows dialogs in tests.
class LocalBackupService {
  LocalBackupService({
    LocalDatabase? database,
    BackupSupportDirectoryProvider? supportDirectoryProvider,
    BackupSaveFile? saveFile,
    BackupPickFile? pickFile,
    BackupAttachmentMigration? migrateAttachments,
  })  : _database = database ?? LocalDatabase.instance,
        _supportDirectoryProvider =
            supportDirectoryProvider ?? getApplicationSupportDirectory,
        _saveFile = saveFile ?? _saveWithPicker,
        _pickFile = pickFile ?? _pickWithPicker,
        _migrateAttachmentsOverride = migrateAttachments;

  final LocalDatabase _database;
  final BackupSupportDirectoryProvider _supportDirectoryProvider;
  final BackupSaveFile _saveFile;
  final BackupPickFile _pickFile;
  final BackupAttachmentMigration? _migrateAttachmentsOverride;

  Future<void> _migrateAttachments() async {
    final override = _migrateAttachmentsOverride;
    if (override != null) {
      await override();
      return;
    }
    await LocalAttachmentService(database: _database).migrateLegacyAttachments();
  }

  static Future<String?> _saveWithPicker({
    required String fileName,
    required List<int> bytes,
  }) {
    return FilePicker.saveFile(
      dialogTitle: 'حفظ النسخة الاحتياطية المشفرة',
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: ['afbackup'],
      bytes: Uint8List.fromList(bytes),
    );
  }

  static Future<List<int>?> _pickWithPicker() async {
    final selection = await FilePicker.pickFiles(
      dialogTitle: 'اختيار نسخة Asset Flow للاستعادة',
      type: FileType.custom,
      allowedExtensions: ['afbackup', 'zip'],
      allowMultiple: false,
      withData: true,
    );
    if (selection == null) return null;
    return selection.files.single.bytes;
  }
  static const _databaseEntry = 'database/asset_flow.sqlite3';
  static const _databaseKeyEntry = 'security/database-key.hex';
  static const _maximumExpandedBytes = 1024 * 1024 * 1024;

  Future<String?> exportDatabase({
    required String password,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireAdministrator(actorId: actorId, actorUsername: actorUsername);
    final db = await _database.database;
    await _migrateAttachments();
    // Snapshot only files referenced by the attachment index. Never include
    // orphaned plaintext recovery files or interrupted staging sidecars.
    final attachmentRows = await db.query(
      'attachments',
      columns: ['relative_path', 'size_bytes', 'sha256'],
      orderBy: 'relative_path',
    );
    final checkpoint = await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    if (checkpoint.isNotEmpty && checkpoint.first['busy'] is num &&
        (checkpoint.first['busy'] as num) != 0) {
      throw StateError('قاعدة البيانات مشغولة؛ تعذر تثبيت سجل WAL قبل النسخ الاحتياطي.');
    }
    await _database.close();

    final root = await _supportDirectoryProvider();
    final databaseFile = File(p.join(root.path, 'data', 'asset_flow.sqlite3'));
    final archive = Archive();
    final databaseBytes = await databaseFile.readAsBytes();
    archive.addFile(ArchiveFile(_databaseEntry, databaseBytes.length, databaseBytes));

    final databaseKey = await _database.readEncryptionKey();
    if (_database.encryptionEnabled) {
      if (databaseKey == null) {
        throw StateError('قاعدة البيانات مشفرة لكن مفتاحها غير متاح؛ أُوقف إنشاء النسخة لحماية إمكانية الاستعادة.');
      }
      final keyBytes = utf8.encode(databaseKey);
      archive.addFile(ArchiveFile(_databaseKeyEntry, keyBytes.length, keyBytes));
    }

    for (final row in attachmentRows) {
      final relative = (row['relative_path'] as String).replaceAll('\\', '/');
      if (!relative.startsWith('attachments/') ||
          relative.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
        throw const FormatException('يوجد مسار مرفق غير آمن؛ أُوقف إنشاء النسخة الاحتياطية.');
      }
      final absolute = p.normalize(p.join(root.path, relative));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('مسار مرفق خارج مجلد البيانات المحلي.');
      }
      final file = File(absolute);
      if (!await file.exists()) {
        throw const FileSystemException('يوجد مرفق مسجل لكنه مفقود؛ لم تُنشأ نسخة ناقصة.');
      }
      final storedBytes = await file.readAsBytes();
      final clearBytes = LocalAttachmentCrypto.isEncrypted(storedBytes)
          ? await LocalAttachmentCrypto.decrypt(
              storedBytes,
              databaseKey: databaseKey ?? '',
            )
          : storedBytes;
      if (clearBytes.length != row['size_bytes'] ||
          sha256.convert(clearBytes).toString() != row['sha256']) {
        throw const FormatException('فشل التحقق من أحد المرفقات؛ أُوقف إنشاء النسخة الاحتياطية.');
      }
      if (_database.encryptionEnabled &&
          !LocalAttachmentCrypto.isEncrypted(storedBytes)) {
        throw const FormatException('يوجد مرفق غير مشفر على Windows؛ أُوقف إنشاء النسخة الاحتياطية.');
      }
      archive.addFile(ArchiveFile(relative, storedBytes.length, storedBytes));
    }

    final zipped = ZipEncoder().encode(archive);
    if (zipped == null) throw StateError('تعذر إنشاء ملف النسخة الاحتياطية.');
    final encrypted = await LocalBackupCrypto.encrypt(zipped, password: password);
    return _saveFile(
      fileName: 'asset_flow_backup.afbackup',
      bytes: encrypted,
    );
  }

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

  /// Returns false when the user cancels. Live files are swapped only after
  /// extraction and database validation; failed swaps restore the old files.
  Future<bool> restoreDatabase({
    String? password,
    required String actorId,
    required String actorUsername,
  }) async {
    await _requireAdministrator(actorId: actorId, actorUsername: actorUsername);
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    } else {
      databaseFactory = sqflite.databaseFactory;
    }

    final bytes = await _pickFile();
    if (bytes == null) return false;

    final backupEnvelopeEncrypted = LocalBackupCrypto.isEncrypted(bytes);
    if (bytes.length > LocalBackupArchiveValidator.maximumArchiveBytes + 128) {
      throw const FormatException('حجم ملف النسخة الاحتياطية يتجاوز الحد المسموح.');
    }
    final archiveBytes = backupEnvelopeEncrypted
        ? await LocalBackupCrypto.decrypt(bytes, password: password ?? '')
        : bytes;
    // Inspect ZIP metadata before inflation so a compression bomb is rejected
    // before the archive package allocates the expanded payloads in memory.
    LocalBackupArchiveValidator.validate(archiveBytes);
    final decoded = ZipDecoder().decodeBytes(archiveBytes);
    final root = await _supportDirectoryProvider();
    final dataDirectory = Directory(p.join(root.path, 'data'));
    await dataDirectory.create(recursive: true);
    final staging = Directory(p.join(dataDirectory.path, 'restore_staging'));
    // Never erase an earlier recovery workspace automatically. It may contain
    // the only rollback copy after a crash or a partially failed file swap.
    if (await staging.exists()) {
      throw StateError(
        'يوجد مجلد استرداد سابق في: ${staging.path}. '
        'أوقفنا الاستعادة الجديدة حفاظاً على ملفات الاسترداد؛ لا تحذف المجلد يدوياً.',
      );
    }
    await staging.create(recursive: true);

    final liveDatabase = File(p.join(dataDirectory.path, 'asset_flow.sqlite3'));
    final liveAttachments = Directory(p.join(root.path, 'attachments'));
    final rollbackDirectory = Directory(p.join(staging.path, 'rollback'));
    final rollbackDatabase = File(p.join(rollbackDirectory.path, 'asset_flow.sqlite3'));
    final rollbackAttachments = Directory(p.join(rollbackDirectory.path, 'attachments'));
    final candidatePath = p.join(staging.path, _databaseEntry);
    var foundDatabase = false;
    String? restoredDatabaseKey;
    var preserveStagingForRecovery = false;
    var expandedBytes = 0;
    final seen = <String>{};

    try {
      for (final entry in decoded.files) {
        if (!entry.isFile) continue;
        final name = entry.name.replaceAll('\\', '/');
        final segments = name.split('/');
        if (name.isEmpty ||
            name.startsWith('/') ||
            name.contains(':') ||
            segments.any((part) => part == '..' || part.isEmpty)) {
          throw const FormatException('يحتوي ملف النسخة على مسار غير آمن.');
        }
        if (name != _databaseEntry &&
            name != _databaseKeyEntry &&
            !name.startsWith('attachments/')) continue;
        if (!seen.add(name)) {
          throw const FormatException('تحتوي النسخة على ملفات مكررة.');
        }
        expandedBytes += entry.size;
        if (expandedBytes > _maximumExpandedBytes) {
          throw const FormatException('حجم النسخة بعد فك الضغط يتجاوز الحد المسموح.');
        }

        if (name == _databaseKeyEntry) {
          if (!backupEnvelopeEncrypted) {
            throw const FormatException(
              'لا يمكن استعادة مفتاح قاعدة بيانات من أرشيف غير مشفر بكلمة مرور.',
            );
          }
          restoredDatabaseKey = utf8.decode(entry.content as List<int>);
          if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(restoredDatabaseKey)) {
            throw const FormatException('مفتاح قاعدة البيانات داخل النسخة غير صالح.');
          }
          continue;
        }

        final output = File(p.join(staging.path, name));
        final normalized = p.normalize(output.path);
        if (!p.isWithin(staging.path, normalized)) {
          throw const FormatException('مسار ملف غير آمن داخل النسخة الاحتياطية.');
        }
        await output.parent.create(recursive: true);
        await output.writeAsBytes(entry.content as List<int>, flush: true);
        if (name == _databaseEntry) foundDatabase = true;
      }

      if (!foundDatabase) {
        throw const FormatException('النسخة لا تحتوي قاعدة بيانات Asset Flow.');
      }

      Database? validationDb;
      try {
        validationDb = await databaseFactory.openDatabase(
          candidatePath,
          options: OpenDatabaseOptions(
            readOnly: true,
            onConfigure: (connection) async {
              // Encrypted Windows backups must be authenticated with the
              // imported database key before any schema or attachment reads.
              if (restoredDatabaseKey != null) {
                await connection.execute("PRAGMA hexkey = '$restoredDatabaseKey'");
              }
              await connection.execute('PRAGMA busy_timeout = 5000');
            },
          ),
        );
        final integrity = await validationDb.rawQuery('PRAGMA integrity_check');
        if (integrity.isEmpty || integrity.first.values.first != 'ok') {
          throw const FormatException('فشل فحص سلامة قاعدة البيانات.');
        }
        final tables = await validationDb.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN "
          "('app_users','devices')",
        );
        if (tables.length != 2) {
          throw const FormatException('قاعدة البيانات لا تخص Asset Flow أو أنها غير مكتملة.');
        }

        // Verify every indexed attachment before replacing any live files.
        // This detects missing, truncated, or modified files in a backup.
        final attachmentTable = await validationDb.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'attachments'",
        );
        if (attachmentTable.isNotEmpty) {
          final attachmentRows = await validationDb.query(
            'attachments',
            columns: ['relative_path', 'size_bytes', 'sha256'],
          );
          for (final row in attachmentRows) {
            final relative = (row['relative_path'] as String?)
                ?.replaceAll(String.fromCharCode(92), '/');
            if (relative == null ||
                !relative.startsWith('attachments/') ||
                relative.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
              throw const FormatException('تحتوي قاعدة البيانات على مسار مرفق غير آمن.');
            }
            final attachmentPath = p.normalize(p.join(staging.path, relative));
            if (!p.isWithin(staging.path, attachmentPath)) {
              throw const FormatException('مسار مرفق خارج مجلد الاستعادة.');
            }
            final attachmentFile = File(attachmentPath);
            if (!await attachmentFile.exists()) {
              throw const FormatException('توجد مرفقات مفقودة في النسخة الاحتياطية.');
            }
            final storedAttachment = await attachmentFile.readAsBytes();
            final clearAttachment = LocalAttachmentCrypto.isEncrypted(storedAttachment)
                ? await LocalAttachmentCrypto.decrypt(
                    storedAttachment,
                    databaseKey: restoredDatabaseKey ?? '',
                  )
                : storedAttachment;
            if (clearAttachment.length != row['size_bytes']) {
              throw const FormatException('حجم أحد المرفقات لا يطابق سجل قاعدة البيانات.');
            }
            final digest = sha256.convert(clearAttachment).toString();
            if (digest != row['sha256']) {
              throw const FormatException('فشل التحقق من سلامة أحد المرفقات.');
            }
          }
        }
      } finally {
        await validationDb?.close();
      }

      // Checkpoint and close before moving any live database files.
      final currentDb = await _database.database;
      final restoreCheckpoint =
          await currentDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      if (restoreCheckpoint.isNotEmpty &&
          restoreCheckpoint.first['busy'] is num &&
          (restoreCheckpoint.first['busy'] as num) != 0) {
        throw StateError('قاعدة البيانات الحالية مشغولة؛ أُلغيت الاستعادة دون استبدال الملفات.');
      }
      await _database.close();

      // Stage only after the current database is closed. Otherwise a lazy
      // open could reject the imported key against the old database and clear
      // the pending marker before the restore swap begins.
      if (restoredDatabaseKey != null) {
        await _database.stageRestoredEncryptionKey(restoredDatabaseKey);
      }

      await rollbackDirectory.create(recursive: true);
      final hadDatabase = await liveDatabase.exists();
      var databaseMoved = false;
      var hadAttachments = false;
      var attachmentsMoved = false;
      var attachmentsInstalled = false;
      final sidecars = <({File live, File backup})>[];

      try {
        if (hadDatabase) {
          await liveDatabase.rename(rollbackDatabase.path);
          databaseMoved = true;
        }

        for (final suffix in ['-wal', '-shm']) {
          final live = File('${liveDatabase.path}$suffix');
          final backup = File('${rollbackDatabase.path}$suffix');
          if (await live.exists()) {
            await live.rename(backup.path);
            sidecars.add((live: live, backup: backup));
          }
        }

        hadAttachments = await liveAttachments.exists();
        if (hadAttachments) {
          await liveAttachments.rename(rollbackAttachments.path);
          attachmentsMoved = true;
        }

        final stagedAttachments = Directory(p.join(staging.path, 'attachments'));
        if (await stagedAttachments.exists()) {
          await stagedAttachments.rename(liveAttachments.path);
        } else {
          await liveAttachments.create(recursive: true);
        }
        attachmentsInstalled = true;
        await File(candidatePath).rename(liveDatabase.path);
      } catch (restoreError) {
        Object? rollbackError;
        Future<void> attemptRollback(Future<void> Function() action) async {
          try {
            await action();
          } catch (error) {
            rollbackError ??= error;
          }
        }

        // Attempt every rollback component independently so one filesystem
        // error does not prevent restoring the other half of the snapshot.
        await attemptRollback(() async {
          if (await liveDatabase.exists()) await liveDatabase.delete();
        });
        await attemptRollback(() async {
          if (databaseMoved && await rollbackDatabase.exists()) {
            await rollbackDatabase.rename(liveDatabase.path);
          }
        });
        for (final sidecar in sidecars.reversed) {
          await attemptRollback(() async {
            if (await sidecar.backup.exists()) {
              await sidecar.backup.rename(sidecar.live.path);
            }
          });
        }
        await attemptRollback(() async {
          if (attachmentsInstalled && await liveAttachments.exists()) {
            await liveAttachments.delete(recursive: true);
          }
        });
        await attemptRollback(() async {
          if (attachmentsMoved && await rollbackAttachments.exists()) {
            await rollbackAttachments.rename(liveAttachments.path);
          }
        });

        if (rollbackError != null) {
          preserveStagingForRecovery = true;
          throw StateError(
            'فشلت الاستعادة ($restoreError)، وتعذر إكمال جزء من التراجع '
            '($rollbackError). احتفظنا بمجلد الاسترداد: ${staging.path}',
          );
        }
        rethrow;
      }

      // The new database and attachments are now installed. Cleanup is best
      // effort: a cleanup error must not report a successful swap as failed.
      try {
        await staging.delete(recursive: true);
      } catch (_) {}
      return true;
    } catch (_) {
      // Validation/extraction failures leave live files untouched. The staging
      // folder is disposable unless a rollback itself failed.
      if (!preserveStagingForRecovery && await staging.exists()) {
        try {
          await staging.delete(recursive: true);
        } catch (_) {
          // Preserve the original restore error.
        }
      }
      rethrow;
    }
  }
}
