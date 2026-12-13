/// Performs a bounded ZIP central-directory inspection before inflation.
///
/// The validator accepts only single-disk ZIP archives using stored/deflate
/// entries. It checks both header copies, data descriptors and entry ranges
/// before the archive decoder is allowed to allocate expanded payloads.
class LocalBackupArchiveValidator {
  LocalBackupArchiveValidator._();

  static const int maximumArchiveBytes = 512 * 1024 * 1024;
  static const int maximumExpandedBytes = 1024 * 1024 * 1024;
  static const int maximumEntries = 10000;
  static const int _endOfCentralDirectorySignature = 0x06054b50;
  static const int _centralDirectorySignature = 0x02014b50;
  static const int _localFileHeaderSignature = 0x04034b50;
  static const int _dataDescriptorSignature = 0x08074b50;
  static const int _supportedFlags = 0x080e; // deflate options, descriptor, UTF-8.

  static void validate(List<int> bytes) {
    if (bytes.length < 22 || bytes.length > maximumArchiveBytes) {
      throw const FormatException('حجم ملف النسخة الاحتياطية غير صالح أو يتجاوز الحد المسموح.');
    }

    final minimumOffset = bytes.length > 65557 ? bytes.length - 65557 : 0;
    var endOffset = -1;
    for (var offset = bytes.length - 22; offset >= minimumOffset; offset--) {
      if (_u32(bytes, offset) != _endOfCentralDirectorySignature) continue;
      final commentLength = _u16(bytes, offset + 20);
      if (offset + 22 + commentLength == bytes.length) {
        endOffset = offset;
        break;
      }
    }
    if (endOffset < 0) {
      throw const FormatException('بنية ملف ZIP غير مكتملة أو غير صالحة.');
    }

    final diskNumber = _u16(bytes, endOffset + 4);
    final centralDisk = _u16(bytes, endOffset + 6);
    final entriesOnDisk = _u16(bytes, endOffset + 8);
    final entryCount = _u16(bytes, endOffset + 10);
    final centralSize = _u32(bytes, endOffset + 12);
    final centralOffset = _u32(bytes, endOffset + 16);

    if (diskNumber != 0 ||
        centralDisk != 0 ||
        entriesOnDisk != entryCount ||
        entryCount == 0 ||
        entryCount > maximumEntries ||
        entryCount == 0xffff ||
        centralSize == 0xffffffff ||
        centralOffset == 0xffffffff ||
        centralOffset + centralSize != endOffset) {
      throw const FormatException('النسخة متعددة الأجزاء أو تستخدم امتداد ZIP غير مدعوم أو غير آمن.');
    }

    var cursor = centralOffset;
    var expandedBytes = 0;
    final centralEnd = centralOffset + centralSize;
    final localRanges = <({int start, int end})>[];

    for (var index = 0; index < entryCount; index++) {
      if (cursor + 46 > centralEnd ||
          _u32(bytes, cursor) != _centralDirectorySignature) {
        throw const FormatException('فهرس ملفات النسخة الاحتياطية تالف.');
      }

      final flags = _u16(bytes, cursor + 8);
      final compression = _u16(bytes, cursor + 10);
      final crc = _u32(bytes, cursor + 16);
      final compressedSize = _u32(bytes, cursor + 20);
      final uncompressedSize = _u32(bytes, cursor + 24);
      final nameLength = _u16(bytes, cursor + 28);
      final extraLength = _u16(bytes, cursor + 30);
      final commentLength = _u16(bytes, cursor + 32);
      final diskStart = _u16(bytes, cursor + 34);
      final localOffset = _u32(bytes, cursor + 42);
      final recordEnd = cursor + 46 + nameLength + extraLength + commentLength;

      final unsupportedFlags = flags & ~_supportedFlags;
      final invalidDeflateFlags = compression != 8 && (flags & 0x0006) != 0;
      if (recordEnd > centralEnd ||
          diskStart != 0 ||
          compressedSize == 0xffffffff ||
          uncompressedSize == 0xffffffff ||
          localOffset == 0xffffffff ||
          unsupportedFlags != 0 ||
          invalidDeflateFlags ||
          (compression != 0 && compression != 8)) {
        throw const FormatException('تحتوي النسخة على امتداد ZIP أو طريقة ضغط غير مدعومة أو غير آمنة.');
      }

      expandedBytes += uncompressedSize;
      if (expandedBytes > maximumExpandedBytes) {
        throw const FormatException('الحجم المتوقع بعد فك الضغط يتجاوز الحد المسموح.');
      }

      if (localOffset + 30 > centralOffset ||
          _u32(bytes, localOffset) != _localFileHeaderSignature) {
        throw const FormatException('ترويسة أحد ملفات النسخة الاحتياطية غير صالحة.');
      }

      final localFlags = _u16(bytes, localOffset + 6);
      final localCompression = _u16(bytes, localOffset + 8);
      final localCrc = _u32(bytes, localOffset + 14);
      final localCompressedSize = _u32(bytes, localOffset + 18);
      final localUncompressedSize = _u32(bytes, localOffset + 22);
      final localNameLength = _u16(bytes, localOffset + 26);
      final localExtraLength = _u16(bytes, localOffset + 28);
      final dataOffset = localOffset + 30 + localNameLength + localExtraLength;
      final dataEnd = dataOffset + compressedSize;
      final hasDescriptor = (flags & 0x0008) != 0;

      if (localFlags != flags ||
          localCompression != compression ||
          localNameLength != nameLength ||
          dataOffset > centralOffset ||
          dataEnd > centralOffset ||
          (!hasDescriptor &&
              (localCrc != crc ||
                  localCompressedSize != compressedSize ||
                  localUncompressedSize != uncompressedSize)) ||
          (hasDescriptor &&
              !(_isZeroOrEqual(localCrc, crc) &&
                  _isZeroOrEqual(localCompressedSize, compressedSize) &&
                  _isZeroOrEqual(localUncompressedSize, uncompressedSize)))) {
        throw const FormatException('بيانات أحد ملفات النسخة الاحتياطية غير متطابقة أو خارج حدود الأرشيف.');
      }

      for (var nameIndex = 0; nameIndex < nameLength; nameIndex++) {
        if (bytes[cursor + 46 + nameIndex] !=
            bytes[localOffset + 30 + nameIndex]) {
          throw const FormatException('اسم الملف في فهرس ZIP لا يطابق ترويسة الملف.');
        }
      }

      var entryEnd = dataEnd;
      if (hasDescriptor) {
        var descriptorOffset = dataEnd;
        if (_u32(bytes, descriptorOffset) == _dataDescriptorSignature) {
          descriptorOffset += 4;
        }
        if (descriptorOffset + 12 > centralOffset ||
            _u32(bytes, descriptorOffset) != crc ||
            _u32(bytes, descriptorOffset + 4) != compressedSize ||
            _u32(bytes, descriptorOffset + 8) != uncompressedSize) {
          throw const FormatException('واصف بيانات أحد ملفات النسخة الاحتياطية غير صالح.');
        }
        entryEnd = descriptorOffset + 12;
      }

      localRanges.add((start: localOffset, end: entryEnd));
      cursor = recordEnd;
    }

    if (cursor != centralEnd) {
      throw const FormatException('توجد بيانات غير متوقعة في فهرس النسخة الاحتياطية.');
    }

    localRanges.sort((a, b) => a.start.compareTo(b.start));
    for (var index = 1; index < localRanges.length; index++) {
      if (localRanges[index].start < localRanges[index - 1].end) {
        throw const FormatException('تتداخل ملفات النسخة الاحتياطية داخل أرشيف ZIP.');
      }
    }
  }

  static bool _isZeroOrEqual(int local, int central) =>
      local == 0 || local == central;

  static int _u16(List<int> bytes, int offset) {
    if (offset < 0 || offset + 2 > bytes.length) {
      throw const FormatException('ملف ZIP مبتور.');
    }
    return (bytes[offset] & 0xff) | ((bytes[offset + 1] & 0xff) << 8);
  }

  static int _u32(List<int> bytes, int offset) {
    if (offset < 0 || offset + 4 > bytes.length) {
      throw const FormatException('ملف ZIP مبتور.');
    }
    return (bytes[offset] & 0xff) |
        ((bytes[offset + 1] & 0xff) << 8) |
        ((bytes[offset + 2] & 0xff) << 16) |
        ((bytes[offset + 3] & 0xff) << 24);
  }
}
