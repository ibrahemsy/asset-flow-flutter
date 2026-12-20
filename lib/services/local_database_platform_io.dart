import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as desktop;
import 'package:sqflite_ffi/sqflite_ffi.dart' as mobile;

final bool isEncryptionSupported = true;
final bool isWindowsPlatform = Platform.isWindows;
const bool isWebPlatform = false;

Future<void> initializeDatabaseFactory() async {
  // Windows/Linux/macOS keep the desktop FFI factory. Android/iOS use the
  // Flutter FFI plugin factory so its database isolate is shared correctly.
  // Both factories use the same bundled SQLite3MC build hook and therefore
  // the same crash-safe encrypted-database coordinator.
  if (Platform.isAndroid || Platform.isIOS) {
    mobile.sqfliteFfiInit();
    mobile.databaseFactory = mobile.sqfliteDatabaseFactoryFfi;
  } else {
    desktop.sqfliteFfiInit();
    desktop.databaseFactory = desktop.databaseFactoryFfi;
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
