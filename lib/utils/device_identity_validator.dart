/// Prevents accidental duplicate inventory identities while allowing updates
/// to the same record. Empty optional identifiers are ignored.
void validateDeviceIdentity(
  Map<String, dynamic> candidate,
  Iterable<Map<String, dynamic>> existing,
) {
  final candidateId = (candidate['id'] ?? '').toString().trim();
  const fields = <String, String>{
    'serialNumber': 'الرقم التسلسلي',
    'barcode': 'الباركود',
    'assetNumber': 'رقم العهدة / المالي',
  };

  for (final entry in fields.entries) {
    final value = (candidate[entry.key] ?? '').toString().trim().toLowerCase();
    if (value.isEmpty) continue;
    for (final record in existing) {
      if ((record['id'] ?? '').toString().trim() == candidateId) continue;
      final other = (record[entry.key] ?? '').toString().trim().toLowerCase();
      if (other == value) {
        throw ArgumentError('يوجد جهاز آخر مسجل بنفس ${entry.value}: $value');
      }
    }
  }
}
