/// Validates a record's business identifier against records in the same bucket.
void validateUniqueRecordField({
  required Map<String, dynamic> candidate,
  required Iterable<Map<String, dynamic>> existing,
  required String field,
  required String label,
}) {
  final candidateId = (candidate['id'] ?? '').toString().trim();
  final value = (candidate[field] ?? '').toString().trim().toLowerCase();
  if (value.isEmpty) return;

  for (final record in existing) {
    if ((record['id'] ?? '').toString().trim() == candidateId) continue;
    final other = (record[field] ?? '').toString().trim().toLowerCase();
    if (other == value) {
      throw ArgumentError('يوجد سجل آخر يحمل $label نفسه: $value');
    }
  }
}
