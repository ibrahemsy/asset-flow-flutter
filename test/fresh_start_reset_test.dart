import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/fresh_start_reset.dart';
import 'package:asset_flow_flutter/services/local_database_key_store.dart';

class _MemoryStore implements SecureKeyValueStore {
  final values = <String, String>{};
  bool failNextActiveKeyDelete = false;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (key == LocalDatabaseKeyStore.activeKeyName &&
        failNextActiveKeyDelete) {
      failNextActiveKeyDelete = false;
      throw StateError('simulated secure-storage failure');
    }
    values.remove(key);
  }
}

void main() {
  late Directory root;
  late _MemoryStore storage;
  late LocalDatabaseKeyStore keys;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('asset_flow_fresh_start_');
    storage = _MemoryStore()
      ..values[LocalDatabaseKeyStore.activeKeyName] = List.filled(64, 'a').join()
      ..values[LocalDatabaseKeyStore.pendingKeyName] = List.filled(64, 'b').join();
    keys = LocalDatabaseKeyStore(storage: storage);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('preserves database and encryption keys when support cleanup fails', () async {
    await Directory('${root.path}/data').create();
    final database = File('${root.path}/data/asset_flow.sqlite3');
    await database.writeAsString('old encrypted database');

    final failingReset = FreshStartReset(
      cleanDirectory: (_) async {
        throw StateError('simulated filesystem cleanup failure');
      },
    );

    await expectLater(
      failingReset.run(supportDirectory: root, keyStore: keys),
      throwsA(isA<StateError>()),
    );

    expect(await database.exists(), isTrue);
    expect(await keys.readActiveKey(), isNotNull);
    expect(await keys.readPendingKey(), isNotNull);

    // A later successful explicit reset can safely finish the operation.
    await FreshStartReset().run(supportDirectory: root, keyStore: keys);
    expect(await database.exists(), isFalse);
    expect(await keys.readActiveKey(), isNull);
    expect(await keys.readPendingKey(), isNull);
  });

  test('retries secure-storage cleanup after a partial key deletion', () async {
    await Directory('${root.path}/data').create();
    final database = File('${root.path}/data/asset_flow.sqlite3');
    await database.writeAsString('old encrypted database');
    storage.failNextActiveKeyDelete = true;

    await expectLater(
      FreshStartReset().run(supportDirectory: root, keyStore: keys),
      throwsA(isA<StateError>()),
    );

    // Files are deliberately removed before credentials. A partial secure
    // storage failure must not leave an encrypted database without its key.
    expect(await database.exists(), isFalse);
    expect(await keys.readActiveKey(), isNotNull);
    expect(await keys.readPendingKey(), isNull);

    // Re-running the explicitly requested reset completes the cleanup.
    await FreshStartReset().run(supportDirectory: root, keyStore: keys);
    expect(await keys.readActiveKey(), isNull);
    expect(await keys.readPendingKey(), isNull);
  });

  test('clears app support contents and both encryption keys', () async {
    await Directory('${root.path}/data').create();
    await File('${root.path}/data/asset_flow.sqlite3').writeAsString('old db');
    await Directory('${root.path}/attachments').create();
    await File('${root.path}/attachments/old.bin').writeAsString('old attachment');

    await FreshStartReset().run(supportDirectory: root, keyStore: keys);

    expect(await Directory('${root.path}/data').exists(), isFalse);
    expect(await Directory('${root.path}/attachments').exists(), isFalse);
    expect(await keys.readActiveKey(), isNull);
    expect(await keys.readPendingKey(), isNull);

    // An explicit reset on a later installer run must not be blocked by a
    // marker left by an earlier installation.
    await File('${root.path}/new-user-file.txt').writeAsString('new data');
    storage.values[LocalDatabaseKeyStore.activeKeyName] = List.filled(64, 'c').join();
    await FreshStartReset().run(supportDirectory: root, keyStore: keys);
    expect(await File('${root.path}/new-user-file.txt').exists(), isFalse);
    expect(await keys.readActiveKey(), isNull);
  });
}
