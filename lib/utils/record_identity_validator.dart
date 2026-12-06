/// Normalizes phone numbers for duplicate detection without changing their
/// stored/displayed representation. Arabic and Persian digits are converted
/// to ASCII and common visual separators are ignored.
String normalizePhoneIdentity(String value) {
  const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
  const persianDigits = '۰۱۲۳۴۵۶۷۸۹';
  final normalized = StringBuffer();
  for (final rune in value.trim().runes) {
    final char = String.fromCharCode(rune);
    final arabicIndex = arabicDigits.indexOf(char);
    final persianIndex = persianDigits.indexOf(char);
    if (arabicIndex >= 0) {
      normalized.write(arabicIndex);
    } else if (persianIndex >= 0) {
      normalized.write(persianIndex);
    } else if (!RegExp(r'[\\s().-]').hasMatch(char)) {
      normalized.write(char);
    }
  }
  return normalized.toString().toLowerCase();
}

/// Validates a record's business identifier against records in the same bucket.
void validateUniqueRecordField({
  required Map<String, dynamic> candidate,
  required Iterable<Map<String, dynamic>> existing,
  required String field,
  required String label,
}) {
  final candidateId = (candidate['id'] ?? '').toString().trim();
  final rawValue = (candidate[field] ?? '').toString().trim();
  final value = field == 'phoneNumber'
      ? normalizePhoneIdentity(rawValue)
      : rawValue.toLowerCase();
  if (value.isEmpty) return;

  for (final record in existing) {
    if ((record['id'] ?? '').toString().trim() == candidateId) continue;
    final rawOther = (record[field] ?? '').toString().trim();
    final other = field == 'phoneNumber'
        ? normalizePhoneIdentity(rawOther)
        : rawOther.toLowerCase();
    if (other == value) {
      throw ArgumentError('يوجد سجل آخر يحمل $label نفسه: $rawValue');
    }
  }
}
