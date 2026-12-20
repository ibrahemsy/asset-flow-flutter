import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart'
    show
        SqfliteFfiWebOptions,
        createDatabaseFactoryFfiWeb,
        sqfliteFfiWebEncryptedDatabasePath;

const bool isEncryptionSupported = true;
const bool isWindowsPlatform = false;
const bool isWebPlatform = true;

/// Web uses SQLite3MC compiled to WebAssembly. The VFS encrypts the
/// IndexedDB-backed database; the passphrase itself is kept by the
/// browser's WebCrypto-backed flutter_secure_storage implementation.
Future<void> initializeDatabaseFactory() async {
  databaseFactory = createDatabaseFactoryFfiWeb(
    options: SqfliteFfiWebOptions(
      sqlite3WasmUri: Uri.parse('sqlite3mc.wasm'),
      // A distinct worker URL prevents sharing a worker initialized with the
      // unencrypted sqlite3.wasm image.
      sharedWorkerUri: Uri.parse('sqflite_sw.js?wasm=sqlite3mc'),
    ),
  );
}

Future<String> defaultDatabasePath() async =>
    sqfliteFfiWebEncryptedDatabasePath('asset_flow.sqlite3');

Future<void> ensureDatabaseDirectory(String filePath) async {
  // The Web implementation persists the encrypted VFS file in IndexedDB.
}
