/// Exact identifier matching for local inventory rows scanned by USB keyboard-wedge readers.
List<Map<String, Object?>> findDeviceRowsByScannedIdentifier(
  Iterable<Map<String, Object?>> devices,
  String rawCode,
) {
  final code = rawCode.trim().toLowerCase();
  if (code.isEmpty) return const [];

  return devices.where((device) {
    return const ['barcode', 'asset_number', 'serial_number'].any((field) {
      final value = device[field]?.toString().trim().toLowerCase();
      return value != null && value.isNotEmpty && value == code;
    });
  }).toList(growable: false);
}
