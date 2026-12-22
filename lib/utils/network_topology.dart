import 'dart:math' as math;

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

/// A physical endpoint shared by one or more cable edges.
class NetworkTopologyNode {
  const NetworkTopologyNode({
    required this.key,
    required this.label,
    required this.type,
    required this.connectionCount,
  });

  final String key;
  final String label;
  final String type;
  final int connectionCount;
}

/// One saved cable or route segment connecting two topology nodes.
class NetworkTopologyEdge {
  const NetworkTopologyEdge({
    required this.key,
    required this.fromKey,
    required this.toKey,
    required this.cableNumber,
    required this.cableType,
    required this.status,
    required this.routeName,
    required this.sourceLabel,
    required this.lengthMeters,
  });

  final String key;
  final String fromKey;
  final String toKey;
  final String cableNumber;
  final String cableType;
  final String status;
  final String routeName;
  final String sourceLabel;
  final double? lengthMeters;
}

class NetworkTopologyGraph {
  const NetworkTopologyGraph({required this.nodes, required this.edges});

  final List<NetworkTopologyNode> nodes;
  final List<NetworkTopologyEdge> edges;
}

/// Merges repeated endpoint IDs so a switch port or jack is drawn once even
/// when it participates in several cables.
NetworkTopologyGraph buildNetworkTopologyGraph(
  List<Map<String, Object?>> connections,
) {
  String? textValue(Object? value) {
    final text = value?.toString().trim();
    return text == null || text.isEmpty ? null : text;
  }

  final labels = <String, String>{};
  final types = <String, String>{};
  final counts = <String, int>{};
  final edges = <NetworkTopologyEdge>[];

  String addEndpoint({
    required String type,
    required String? id,
    required String? label,
    required int connectionIndex,
    required String side,
  }) {
    final endpointLabel = label ?? id ?? 'طرف غير محدد';
    final identity = id ?? label ?? 'unresolved-$connectionIndex-$side';
    final key = '$type::$identity';
    labels.putIfAbsent(key, () => endpointLabel);
    types.putIfAbsent(key, () => type);
    counts.update(key, (count) => count + 1, ifAbsent: () => 1);
    return key;
  }

  for (var index = 0; index < connections.length; index++) {
    final connection = connections[index];
    final fromType = textValue(
          connection['endpoint_a_type'] ?? connection['from_type'],
        ) ??
        'unknown';
    final toType = textValue(
          connection['endpoint_b_type'] ?? connection['to_type'],
        ) ??
        'unknown';
    final fromId = textValue(
      connection['endpoint_a_id'] ?? connection['from_id'],
    );
    final toId = textValue(
      connection['endpoint_b_id'] ?? connection['to_id'],
    );
    final fromLabel = textValue(
      connection['endpoint_a_label'] ?? connection['from_label'],
    );
    final toLabel = textValue(
      connection['endpoint_b_label'] ?? connection['to_label'],
    );

    final fromKey = addEndpoint(
      type: fromType,
      id: fromId,
      label: fromLabel,
      connectionIndex: index,
      side: 'a',
    );
    final toKey = addEndpoint(
      type: toType,
      id: toId,
      label: toLabel,
      connectionIndex: index,
      side: 'b',
    );

    final length = connection['length_m'];
    edges.add(NetworkTopologyEdge(
      key: textValue(connection['id']) ?? 'connection-$index',
      fromKey: fromKey,
      toKey: toKey,
      cableNumber: textValue(connection['cable_number']) ??
          textValue(connection['id']) ??
          'وصلة ${index + 1}',
      cableType: textValue(connection['cable_type']) ?? '',
      status: textValue(connection['status']) ?? 'unknown',
      routeName: textValue(connection['route_name']) ?? '',
      sourceLabel: textValue(connection['topology_source_label']) ?? '',
      lengthMeters: length is num ? length.toDouble() : null,
    ));
  }

  final nodes = labels.keys.map((key) => NetworkTopologyNode(
    key: key,
    label: labels[key]!,
    type: types[key]!,
    connectionCount: counts[key]!,
  )).toList()
    ..sort((a, b) => a.label.compareTo(b.label));

  return NetworkTopologyGraph(nodes: nodes, edges: edges);
}

