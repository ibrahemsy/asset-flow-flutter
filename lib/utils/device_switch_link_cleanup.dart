/// Detaches a deleted inventory device from switch ports without deleting
/// the physical port assignment or its human-readable history.
Map<String, dynamic> detachDeviceFromSwitchMappings(
  Map<String, dynamic> switchRecord, {
  required String deviceId,
  required String fallbackName,
}) {
  final updated = Map<String, dynamic>.from(switchRecord);
  final rawMappings = updated['portMappings'] ?? updated['port_mappings'];
  if (rawMappings is! List) return updated;

  final mappings = <Map<String, dynamic>>[];
  for (final raw in rawMappings) {
    if (raw is! Map) continue;
    final mapping = Map<String, dynamic>.from(raw);
    final linkedId = (mapping['deviceId'] ?? mapping['device_id'] ?? '').toString();
    if (linkedId == deviceId) {
      mapping['deviceId'] = '';
      if (mapping.containsKey('device_id')) mapping['device_id'] = '';
      final description = (mapping['connectedDevice'] ?? '').toString().trim();
      if (description.isEmpty) {
        mapping['connectedDevice'] = fallbackName;
      }
    }
    mappings.add(mapping);
  }
  updated['portMappings'] = mappings;
  return updated;
}
