import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;

import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_database_key_store.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart'
    show
        SqfliteFfiWebOptions,
        createDatabaseFactoryFfiWeb,
        sqfliteFfiWebEncryptedDatabasePath;

class _MemorySecureStore implements SecureKeyValueStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

Future<void> _initializeChromeTestFactory() async {
  // flutter test --platform chrome serves the package root, whereas the real
  // Flutter Web build serves the contents of web/ at the site root.
  databaseFactory = createDatabaseFactoryFfiWeb(
    options: SqfliteFfiWebOptions(
      sqlite3WasmUri: Uri.parse('/web/sqlite3mc.wasm'),
      sharedWorkerUri: Uri.parse('/web/sqflite_sw.js?wasm=sqlite3mc'),
    ),
  );
}

void main() {
  if (!kIsWeb) {
    test('encrypted IndexedDB runtime is browser-only', () {}, skip: true);
    return;
  }

  TestWidgetsFlutterBinding.ensureInitialized();

  test('Web SQLite3MC encrypts IndexedDB and preserves data across reopen', () async {
    final name = 'asset_flow_web_${DateTime.now().microsecondsSinceEpoch}.db';
    final path = sqfliteFfiWebEncryptedDatabasePath(name);
    final secureStore = _MemorySecureStore();
    final keyStore = LocalDatabaseKeyStore(storage: secureStore);
    final local = LocalDatabase.forTesting(
      path,
      enableEncryption: true,
      keyStore: keyStore,
      initializeFactory: _initializeChromeTestFactory,
    );

    try {
      final db = await local.database;
      final now = DateTime.now().toUtc().toIso8601String();
      await db.insert('devices', {
        'id': 'browser-device-1',
        'name': 'browser-secret-marker',
        'status': 'available',
        'created_at': now,
        'updated_at': now,
      });
      final original = await databaseFactory.readDatabaseBytes(path);
      expect(original, isNotEmpty);
      expect(
        String.fromCharCodes(original.take(16)),
        isNot(startsWith('SQLite format 3')),
      );
      expect(String.fromCharCodes(original), isNot(contains('browser-secret-marker')));
      expect(await keyStore.readActiveKey(), isNotNull);
      await local.close();

      final reopened = LocalDatabase.forTesting(
        path,
        enableEncryption: true,
        keyStore: keyStore,
        initializeFactory: _initializeChromeTestFactory,
      );
      final reopenedDb = await reopened.database;
      final rows = await reopenedDb.query(
        'devices',
        where: 'id = ?',
        whereArgs: ['browser-device-1'],
      );
      expect(rows, hasLength(1));
      expect(rows.single['name'], 'browser-secret-marker');
      await reopened.close();

      final wrongStore = _MemorySecureStore();
      final wrongKeyStore = LocalDatabaseKeyStore(storage: wrongStore);
      await wrongKeyStore.replaceActiveKey(List.filled(32, '00').join());
      final wrongKeyDatabase = LocalDatabase.forTesting(
        path,
        enableEncryption: true,
        keyStore: wrongKeyStore,
        initializeFactory: _initializeChromeTestFactory,
      );
      await expectLater(
        wrongKeyDatabase.database,
        throwsA(anything),
      );
      final afterRejectedOpen = await databaseFactory.readDatabaseBytes(path);
      expect(Uint8List.fromList(afterRejectedOpen), Uint8List.fromList(original));
    } finally {
      await local.close();
      await databaseFactory.deleteDatabase(path);
    }
  });
}
