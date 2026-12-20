import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:asset_flow_flutter/services/local_database.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('native SQLite3MC database is encrypted and readable', (tester) async {
    final localDatabase = LocalDatabase.instance;
    expect(localDatabase.encryptionEnabled, isTrue);

    final db = await localDatabase.database;
    final cipher = await db.rawQuery('PRAGMA cipher');
    expect(cipher, isNotEmpty);

    final version = await db.rawQuery('PRAGMA user_version');
    expect(version.single.values.single, 22);

    final integrity = await db.rawQuery('PRAGMA integrity_check');
    expect(integrity.single.values.single, 'ok');
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);

    final key = await localDatabase.readEncryptionKey();
    expect(key, isNotNull);
    expect(key, matches(RegExp(r'^[0-9a-f]{64}$')));

    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('app_settings', {
      'key': 'native_encryption_smoke_test',
      'value': 'sqlite3mc-runtime-ok',
      'updated_at': now,
    });
    final saved = await db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: ['native_encryption_smoke_test'],
    );
    expect(saved.single['value'], 'sqlite3mc-runtime-ok');

    final supportDirectory = await getApplicationSupportDirectory();
    final databaseFile = File(
      p.join(supportDirectory.path, 'data', 'asset_flow.sqlite3'),
    );
    expect(await databaseFile.exists(), isTrue);
    final header = await databaseFile.openRead(0, 16).fold<List<int>>(
      <int>[],
      (bytes, chunk) => bytes..addAll(chunk),
    );
    expect(String.fromCharCodes(header), isNot(startsWith('SQLite format 3')));
  });
}
