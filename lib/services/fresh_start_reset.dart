import 'dart:io';

import 'package:path/path/path.dart' as p;

import 'local_database_key_store.dart';

/// One-time destructive reset for the dedicated fresh-start Windows build.
/// Only the application's support directory and its two SQLite encryption
/// credentials are touched. The marker is retained to make the reset
/// idempotent across later launches.
class FreshStartReset {
  static const markerName = '.asset_flow_fresh_start_20261216_done';

  Future<void> run({
    required Directory supportDirectory,
    required LocalDatabaseKeyStore keyStore,
  }) async {
    if (!await supportDirectory.exists()) {
      await supportDirectory.create(recursive: true);
    }

    final marker = File(p.join(supportDirectory.path, markerName));
    if (await marker.exists()) return;

    await keyStore.clearAllKeys();

    await for (final entity in supportDirectory.list(followLinks: false)) {
      if (p.equals(entity.path, marker.path)) continue;
      await entity.delete(recursive: true);
    }

    await marker.writeAsString(
      'Fresh-start reset completed. Do not delete this marker.',
      flush: true,
    );
  }
}
