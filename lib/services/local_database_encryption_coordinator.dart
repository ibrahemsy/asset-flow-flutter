import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'local_database_key_store.dart';

/// Owns the encrypted SQLite open and legacy migration protocol.
///
/// A plaintext source is never replaced until an encrypted staging copy has
/// passed an authenticated open, integrity_check, and application-schema check.
class LocalDatabaseEncryptionCoordinator {
  LocalDatabaseEncryptionCoordinator({
    required DatabaseFactory databaseFactory,
    required LocalDatabaseKeyStore keyStore,
    required Future<void> Function(Database db) onConfigure,
    required Future<void> Function(Database db, int version) onCreate,
    required Future<void> Function(Database db, int oldVersion, int newVersion)
        onUpgrade,
    required int schemaVersion,
  })  : _factory = databaseFactory,
        _keyStore = keyStore,
        _onConfigure = onConfigure,
        _onCreate = onCreate,
        _onUpgrade = onUpgrade,
        _schemaVersion = schemaVersion;

  final DatabaseFactory _factory;
  final LocalDatabaseKeyStore _keyStore;
  final Future<void> Function(Database db) _onConfigure;
  final Future<void> Function(Database db, int version) _onCreate;
  final Future<void> Function(Database db, int oldVersion, int newVersion)
      _onUpgrade;
  final int _schemaVersion;

  Future<Database> open(String databasePath) async {
    final live = File(databasePath);
    final staging = File('$databasePath.encrypted-staging');
    final recovery = File('$databasePath.plaintext-recovery');

    await _recoverInterruptedSwap(live, staging, recovery);

    if (!await live.exists()) {
      final active = await _keyStore.readActiveKey();
      final pending = await _keyStore.readPendingKey();
      if (active != null || pending != null) {
        throw StateError(
          'ملف قاعدة البيانات غير موجود مع وجود مفتاح تشفير محفوظ. '
          'لا يمكن إنشاء قاعدة جديدة فوق بيانات مفقودة؛ استعد نسخة احتياطية.',
        );
      }
      return _createEncryptedDatabase(live, staging);
    }

    final candidates = await _keyStore.readKeyCandidatesForOpen();
    for (final key in candidates) {
      if (!await _validateDatabase(live.path, key)) continue;

      if (key == null) {
        final pending = await _keyStore.readPendingKey();
        if (pending != null) await _keyStore.clearPendingKey();
        return _migratePlaintextDatabase(live, staging, recovery);
      }

      final pending = await _keyStore.readPendingKey();
      if (pending == key) {
        await _keyStore.promotePendingKey();
      } else if (pending != null) {
        await _keyStore.clearPendingKey();
      }
      await _cleanupVerifiedRecovery(recovery, staging);
      return _openWritable(live.path, key);
    }

    throw StateError(
      'تعذر فتح قاعدة البيانات بالمفاتيح المحفوظة أو كقاعدة قديمة. '
      'لم يتم تعديل الملف أو حذفه. استعد نسخة احتياطية صالحة.',
    );
  }

  Future<Database> _createEncryptedDatabase(File live, File staging) async {
    final key = await _keyStore.stageNewKey();
    if (await staging.exists() && !await _validateDatabase(staging.path, key)) {
      await staging.delete();
    }
    if (!await staging.exists()) {
      final db = await _openWritable(staging.path, key);
      await db.close();
    }
    if (!await _validateDatabase(staging.path, key)) {
      throw StateError('فشل التحقق من قاعدة البيانات المشفرة الجديدة؛ لم يتم تثبيتها.');
    }
    await staging.rename(live.path);
    if (!await _validateDatabase(live.path, key)) {
      throw StateError('فشل التحقق بعد تثبيت قاعدة البيانات الجديدة.');
    }
    await _keyStore.promotePendingKey();
    return _openWritable(live.path, key);
  }

  Future<Database> _migratePlaintextDatabase(
    File live,
    File staging,
    File recovery,
  ) async {
    if (await recovery.exists()) {
      if (!await _sameFileContents(live, recovery)) {
        throw StateError(
          'يوجد ملف استرداد سابق مختلف عن قاعدة البيانات الحالية. '
          'تم الاحتفاظ بالملفين وإيقاف الترحيل لحماية البيانات.',
        );
      }
      await recovery.delete();
    }

    final key = await _keyStore.stageNewKey();
    if (await staging.exists() && !await _validateDatabase(staging.path, key)) {
      await staging.delete();
    }

    if (!await staging.exists()) {
      final source = await _openWritable(live.path, null);
      try {
        final checkpoint = await source.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
        if (checkpoint.isNotEmpty) {
          final busy = checkpoint.first['busy'];
          if (busy is num && busy != 0) {
            throw StateError('قاعدة البيانات مشغولة؛ تعذر تثبيت سجل WAL بأمان.');
          }
        }
        await source.execute('PRAGMA journal_mode = DELETE');
      } finally {
        await source.close();
      }

      await _ensureNoPendingSidecar(live.path);
      await live.copy(staging.path);

      Database? stagedPlain;
      try {
        stagedPlain = await _factory.openDatabase(
          staging.path,
          options: OpenDatabaseOptions(
            version: _schemaVersion,
            onConfigure: (db) async {
              await db.execute('PRAGMA foreign_keys = ON');
              await db.execute('PRAGMA journal_mode = DELETE');
              await db.execute('PRAGMA busy_timeout = 5000');
            },
            onUpgrade: _onUpgrade,
          ),
        );
        await stagedPlain.execute("PRAGMA hexrekey = '$key'");
      } finally {
        await stagedPlain?.close();
      }
    }

    if (!await _validateDatabase(staging.path, key)) {
      throw StateError(
        'فشل التحقق من النسخة المشفرة المرحلية؛ قاعدة البيانات الأصلية ما زالت محفوظة.',
      );
    }

    await live.rename(recovery.path);
    try {
      await staging.rename(live.path);
      if (!await _validateDatabase(live.path, key)) {
        throw StateError('فشل التحقق من قاعدة البيانات بعد تبديل الملفين.');
      }
      await _keyStore.promotePendingKey();
      await recovery.delete();
    } catch (_) {
      if (await live.exists()) {
        final failed = File('${live.path}.failed-encrypted-swap');
        if (await failed.exists()) await failed.delete();
        await live.rename(failed.path);
      }
      if (await recovery.exists()) {
        await recovery.rename(live.path);
      }
      rethrow;
    }

    return _openWritable(live.path, key);
  }

