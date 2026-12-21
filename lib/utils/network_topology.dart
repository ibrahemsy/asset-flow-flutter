/// Converts saved physical cables and cable-route segments into one
/// topology list for the offline network map.
List<Map<String, Object?>> buildNetworkTopologyConnections({
  List<Map<String, Object?>> cables = const [],
  List<Map<String, Object?>> routes = const [],
  Map<String, List<Map<String, Object?>>> segmentsByRoute = const {},
}) {
  final connections = <Map<String, Object?>>[];

  for (final cable in cables) {
    connections.add({
      ...cable,
      'topology_source': 'direct_cable',
      'topology_source_label': 'وصلة مسجلة',
      'endpoint_a_label': cable['endpoint_a_label'] ?? cable['endpoint_a_id'],
      'endpoint_b_label': cable['endpoint_b_label'] ?? cable['endpoint_b_id'],
    });
  }

  for (final route in routes) {
    final routeId = route['id']?.toString() ?? '';
    final segments = segmentsByRoute[routeId] ?? const <Map<String, Object?>>[];
    for (final segment in segments) {
      connections.add({
        ...segment,
        'id': '${routeId}:${segment['id']}',
        'topology_source': 'route_segment',
        'topology_source_label': 'مقطع ضمن مسار',
        'route_name': route['name'],
        'route_code': route['route_code'],
        'usage_type': route['usage_type'],
        'endpoint_a_label': segment['from_label'] ?? segment['from_id'],
        'endpoint_b_label': segment['to_label'] ?? segment['to_id'],
      });
    }
  }

  return connections;
}
