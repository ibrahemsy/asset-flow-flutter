import 'package:sqflite/sqflite.dart';

import 'local_database_key_store.dart';

/// Browser database encryption coordinator.
///
/// The database file is stored in IndexedDB through SQLite3MC's
/// multipleciphers-indexeddb VFS. A legacy plaintext database is backed up
/// before it is rekeyed, then verified with the new key before that key is
/// promoted. Missing or invalid keys never trigger deletion of existing data.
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
    final pending = await _keyStore.readPendingKey();
    final active = await _keyStore.readActiveKey();
    final candidates = <String>[
      if (pending != null) pending,
      if (active != null && active != pending) active,
    ];

    for (final key in candidates) {
      if (!await _validate(databasePath, key)) continue;
      if (pending == key) {
        await _keyStore.promotePendingKey();
      } else if (pending != null) {
        // A staged restore/rotation key was invalid, but the current key
        // opened the database successfully. Keep the valid active key.
        await _keyStore.clearPendingKey();
      }
      return _openWritable(databasePath, key);
    }

    final exists = await _factory.databaseExists(databasePath);
    if (active != null || pending != null) {
      throw StateError(
        exists
            ? 'تعذر فتح قاعدة بيانات المتصفح بالمفتاح المحفوظ. لم يتم تعديل البيانات؛ '
                'استعد مفتاح التشفير الصحيح أو نسخة احتياطية.'
            : 'ملف قاعدة بيانات المتصفح غير موجود مع وجود مفتاح محفوظ. '
                'لا يمكن إنشاء قاعدة جديدة فوق بيانات مفقودة.',
      );
    }

    final originalBytes =
        exists ? await _factory.readDatabaseBytes(databasePath) : null;
    final key = await _keyStore.stageNewKey();
    Database? database;
    try {
      // This branch handles both a first-run empty database and the existing
      // plaintext IndexedDB database from older Asset Flow Web versions.
      database = await _factory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: _schemaVersion,
          onConfigure: _onConfigure,
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
        ),
      );
      await database.execute('PRAGMA rekey = ${_sqlString(key)}');
      await database.close();
      database = null;

      if (!await _validate(databasePath, key)) {
        throw StateError(
          'لم تجتز قاعدة بيانات المتصفح المشفرة فحص سلامة SQLite؛ '
          'تمت استعادة البيانات السابقة إن كانت موجودة.',
        );
      }
    } catch (error) {
      await database?.close();
      if (originalBytes != null) {
        await _factory.writeDatabaseBytes(databasePath, originalBytes);
      } else {
        await _factory.deleteDatabase(databasePath);
      }
      await _keyStore.clearPendingKey();
      throw StateError('تعذر إعداد تشفير قاعدة بيانات المتصفح: $error');
    }

    // Once the encrypted bytes have been validated, keep them even if opening
    // the writable handle or promoting the pending key is interrupted. The
    // pending slot remains available for the next startup to recover safely.
    final writable = await _openWritable(databasePath, key);
    try {
      await _keyStore.promotePendingKey();
    } catch (_) {
      await writable.close();
      rethrow;
    }
    return writable;
  }

  Future<Database> _openWritable(String path, String key) {
    return _factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: _schemaVersion,
        onConfigure: (db) async {
          // SQLite3MC requires the key pragma before all ordinary SQL.
          await db.execute('PRAGMA key = ${_sqlString(key)}');
          await _onConfigure(db);
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
  }

  Future<bool> _validate(String path, String key) async {
    Database? database;
    try {
      database = await _factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          onConfigure: (db) => db.execute('PRAGMA key = ${_sqlString(key)}'),
        ),
      );
      final integrity = await database.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty ||
          integrity.first.values.first.toString().toLowerCase() != 'ok') {
        return false;
      }
      final tables = await database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name IN ('app_users','devices')",
      );
      if (tables.length != 2) return false;
      final cipher = await database.rawQuery('PRAGMA cipher');
      return cipher.isNotEmpty;
    } catch (_) {
      return false;
    } finally {
      await database?.close();
    }
  }

  String _sqlString(String value) =>
      "'${value.replaceAll("'", "''")}'";
}
