import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Isolated native-library capability test. It does not enable encryption in
/// the application database; that requires a separate migration coordinator.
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
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('SQLite3MC encrypts a file and rejects an incorrect key', () async {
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
      expect(await plain.rawQuery('PRAGMA cipher'), isNotEmpty);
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
    expect(String.fromCharCodes(header), isNot(startsWith('SQLite format 3')));

    Database? encrypted;
    try {
      encrypted = await databaseFactory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onConfigure: (db) async => db.execute("PRAGMA hexkey = '$key'"),
        ),
      );
      expect((await encrypted.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');
      expect((await encrypted.query('sample')).single['value'], 'local-data');
      await encrypted.close();
      encrypted = null;
    } finally {
      await encrypted?.close();
    }

    await expectLater(() async {
      final wrong = await databaseFactory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onConfigure: (db) async => db.execute(
            "PRAGMA hexkey = '${List.filled(32, '00').join()}'",
          ),
        ),
      );
      try {
        await wrong.rawQuery('SELECT * FROM sample');
      } finally {
        await wrong.close();
      }
    }, throwsA(anything));
  });
}
