/// Reads switch port assignments written by both current and legacy schemas.
/// Legacy exports may use snake_case while the current editor writes camelCase.
List<Map<String, dynamic>> readSwitchPortMappings(Map<String, dynamic> record) {
  final raw = record['portMappings'] ?? record['port_mappings'];
  if (raw is! List) return <Map<String, dynamic>>[];
  return raw.whereType<Map>().map((entry) {
    final mapping = Map<String, dynamic>.from(entry);
    mapping['portNumber'] ??= mapping['port_number'];
    mapping['pointNumber'] ??= mapping['point_number'];
    mapping['officeLocation'] ??= mapping['office_location'];
    mapping['connectedDevice'] ??= mapping['connected_device'];
    mapping['connectionType'] ??= mapping['connection_type'];
    mapping['deviceId'] ??= mapping['device_id'];
    return mapping;
  }).toList(growable: false);
}
