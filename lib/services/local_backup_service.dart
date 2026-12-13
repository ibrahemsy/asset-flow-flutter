import 'dart:convert';
import 'dart:io';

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

/// Portable ZIP snapshot containing SQLite and all locally stored attachments.
class LocalBackupService {
  LocalBackupService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _databaseEntry = 'database/asset_flow.sqlite3';
  static const _databaseKeyEntry = 'security/database-key.hex';
  static const _maximumExpandedBytes = 1024 * 1024 * 1024;

  Future<String?> exportDatabase({required String password}) async {
    final db = await _database.database;
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    await _database.close();

    final root = await getApplicationSupportDirectory();
    final databaseFile = File(p.join(root.path, 'data', 'asset_flow.sqlite3'));
    final archive = Archive();
    final databaseBytes = await databaseFile.readAsBytes();
    archive.addFile(ArchiveFile(_databaseEntry, databaseBytes.length, databaseBytes));

    final databaseKey = await _database.readEncryptionKey();
    if (_database.encryptionEnabled && databaseKey == null) {
      throw StateError('قاعدة البيانات مشفرة لكن مفتاحها غير متاح؛ أُوقف إنشاء النسخة لحماية إمكانية الاستعادة.');
    }
    if (databaseKey != null) {
      final keyBytes = utf8.encode(databaseKey);
      archive.addFile(ArchiveFile(_databaseKeyEntry, keyBytes.length, keyBytes));
    }

    final attachments = Directory(p.join(root.path, 'attachments'));
    if (await attachments.exists()) {
      await for (final entity in attachments.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final relative = p.relative(entity.path, from: root.path).replaceAll('\\', '/');
        final bytes = await entity.readAsBytes();
        archive.addFile(ArchiveFile(relative, bytes.length, bytes));
      }
    }

    final zipped = ZipEncoder().encode(archive);
    if (zipped == null) throw StateError('تعذر إنشاء ملف النسخة الاحتياطية.');
    final encrypted = await LocalBackupCrypto.encrypt(zipped, password: password);
    return FilePicker.saveFile(
      dialogTitle: 'حفظ النسخة الاحتياطية المشفرة',
      fileName: 'asset_flow_backup.afbackup',
      type: FileType.custom,
      allowedExtensions: ['afbackup'],
      bytes: encrypted,
    );
  }

  /// Returns false when the user cancels. Live files are swapped only after
  /// extraction and database validation; failed swaps restore the old files.
  Future<bool> restoreDatabase({String? password}) async {
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    } else {
      databaseFactory = sqflite.databaseFactory;
    }

    final selection = await FilePicker.pickFiles(
      dialogTitle: 'اختيار نسخة Asset Flow للاستعادة',
      type: FileType.custom,
      allowedExtensions: ['afbackup', 'zip'],
      allowMultiple: false,
      withData: true,
    );
    if (selection == null) return false;
    final bytes = selection.files.single.bytes;
    if (bytes == null) throw StateError('تعذر قراءة ملف النسخة الاحتياطية.');

    final backupEnvelopeEncrypted = LocalBackupCrypto.isEncrypted(bytes);
    final archiveBytes = backupEnvelopeEncrypted
        ? await LocalBackupCrypto.decrypt(bytes, password: password ?? '')
        : bytes;
    final decoded = ZipDecoder().decodeBytes(archiveBytes);
    final root = await getApplicationSupportDirectory();
    final dataDirectory = Directory(p.join(root.path, 'data'));
    await dataDirectory.create(recursive: true);
    final staging = Directory(p.join(dataDirectory.path, 'restore_staging'));
    if (await staging.exists()) await staging.delete(recursive: true);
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
          restoredDatabaseKey = utf8.decode(entry.content as List<int>);
          if (!RegExp(r'^[0-9a-fA-F]{64}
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
            onConfigure: (db) async {
              if (restoredDatabaseKey != null) {
                await db.execute("PRAGMA hexkey = '$restoredDatabaseKey'");
              }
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
            final stat = await attachmentFile.stat();
            if (stat.size != row['size_bytes']) {
              throw const FormatException('حجم أحد المرفقات لا يطابق سجل قاعدة البيانات.');
            }
            final digest = sha256.convert(await attachmentFile.readAsBytes()).toString();
            if (digest != row['sha256']) {
              throw const FormatException('فشل التحقق من سلامة أحد المرفقات.');
            }
          }
        }
      } finally {
        await validationDb?.close();
      }

      // Stage the imported key before replacing the live database. If the
      // file swap is interrupted, the coordinator tries this pending key
      // first and then falls back to the previous active key/plaintext.
      if (restoredDatabaseKey != null) {
        await _database.stageRestoredEncryptionKey(restoredDatabaseKey);
      }

      // Checkpoint and close before moving any live database files.
      final currentDb = await _database.database;
      await currentDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      await _database.close();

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

        // A pending imported key remains pending until LocalDatabase opens
        // and authenticates the installed file. A legacy plaintext backup is
        // migrated on the next open; retaining the old key lets that open
        // fail over safely to plaintext and then rotate to a fresh key.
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
).hasMatch(restoredDatabaseKey)) {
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
          options: OpenDatabaseOptions(readOnly: true),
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
            final stat = await attachmentFile.stat();
            if (stat.size != row['size_bytes']) {
              throw const FormatException('حجم أحد المرفقات لا يطابق سجل قاعدة البيانات.');
            }
            final digest = sha256.convert(await attachmentFile.readAsBytes()).toString();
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
      await currentDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      await _database.close();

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
