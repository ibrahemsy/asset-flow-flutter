import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart' show databaseFactoryFfiWeb;

const bool isEncryptionSupported = false;
const bool isWindowsPlatform = false;

Future<void> initializeDatabaseFactory() async {
  databaseFactory = databaseFactoryFfiWeb;
}

Future<String> defaultDatabasePath() async => 'asset_flow.sqlite3';

Future<void> ensureDatabaseDirectory(String filePath) async {
  // The Web implementation persists SQLite in IndexedDB; it has no filesystem path.
}
