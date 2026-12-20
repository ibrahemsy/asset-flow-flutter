import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart'
    show SqfliteFfiWebOptions, createDatabaseFactoryFfiWeb,
        sqfliteFfiWebEncryptedDatabasePath;

import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_database_key_store.dart';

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
  // The Chrome integration-test server serves web/ at its origin root.
  databaseFactory = createDatabaseFactoryFfiWeb(
    options: SqfliteFfiWebOptions(
      sqlite3WasmUri: Uri.parse('sqlite3mc.wasm'),
      sharedWorkerUri: Uri.parse('sqflite_sw.js?wasm=sqlite3mc'),
    ),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) return;

  testWidgets(
    'production Web database stores its key with the registered browser secure-storage plugin',
    (tester) async {
      const browserStorage = FlutterSecureStorage();
      await browserStorage.write(
        key: 'asset_flow_web_storage_probe',
        value: 'secure-storage-plugin-registered',
      );
      expect(
        await browserStorage.read(key: 'asset_flow_web_storage_probe'),
        'secure-storage-plugin-registered',
      );
      await browserStorage.delete(key: 'asset_flow_web_storage_probe');

      final local = LocalDatabase.instance;
      expect(local.encryptionEnabled, isTrue);

      final db = await local.database;
      final now = DateTime.now().toUtc().toIso8601String();
      final marker =
          'secure-storage-${DateTime.now().microsecondsSinceEpoch}';

      await db.insert('app_settings', {
        'key': marker,
        'value': 'secure-storage-runtime-ok',
        'updated_at': now,
      });

      final saved = await db.query(
        'app_settings',
        where: 'key = ?',
        whereArgs: [marker],
      );
      expect(saved, hasLength(1));
      expect(saved.single['value'], 'secure-storage-runtime-ok');

      final key = await local.readEncryptionKey();
      expect(key, matches(RegExp(r'^[0-9a-f]{64}$')));
      await local.close();
    },
  );

  testWidgets(
    'SQLite3MC encrypts IndexedDB and rejects the wrong key without data loss',
    (tester) async {
      final name =
          'asset_flow_web_${DateTime.now().microsecondsSinceEpoch}.db';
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
        expect(
          String.fromCharCodes(original),
          isNot(contains('browser-secret-marker')),
        );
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

        final afterRejectedOpen =
            await databaseFactory.readDatabaseBytes(path);
        expect(
          Uint8List.fromList(afterRejectedOpen),
          Uint8List.fromList(original),
        );
      } finally {
        await local.close();
        await databaseFactory.deleteDatabase(path);
      }
    },
  );
}
