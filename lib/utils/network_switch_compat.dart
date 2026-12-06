/// Reads switch port assignments written by current and legacy schemas.
///
/// Older exports use snake_case while the current editor writes camelCase.
/// When both aliases exist, a populated current value wins; an empty current
/// value does not hide a populated legacy value.
List<Map<String, dynamic>> readSwitchPortMappings(Map<String, dynamic> record) {
  final current = record['portMappings'];
  final legacy = record['port_mappings'];
  final raw = current is List && current.isNotEmpty
      ? current
      : legacy is List
          ? legacy
          : current is List
              ? current
              : const <dynamic>[];
  if (raw is! List) return <Map<String, dynamic>>[];

  dynamic readAlias(Map<String, dynamic> map, String currentKey, String legacyKey) {
    final currentValue = map[currentKey];
    final legacyValue = map[legacyKey];
    if (currentValue == null ||
        (currentValue is String && currentValue.trim().isEmpty)) {
      return legacyValue ?? currentValue;
    }
    return currentValue;
  }

  return raw.whereType<Map>().map((entry) {
    final mapping = Map<String, dynamic>.from(entry);
    mapping['portNumber'] = readAlias(mapping, 'portNumber', 'port_number');
    mapping['pointNumber'] = readAlias(mapping, 'pointNumber', 'point_number');
    mapping['officeLocation'] = readAlias(mapping, 'officeLocation', 'office_location');
    mapping['connectedDevice'] = readAlias(mapping, 'connectedDevice', 'connected_device');
    mapping['connectionType'] = readAlias(mapping, 'connectionType', 'connection_type');
    mapping['deviceId'] = readAlias(mapping, 'deviceId', 'device_id');
    return mapping;
  }).toList(growable: false);
}
