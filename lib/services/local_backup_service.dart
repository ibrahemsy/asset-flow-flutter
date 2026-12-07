import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'local_database.dart';

/// Creates and restores portable SQLite database snapshots on the same device.
class LocalBackupService {
  LocalBackupService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;

  Future<String?> exportDatabase() async {
    final destination = await FilePicker.platform.saveFile(
      dialogTitle: 'حفظ نسخة احتياطية لقاعدة البيانات',
      fileName: 'asset_flow_backup.sqlite3',
      type: FileType.custom,
      allowedExtensions: ['sqlite3'],
    );
    if (destination == null) return null;

    final db = await _database.database;
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    await _database.close();

    final source = await _databaseFile();
    await File(source.path).copy(destination);
    return destination;
  }

  /// Validates the candidate snapshot before replacing the live database.
  /// The selected backup is never copied over the live file before validation.
  Future<void> restoreDatabase() async {
    final selection = await FilePicker.platform.pickFiles(
      dialogTitle: 'اختيار نسخة قاعدة بيانات للاستعادة',
      type: FileType.custom,
      allowedExtensions: ['sqlite3'],
      allowMultiple: false,
    );
    if (selection == null || selection.files.single.path == null) return;

    final source = File(selection.files.single.path!);
    final support = await getApplicationSupportDirectory();
    final dataDirectory = Directory(p.join(support.path, 'data'));
    await dataDirectory.create(recursive: true);
    final candidatePath = p.join(dataDirectory.path, 'restore_candidate.sqlite3');
    final candidate = await source.copy(candidatePath);

    Database? validationDb;
    try {
      validationDb = await databaseFactory.openDatabase(
        candidate.path,
        options: OpenDatabaseOptions(readOnly: true),
      );
      final integrity = await validationDb.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw const FormatException('فشل فحص سلامة ملف النسخة الاحتياطية.');
      }
      final tables = await validationDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'app_users'",
      );
      if (tables.isEmpty) {
        throw const FormatException('الملف المحدد ليس نسخة صالحة من Asset Flow.');
      }
    } finally {
      await validationDb?.close();
    }

    await _database.close();
    final liveFile = await _databaseFile();
    for (final suffix in ['', '-wal', '-shm']) {
      final sidecar = File('${liveFile.path}$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
    await candidate.copy(liveFile.path);
    if (await candidate.exists()) await candidate.delete();
  }

  Future<File> _databaseFile() async {
    final support = await getApplicationSupportDirectory();
    return File(p.join(support.path, 'data', 'asset_flow.sqlite3'));
  }
}