  Future<void> _recoverInterruptedSwap(
    File live,
    File staging,
    File recovery,
  ) async {
    if (await live.exists()) {
      final candidates = await _keyStore.readKeyCandidatesForOpen();
      for (final candidate in candidates) {
        if (await _validateDatabase(live.path, candidate)) return;
      }

      final pending = await _keyStore.readPendingKey();
      if (pending != null && await staging.exists() &&
          await _validateDatabase(staging.path, pending)) {
        final failed = File('${live.path}.failed-recovery');
        if (await failed.exists()) await failed.delete();
        await live.rename(failed.path);
        await staging.rename(live.path);
        return;
      }

      if (await recovery.exists() && await _validateDatabase(recovery.path, null)) {
        final failed = File('${live.path}.failed-recovery');
        if (await failed.exists()) await failed.delete();
        await live.rename(failed.path);
        await recovery.rename(live.path);
        await _keyStore.clearAllKeys();
        return;
      }
      return;
    }

    if (await staging.exists()) {
      final pending = await _keyStore.readPendingKey();
      if (pending != null && await _validateDatabase(staging.path, pending)) {
        await staging.rename(live.path);
        return;
      }
    }

    if (await recovery.exists()) {
      // A recovery file is not trusted merely because it exists. Verify it
      // as a complete plaintext SQLite database before restoring it or
      // discarding the encryption keys.
      if (!await _validateDatabase(recovery.path, null)) {
        throw StateError(
          'ملف الاسترداد موجود لكنه لم يجتز فحص سلامة SQLite. '
          'تم الاحتفاظ به وبالمفاتيح دون استبدال أي ملف.',
        );
      }
      await recovery.rename(live.path);
      await _keyStore.clearAllKeys();
      return;
    }

    if (await staging.exists()) {
      final active = await _keyStore.readActiveKey();
      final pending = await _keyStore.readPendingKey();
      if (active == null && pending != null && !await recovery.exists()) {
        // No live or recovery database exists, so this can only be an
        // interrupted first-run database creation. No user records existed.
        await staging.delete();
        await _keyStore.clearPendingKey();
        return;
      }
      throw StateError(
        'توجد قاعدة مرحلية لكن لا يوجد مفتاح صالح أو نسخة رجوع. '
        'تم الاحتفاظ بالملف المرحلي ولم يتم حذفه.',
      );
    }
  }

  Future<Database> _openWritable(String path, String? key) {
    return _factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: _schemaVersion,
        onConfigure: (db) async {
          if (key != null) await db.execute("PRAGMA hexkey = '$key'");
          await _onConfigure(db);
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
  }

  Future<bool> _validateDatabase(String path, String? key) async {
    final file = File(path);
    if (!await file.exists() || await file.length() == 0) return false;

    Database? db;
    try {
      db = await _factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          readOnly: true,
          onConfigure: (connection) async {
            if (key != null) await connection.execute("PRAGMA hexkey = '$key'");
            await connection.execute('PRAGMA busy_timeout = 5000');
          },
        ),
      );
      final integrity = await db.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') return false;

      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name IN ('app_users','devices')",
      );
      return tables.length == 2;
    } catch (_) {
      return false;
    } finally {
      await db?.close();
    }
  }

  Future<void> _ensureNoPendingSidecar(String databasePath) async {
    for (final suffix in ['-wal', '-shm']) {
      final sidecar = File('$databasePath$suffix');
      if (!await sidecar.exists()) continue;
      final size = await sidecar.length();
      if (suffix == '-wal' && size > 0) {
        throw StateError(
          'ملف WAL ما زال يحتوي بيانات بعد الإغلاق؛ أوقفنا الترحيل دون تغيير القاعدة الأصلية.',
        );
      }
      await sidecar.delete();
    }
  }

  Future<bool> _sameFileContents(File left, File right) async {
    if (await left.length() != await right.length()) return false;
    final leftDigest = await sha256.bind(left.openRead()).first;
    final rightDigest = await sha256.bind(right.openRead()).first;
    return leftDigest.toString() == rightDigest.toString();
  }

  Future<void> _cleanupVerifiedRecovery(File recovery, File staging) async {
    if (await recovery.exists()) await recovery.delete();
    if (await staging.exists()) await staging.delete();
  }
}
