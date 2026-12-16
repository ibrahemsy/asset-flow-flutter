import 'dart:io';

import 'package:path/path.dart' as p;

import 'local_database_key_store.dart';

/// Destructive reset used only when the Windows installer explicitly starts
/// the app with --reset-local-data. The flag is passed only for that launch;
/// no persistent marker is kept, so a later reinstall can reset again.
class FreshStartReset {
  Future<void> run({
    required Directory supportDirectory,
    required LocalDatabaseKeyStore keyStore,
  }) async {
    if (!await supportDirectory.exists()) {
      await supportDirectory.create(recursive: true);
    }

    // Remove encryption credentials before deleting database files. This
    // invalidates any old encrypted database if a partial deletion occurs.
    await keyStore.clearAllKeys();

    await for (final entity in supportDirectory.list(followLinks: false)) {
      await entity.delete(recursive: true);
    }
  }
}
