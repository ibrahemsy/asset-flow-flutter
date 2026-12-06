/// Detaches a deleted inventory device from switch ports without deleting
/// the physical port assignment or its human-readable history.
Map<String, dynamic> detachDeviceFromSwitchMappings(
  Map<String, dynamic> switchRecord, {
  required String deviceId,
  required String fallbackName,
}) {
  final updated = Map<String, dynamic>.from(switchRecord);
  final usesSnakeCaseMappings = !updated.containsKey('portMappings') &&
      updated.containsKey('port_mappings');
  final rawMappings = updated['portMappings'] ?? updated['port_mappings'];
  if (rawMappings is! List) return updated;

  final mappings = <Map<String, dynamic>>[];
  for (final raw in rawMappings) {
    if (raw is! Map) continue;
    final mapping = Map<String, dynamic>.from(raw);
    final linkedId = (mapping['deviceId'] ?? mapping['device_id'] ?? '').toString();
    if (linkedId == deviceId) {
      if (mapping.containsKey('device_id')) mapping['device_id'] = '';
      if (mapping.containsKey('deviceId') || !mapping.containsKey('device_id')) {
        mapping['deviceId'] = '';
      }

      final description =
          (mapping['connectedDevice'] ?? mapping['connected_device'] ?? '')
              .toString()
              .trim();
      if (description.isEmpty) {
        if (mapping.containsKey('connected_device')) {
          mapping['connected_device'] = fallbackName;
        }
        if (mapping.containsKey('connectedDevice') ||
            !mapping.containsKey('connected_device')) {
          mapping['connectedDevice'] = fallbackName;
        }
      }
    }
    mappings.add(mapping);
  }

  if (usesSnakeCaseMappings) {
    updated['port_mappings'] = mappings;
  } else {
    updated['portMappings'] = mappings;
    if (updated.containsKey('port_mappings')) {
      updated['port_mappings'] = mappings;
    }
  }
  return updated;
}
