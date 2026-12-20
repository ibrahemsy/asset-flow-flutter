import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'local_database_key_store.dart';

/// Web never opens a filesystem-encrypted SQLite database. The active Web
/// database uses IndexedDB and the platform adapter reports encryption as
/// unsupported, so this implementation is a defensive compile-time fallback.
class LocalDatabaseEncryptionCoordinator {
  LocalDatabaseEncryptionCoordinator({
    required DatabaseFactory databaseFactory,
    required LocalDatabaseKeyStore keyStore,
    required Future<void> Function(Database db) onConfigure,
    required Future<void> Function(Database db, int version) onCreate,
    required Future<void> Function(Database db, int oldVersion, int newVersion)
        onUpgrade,
    required int schemaVersion,
  });

  Future<Database> open(String databasePath) async {
    throw UnsupportedError(
      'Filesystem-encrypted SQLite is unavailable in the browser. '
      'Use the IndexedDB-backed Web database instead.',
    );
  }
}
