import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Build-time capability spike only. This test proves the selected native
/// SQLite library can encrypt a legacy plaintext file and reject a wrong key.
/// Production activation additionally requires secure key storage and backup
/// migration; those are deliberately not enabled by this spike.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late String databasePath;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp('asset_flow_sqlite_mc_');
    databasePath = '${directory.path}/cipher-test.sqlite3';
  });

  tearDown(() async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  test('bundled SQLite3MC is present and can encrypt an existing database',
      () async {
    final key = List<int>.generate(32, (index) => index + 1)
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();

    Database? plain;
    try {
      plain = await databaseFactory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, version) async {
            await db.execute('CREATE TABLE sample (id INTEGER PRIMARY KEY, value TEXT NOT NULL)');
            await db.insert('sample', {'value': 'local-data'});
          },
        ),
      );

      // Upstream SQLite returns no row for this pragma. A non-empty result
      // proves that the encryption-capable SQLite3MC build is loaded.
      final cipher = await plain.rawQuery('PRAGMA cipher');
      expect(cipher, isNotEmpty);

      await plain.execute('PRAGMA journal_mode = DELETE');
      await plain.execute("PRAGMA hexrekey = '$key'");
      await plain.close();
      plain = null;
    } finally {
      await plain?.close();
    }

    final header = await File(databasePath).openRead(0, 16).fold<List<int>>(
      <int>[],
      (bytes, chunk) => bytes..addAll(chunk),
    );
    expect(
      String.fromCharCodes(header),
      isNot(startsWith('SQLite format 3')),
      reason: 'The on-disk header must no longer identify a plaintext SQLite file.',
    );

    Database? encrypted;
    try {
      encrypted = await databaseFactory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onConfigure: (db) async {
            await db.execute("PRAGMA hexkey = '$key'");
          },
        ),
      );
      final integrity = await encrypted.rawQuery('PRAGMA integrity_check');
      expect(integrity.single.values.single, 'ok');
      final rows = await encrypted.query('sample');
      expect(rows.single['value'], 'local-data');
      await encrypted.close();
      encrypted = null;
    } finally {
      await encrypted?.close();
    }

    await expectLater(
      () async {
        final wrongKey = await databaseFactory.openDatabase(
          databasePath,
          options: OpenDatabaseOptions(
            version: 1,
            onConfigure: (db) async {
              await db.execute("PRAGMA hexkey = '${List.filled(32, '00').join()}'");
            },
          ),
        );
        try {
          await wrongKey.rawQuery('SELECT * FROM sample');
        } finally {
          await wrongKey.close();
        }
      },
      throwsA(anything),
    );
  });
}
