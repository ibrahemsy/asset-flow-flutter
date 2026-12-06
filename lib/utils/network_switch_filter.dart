/// Filters network switches by their identifying details and port mappings.
List<Map<String, dynamic>> filterNetworkSwitches(
  List<Map<String, dynamic>> switches,
  String query,
) {
  final normalizedQuery = query.trim().toLowerCase();
  if (normalizedQuery.isEmpty) return switches;

  return switches.where((item) {
    final ports = item['portMappings'] is List
        ? item['portMappings'] as List
        : const [];
    final portDetails = ports.map((raw) {
      if (raw is! Map) return '';
      return [
        raw['portNumber'],
        raw['port_number'],
        raw['pointNumber'],
        raw['officeLocation'],
        raw['connectedDevice'],
        raw['deviceId'],
        raw['connectionType'],
        raw['ipAddress'],
        raw['notes'],
      ].where((value) => value != null).join(' ');
    }).join(' ');

    final searchableText = [
      item['name'],
      item['switchNumber'],
      item['switch_number'],
      item['model'],
      item['location'],
      item['notes'],
      item['status'],
      portDetails,
    ].where((value) => value != null).join(' ').toLowerCase();

    return searchableText.contains(normalizedQuery);
  }).toList();
}
