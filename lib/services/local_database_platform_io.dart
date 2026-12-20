import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final bool isEncryptionSupported = Platform.isWindows;
final bool isWindowsPlatform = Platform.isWindows;

Future<void> initializeDatabaseFactory() async {
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  } else {
    databaseFactory = sqflite.databaseFactory;
  }
}

Future<String> defaultDatabasePath() async {
  final support = await getApplicationSupportDirectory();
  return p.join(support.path, 'data', 'asset_flow.sqlite3');
}

Future<void> ensureDatabaseDirectory(String filePath) async {
  final directory = Directory(p.dirname(filePath));
  if (!await directory.exists()) await directory.create(recursive: true);
}