class NetworkTopologyPoint {
  const NetworkTopologyPoint(this.x, this.y);

  final double x;
  final double y;
}

class NetworkTopologyLayout {
  const NetworkTopologyLayout({
    required this.positions,
    required this.width,
    required this.height,
  });

  final Map<String, NetworkTopologyPoint> positions;
  final double width;
  final double height;
}

/// Deterministic layered layout. Each connected component starts at its
/// highest-degree endpoint, then expands by hop distance.
NetworkTopologyLayout layoutNetworkTopologyGraph(NetworkTopologyGraph graph) {
  const nodeWidth = 176.0;
  const horizontalGap = 88.0;
  const verticalGap = 42.0;
  const nodeHeight = 88.0;
  const componentGap = 74.0;

  if (graph.nodes.isEmpty) {
    return const NetworkTopologyLayout(
      positions: {},
      width: 720,
      height: 260,
    );
  }

  final nodeByKey = {for (final node in graph.nodes) node.key: node};
  final adjacency = <String, Set<String>>{
    for (final node in graph.nodes) node.key: <String>{},
  };
  for (final edge in graph.edges) {
    adjacency[edge.fromKey]?.add(edge.toKey);
    adjacency[edge.toKey]?.add(edge.fromKey);
  }

  final remaining = nodeByKey.keys.toSet();
  final positions = <String, NetworkTopologyPoint>{};
  var componentTop = 36.0;
  var maxDepth = 0;

  while (remaining.isNotEmpty) {
    final seed = remaining.first;
    final component = <String>{};
    final discover = <String>[seed];
    while (discover.isNotEmpty) {
      final current = discover.removeLast();
      if (!component.add(current)) continue;
      for (final neighbor in adjacency[current] ?? const <String>{}) {
        if (!component.contains(neighbor)) discover.add(neighbor);
      }
    }
    remaining.removeAll(component);

    final orderedRoots = component.toList()
      ..sort((a, b) {
        final degree = (adjacency[b]?.length ?? 0)
            .compareTo(adjacency[a]?.length ?? 0);
        return degree != 0 ? degree : a.compareTo(b);
      });
    final root = orderedRoots.first;
    final distances = <String, int>{root: 0};
    final queue = <String>[root];
    while (queue.isNotEmpty) {
      final current = queue.removeAt(0);
      for (final neighbor in adjacency[current] ?? const <String>{}) {
        if (!distances.containsKey(neighbor)) {
          distances[neighbor] = distances[current]! + 1;
          queue.add(neighbor);
        }
      }
    }

    final layers = <int, List<String>>{};
    for (final key in component) {
      final depth = distances[key] ?? 0;
      layers.putIfAbsent(depth, () => <String>[]).add(key);
      if (depth > maxDepth) maxDepth = depth;
    }
    for (final layer in layers.values) {
      layer.sort((a, b) =>
          nodeByKey[a]!.label.compareTo(nodeByKey[b]!.label));
    }

    var componentRows = 1;
    for (final entry in layers.entries) {
      if (entry.value.length > componentRows) {
        componentRows = entry.value.length;
      }
      for (var row = 0; row < entry.value.length; row++) {
        positions[entry.value[row]] = NetworkTopologyPoint(
          36 + entry.key * (nodeWidth + horizontalGap),
          componentTop + row * (nodeHeight + verticalGap),
        );
      }
    }
    componentTop += componentRows * (nodeHeight + verticalGap) +
        componentGap;
  }

  return NetworkTopologyLayout(
    positions: positions,
    width: math.max(720, 72 + (maxDepth + 1) *
        (nodeWidth + horizontalGap)).toDouble(),
    height: math.max(260, componentTop).toDouble(),
  );
}
