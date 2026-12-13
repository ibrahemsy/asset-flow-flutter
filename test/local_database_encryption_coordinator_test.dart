import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:asset_flow_flutter/services/local_database_encryption_coordinator.dart';
import 'package:asset_flow_flutter/services/local_database_key_store.dart';

class _MemoryStore implements SecureKeyValueStore {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late String livePath;
  late _MemoryStore backend;
  late LocalDatabaseKeyStore keyStore;

  Future<void> configure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    await db.execute('PRAGMA journal_mode = WAL');
    await db.execute('PRAGMA busy_timeout = 5000');
  }

  Future<void> createSchema(Database db, int version) async {
    await db.execute('CREATE TABLE app_users (id TEXT PRIMARY KEY, username TEXT NOT NULL)');
    await db.execute('CREATE TABLE devices (id TEXT PRIMARY KEY, name TEXT NOT NULL)');
    await db.insert('devices', {'id': 'device-1', 'name': 'Test workstation'});
  }

  Future<void> upgradeSchema(Database db, int oldVersion, int newVersion) async {}

  LocalDatabaseEncryptionCoordinator coordinator() =>
      LocalDatabaseEncryptionCoordinator(
        databaseFactory: databaseFactory,
        keyStore: keyStore,
        onConfigure: configure,
        onCreate: createSchema,
        onUpgrade: upgradeSchema,
        schemaVersion: 1,
      );

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp('asset_flow_encrypted_db_');
    livePath = '${directory.path}/asset_flow.sqlite3';
    backend = _MemoryStore();
    keyStore = LocalDatabaseKeyStore(storage: backend);
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('creates a new encrypted database and reopens it with its stored key', () async {
    final db = await coordinator().open(livePath);
    expect((await db.query('devices')).single['name'], 'Test workstation');
    await db.close();

    final bytes = await File(livePath).openRead(0, 16).fold<List<int>>(
      <int>[],
      (all, chunk) => all..addAll(chunk),
    );
    expect(String.fromCharCodes(bytes), isNot(startsWith('SQLite format 3')));
    expect(await keyStore.readActiveKey(), isNotNull);

    final reopened = await coordinator().open(livePath);
    expect((await reopened.query('devices')).single['id'], 'device-1');
    await reopened.close();
  });

  test('migrates a plaintext database without losing existing records', () async {
    final plain = await databaseFactory.openDatabase(
      livePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: createSchema,
      ),
    );
    await plain.insert('devices', {'id': 'device-2', 'name': 'Printer'});
    await plain.close();

    final encrypted = await coordinator().open(livePath);
    final rows = await encrypted.query('devices', orderBy: 'id');
    expect(rows.map((row) => row['id']).toList(), ['device-1', 'device-2']);
    await encrypted.close();

    final header = await File(livePath).openRead(0, 16).fold<List<int>>(
      <int>[],
      (all, chunk) => all..addAll(chunk),
    );
    expect(String.fromCharCodes(header), isNot(startsWith('SQLite format 3')));
    expect(await keyStore.readActiveKey(), isNotNull);
    expect(await File('$livePath.plaintext-recovery').exists(), isFalse);
    expect(await File('$livePath.encrypted-staging').exists(), isFalse);
  });

  test('refuses a wrong key and leaves encrypted database bytes unchanged', () async {
    final db = await coordinator().open(livePath);
    await db.close();
    final before = await File(livePath).readAsBytes();

    backend.values[LocalDatabaseKeyStore.activeKeyName] = List.filled(32, '00').join();
    await expectLater(coordinator().open(livePath), throwsA(isA<StateError>()));

    expect(await File(livePath).readAsBytes(), before);
  });

  test('retries a corrupt interrupted first-run staging file safely', () async {
    await keyStore.stageNewKey();
    await File('$livePath.encrypted-staging').writeAsString('partial database');

    final db = await coordinator().open(livePath);
    expect((await db.query('devices')).single['id'], 'device-1');
    await db.close();

    expect(await File(livePath).exists(), isTrue);
    expect(await File('$livePath.encrypted-staging').exists(), isFalse);
    expect(await keyStore.readActiveKey(), isNotNull);
  });

  test('preserves an invalid plaintext recovery file instead of trusting it', () async {
    final recovery = File('$livePath.plaintext-recovery');
    await recovery.writeAsString('not a sqlite database');

    await expectLater(coordinator().open(livePath), throwsA(isA<StateError>()));

    expect(await recovery.exists(), isTrue);
    expect(await recovery.readAsString(), 'not a sqlite database');
    expect(await File(livePath).exists(), isFalse);
    expect(await keyStore.readActiveKey(), isNull);
  });

  test('recovers a valid encrypted staging file after interrupted first install', () async {
    final key = await keyStore.stageNewKey();
    final stagingPath = '$livePath.encrypted-staging';
    final staged = await databaseFactory.openDatabase(
      stagingPath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) async => db.execute("PRAGMA hexkey = '$key'"),
        onCreate: createSchema,
      ),
    );
    await staged.close();

    final db = await coordinator().open(livePath);
    expect((await db.query('devices')).single['name'], 'Test workstation');
    await db.close();
    expect(await keyStore.readActiveKey(), key);
    expect(await File(livePath).exists(), isTrue);
  });
  test('promotes an imported pending key after opening a restored encrypted database', () async {
    final original = await coordinator().open(livePath);
    await original.insert('devices', {'id': 'old-device', 'name': 'Old database'});
    await original.close();
    final previousKey = await keyStore.readActiveKey();
    expect(previousKey, isNotNull);

    final restoredKey = 'ab'.padRight(64, 'c');
    final restoredPath = '${directory.path}/restored.sqlite3';
    final restored = await databaseFactory.openDatabase(
      restoredPath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) async => db.execute("PRAGMA hexkey = '$restoredKey'"),
        onCreate: createSchema,
      ),
    );
    await restored.insert('devices', {'id': 'restored-device', 'name': 'Restored database'});
    await restored.close();

    await keyStore.stageRestoredKey(restoredKey);
    await File(restoredPath).copy(livePath);

    final reopened = await coordinator().open(livePath);
    final rows = await reopened.query('devices', orderBy: 'id');
    expect(rows.map((row) => row['id']).toList(), ['device-1', 'restored-device']);
    await reopened.close();

    expect(await keyStore.readActiveKey(), restoredKey);
    expect(await keyStore.readPendingKey(), isNull);
    expect(await keyStore.readActiveKey(), isNot(previousKey));
  });

  test('keeps the current database and active key when a staged restore key is wrong', () async {
    final original = await coordinator().open(livePath);
    await original.insert('devices', {'id': 'keep-device', 'name': 'Keep this record'});
    await original.close();
    final activeKey = await keyStore.readActiveKey();
    expect(activeKey, isNotNull);

    final wrongPendingKey = 'de'.padRight(64, 'f');
    await keyStore.stageRestoredKey(wrongPendingKey);

    final reopened = await coordinator().open(livePath);
    final rows = await reopened.query('devices', orderBy: 'id');
    expect(rows.map((row) => row['id']), contains('keep-device'));
    await reopened.close();

    expect(await keyStore.readActiveKey(), activeKey);
    expect(await keyStore.readPendingKey(), isNull);
  });

}
