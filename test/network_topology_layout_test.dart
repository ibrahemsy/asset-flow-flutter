import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/network_topology.dart';

void main() {
  test('merges a shared switch port into one node across several cables', () {
    final graph = buildNetworkTopologyGraph([
      {
        'id': 'cable-1',
        'cable_number': 'CAB-001',
        'endpoint_a_type': 'outlet_jack',
        'endpoint_a_id': 'jack-1',
        'endpoint_a_label': 'غرفة 101 / RJ45 1',
        'endpoint_b_type': 'switch_port',
        'endpoint_b_id': 'port-1',
        'endpoint_b_label': 'SW-01 — منفذ 1',
        'status': 'installed',
      },
      {
        'id': 'cable-2',
        'cable_number': 'CAB-002',
        'endpoint_a_type': 'switch_port',
        'endpoint_a_id': 'port-1',
        'endpoint_a_label': 'SW-01 — منفذ 1',
        'endpoint_b_type': 'device',
        'endpoint_b_id': 'device-1',
        'endpoint_b_label': 'خادم الملفات',
        'status': 'installed',
      },
    ]);

    expect(graph.nodes, hasLength(3));
    final sharedPort = graph.nodes.singleWhere(
      (node) => node.key == 'switch_port::port-1',
    );
    expect(sharedPort.connectionCount, 2);
    expect(sharedPort.label, 'SW-01 — منفذ 1');
    expect(graph.edges, hasLength(2));
  });

  test('keeps endpoint identity type-aware and includes route edges', () {
    final graph = buildNetworkTopologyGraph([
      {
        'id': 'route-1:segment-1',
        'cable_number': 'CAB-RT-01',
        'from_type': 'outlet_jack',
        'from_id': 'shared-id',
        'from_label': 'واجهة المقبس',
        'to_type': 'patch_panel_port',
        'to_id': 'panel-port-1',
        'to_label': 'PP-01 / 1',
        'status': 'installed',
        'route_name': 'مسار الطابق الأول',
        'topology_source_label': 'مقطع ضمن مسار',
      },
      {
        'id': 'cable-2',
        'endpoint_a_type': 'outlet_back',
        'endpoint_a_id': 'shared-id',
        'endpoint_a_label': 'الجهة الخلفية للمقبس',
        'endpoint_b_type': 'switch_port',
        'endpoint_b_id': 'port-2',
        'endpoint_b_label': 'SW-02 — منفذ 2',
        'status': 'spare',
      },
    ]);

    expect(graph.nodes, hasLength(4));
    expect(graph.nodes.map((node) => node.type),
        containsAll(['outlet_jack', 'outlet_back', 'patch_panel_port', 'switch_port']));
    expect(graph.edges.first.routeName, 'مسار الطابق الأول');
    expect(graph.edges.first.sourceLabel, 'مقطع ضمن مسار');
  });

  test('produces stable positions for each node in connected components', () {
    final graph = buildNetworkTopologyGraph([
      {
        'id': 'c1',
        'endpoint_a_type': 'device',
        'endpoint_a_id': 'a',
        'endpoint_a_label': 'الجهاز أ',
        'endpoint_b_type': 'switch_port',
        'endpoint_b_id': 'p1',
        'endpoint_b_label': 'السويتش / 1',
      },
      {
        'id': 'c2',
        'endpoint_a_type': 'switch_port',
        'endpoint_a_id': 'p1',
        'endpoint_a_label': 'السويتش / 1',
        'endpoint_b_type': 'switch_port',
        'endpoint_b_id': 'p2',
        'endpoint_b_label': 'السويتش / 2',
      },
      {
        'id': 'c3',
        'endpoint_a_type': 'device',
        'endpoint_a_id': 'b',
        'endpoint_a_label': 'الجهاز ب',
        'endpoint_b_type': 'outlet_jack',
        'endpoint_b_id': 'j1',
        'endpoint_b_label': 'مقبس الشبكة',
      },
    ]);

    final firstLayout = layoutNetworkTopologyGraph(graph);
    final secondLayout = layoutNetworkTopologyGraph(graph);
    expect(firstLayout.positions.keys, containsAll(graph.nodes.map((n) => n.key)));
    expect(firstLayout.positions.keys.toSet(), secondLayout.positions.keys.toSet());
    expect(firstLayout.positions['device::a']!.x, greaterThan(
      firstLayout.positions['switch_port::p1']!.x,
    ));
    expect(firstLayout.positions['device::b']!.y,
        greaterThan(firstLayout.positions['device::a']!.y));
    expect(firstLayout.width, greaterThan(500));
    expect(firstLayout.height, greaterThan(260));
  });

  test('returns a safe empty layout for an empty graph', () {
    final layout = layoutNetworkTopologyGraph(
      const NetworkTopologyGraph(nodes: [], edges: []),
    );
    expect(layout.positions, isEmpty);
    expect(layout.width, 720);
    expect(layout.height, 260);
  });
}
