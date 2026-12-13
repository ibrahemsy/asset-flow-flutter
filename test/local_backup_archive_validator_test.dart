import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_backup_archive_validator.dart';

void main() {
  List<int> makeArchive({bool twoFiles = false}) {
    final archive = Archive()
      ..addFile(ArchiveFile('database/asset_flow.sqlite3', 4, [1, 2, 3, 4]));
    if (twoFiles) {
      archive.addFile(ArchiveFile('attachments/example.bin', 3, [5, 6, 7]));
    }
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

  int centralOffset(List<int> bytes) {
    final end = findEndRecord(bytes);
    return ByteData.sublistView(Uint8List.fromList(bytes))
        .getUint32(end + 16, Endian.little);
  }

  test('accepts a valid application backup archive', () {
    expect(() => LocalBackupArchiveValidator.validate(makeArchive()), returnsNormally);
  });

  test('rejects a central directory declaring an excessive expanded size', () {
    final bytes = Uint8List.fromList(makeArchive());
    final offset = centralOffset(bytes);
    ByteData.sublistView(bytes).setUint32(
      offset + 24,
      LocalBackupArchiveValidator.maximumExpandedBytes + 1,
      Endian.little,
    );

    expect(
      () => LocalBackupArchiveValidator.validate(bytes),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects unsupported general purpose flags', () {
    final bytes = Uint8List.fromList(makeArchive());
    final offset = centralOffset(bytes);
    final data = ByteData.sublistView(bytes);
    data.setUint16(offset + 8, 0x0040, Endian.little);

    expect(
      () => LocalBackupArchiveValidator.validate(bytes),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects local header metadata that differs from the central directory', () {
    final bytes = Uint8List.fromList(makeArchive());
    // The first local file header starts at byte zero; CRC is at offset 14.
    ByteData.sublistView(bytes).setUint32(14, 0x12345678, Endian.little);

    expect(
      () => LocalBackupArchiveValidator.validate(bytes),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects overlapping local file entries', () {
    final bytes = Uint8List.fromList(makeArchive(twoFiles: true));
    final offset = centralOffset(bytes);
    final data = ByteData.sublistView(bytes);
    final firstNameLength = data.getUint16(offset + 28, Endian.little);
    final firstExtraLength = data.getUint16(offset + 30, Endian.little);
    final firstCommentLength = data.getUint16(offset + 32, Endian.little);
    final second = offset + 46 + firstNameLength + firstExtraLength + firstCommentLength;
    data.setUint32(second + 42, 0, Endian.little);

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
