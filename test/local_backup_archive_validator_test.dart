import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_backup_archive_validator.dart';

void main() {
  List<int> makeArchive() {
    final archive = Archive()
      ..addFile(ArchiveFile('database/asset_flow.sqlite3', 4, [1, 2, 3, 4]));
    return ZipEncoder().encode(archive)!;
  }

  int findEndRecord(List<int> bytes) {
    for (var i = bytes.length - 22; i >= 0; i--) {
      if (bytes[i] == 0x50 &&
          bytes[i + 1] == 0x4b &&
          bytes[i + 2] == 0x05 &&
          bytes[i + 3] == 0x06) {
        return i;
      }
    }
    throw StateError('ZIP end record not found');
  }

  test('accepts a valid application backup archive', () {
    expect(() => LocalBackupArchiveValidator.validate(makeArchive()), returnsNormally);
  });

  test('rejects a central directory declaring an excessive expanded size', () {
    final bytes = Uint8List.fromList(makeArchive());
    final end = findEndRecord(bytes);
    final centralOffset = ByteData.sublistView(bytes).getUint32(end + 16, Endian.little);
    ByteData.sublistView(bytes).setUint32(
      centralOffset + 24,
      LocalBackupArchiveValidator.maximumExpandedBytes + 1,
      Endian.little,
    );

    expect(
      () => LocalBackupArchiveValidator.validate(bytes),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects malformed and truncated ZIP archives', () {
    expect(
      () => LocalBackupArchiveValidator.validate([0, 1, 2, 3]),
      throwsA(isA<FormatException>()),
    );
    final bytes = makeArchive().toList()..removeLast();
    expect(
      () => LocalBackupArchiveValidator.validate(bytes),
      throwsA(isA<FormatException>()),
    );
  });
}
