import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_ffi/sqflite_ffi.dart';

final bool isEncryptionSupported = true;
final bool isWindowsPlatform = Platform.isWindows;

Future<void> initializeDatabaseFactory() async {
  // Use the same bundled SQLite3MC engine on Windows, Android and iOS so
  // the encryption coordinator can apply the same crash-safe key lifecycle
  // and plaintext-to-encrypted migration on every native target.
  sqfliteFfiInit();
  databaseFactory = sqfliteDatabaseFactoryFfi;
}

Future<String> defaultDatabasePath() async {
  final support = await getApplicationSupportDirectory();
  return p.join(support.path, 'data', 'asset_flow.sqlite3');
}

Future<void> ensureDatabaseDirectory(String filePath) async {
  final directory = Directory(p.dirname(filePath));
  if (!await directory.exists()) await directory.create(recursive: true);
}
