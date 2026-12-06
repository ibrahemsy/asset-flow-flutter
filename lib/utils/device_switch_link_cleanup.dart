/// Detaches a deleted inventory device from switch ports without deleting
/// the physical port assignment or its human-readable history.
Map<String, dynamic> detachDeviceFromSwitchMappings(
  Map<String, dynamic> switchRecord, {
  required String deviceId,
  required String fallbackName,
}) {
  final updated = Map<String, dynamic>.from(switchRecord);

  List<Map<String, dynamic>> detach(List<dynamic> rawMappings) {
    final mappings = <Map<String, dynamic>>[];
    for (final raw in rawMappings) {
      if (raw is! Map) continue;
      final mapping = Map<String, dynamic>.from(raw);
      final linkedIds = [
        mapping['deviceId'],
        mapping['device_id'],
      ].map((value) => (value ?? '').toString().trim());
      if (linkedIds.contains(deviceId)) {
        if (mapping.containsKey('device_id')) mapping['device_id'] = '';
        if (mapping.containsKey('deviceId') ||
            !mapping.containsKey('device_id')) {
          mapping['deviceId'] = '';
        }

        final description = [
          mapping['connectedDevice'],
          mapping['connected_device'],
        ]
            .map((value) => (value ?? '').toString().trim())
            .firstWhere((value) => value.isNotEmpty, orElse: () => '');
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
    return mappings;
  }

  // Legacy records can contain both aliases during a gradual schema migration.
  // Update each independently so each mapping retains its original key style.
  final camelMappings = updated['portMappings'];
  if (camelMappings is List) {
    updated['portMappings'] = detach(camelMappings);
  }

  final snakeMappings = updated['port_mappings'];
  if (snakeMappings is List) {
    updated['port_mappings'] = detach(snakeMappings);
  }

  return updated;
}
