import 'dart:io';

import 'local_database_key_store.dart';

typedef LocalSupportDirectoryCleaner = Future<void> Function(
  Directory supportDirectory,
);

/// Destructive reset used only when the Windows installer explicitly starts
/// the app with --reset-local-data. The flag is passed only for that launch;
/// no persistent marker is kept, so a later reinstall can reset again.
class FreshStartReset {
  FreshStartReset({LocalSupportDirectoryCleaner? cleanDirectory})
      : _cleanDirectory = cleanDirectory ?? _deleteSupportContents;

  final LocalSupportDirectoryCleaner _cleanDirectory;

  Future<void> run({
    required Directory supportDirectory,
    required LocalDatabaseKeyStore keyStore,
  }) async {
    if (!await supportDirectory.exists()) {
      await supportDirectory.create(recursive: true);
    }

    // Remove the app-owned files before deleting their encryption keys.
    // If filesystem cleanup fails, retaining the keys keeps any surviving
    // encrypted database readable; clearing keys first could strand it.
    await _cleanDirectory(supportDirectory);

    // If secure-storage cleanup fails, a repeated explicit reset can retry.
    // No database or attachment remains to be stranded by a partial key wipe.
    await keyStore.clearAllKeys();
  }

  static Future<void> _deleteSupportContents(Directory supportDirectory) async {
    await for (final entity in supportDirectory.list(followLinks: false)) {
      await entity.delete(recursive: true);
    }
  }
}
