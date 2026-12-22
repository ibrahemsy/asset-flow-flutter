import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/network_topology.dart';

void main() {
  test('includes saved room-to-switch and switch-to-switch cables', () {
    final connections = buildNetworkTopologyConnections(cables: [
      {
        'id': 'cable-room-switch',
        'cable_number': 'CAB-001',
        'connection_type': 'outlet_to_switch',
        'endpoint_a_type': 'outlet_jack',
        'endpoint_a_label': 'غرفة 205 / نقطة A-01 / RJ45 1',
        'endpoint_b_type': 'switch_port',
        'endpoint_b_label': 'SW-01 — منفذ 8',
        'cable_type': 'Cat6',
        'length_m': 12,
        'status': 'installed',
      },
      {
        'id': 'cable-switch-switch',
        'cable_number': 'CAB-002',
        'connection_type': 'switch_to_switch',
        'endpoint_a_type': 'switch_port',
        'endpoint_a_label': 'SW-01 — منفذ 24',
        'endpoint_b_type': 'switch_port',
        'endpoint_b_label': 'SW-02 — منفذ 24',
        'cable_type': 'Fiber',
        'length_m': 40,
        'status': 'installed',
      },
    ]);

    expect(connections, hasLength(2));
    expect(connections.first['topology_source'], 'direct_cable');
    expect(connections.first['endpoint_a_label'], contains('غرفة 205'));
    expect(connections.first['endpoint_b_label'], 'SW-01 — منفذ 8');
    expect(connections.last['endpoint_a_label'], 'SW-01 — منفذ 24');
    expect(connections.last['endpoint_b_label'], 'SW-02 — منفذ 24');
  });

  test('projects route segments with route identity and both saved endpoints', () {
    final connections = buildNetworkTopologyConnections(
      routes: [
        {'id': 'route-1', 'route_code': 'RT-01', 'name': 'مسار الطابق الأول', 'usage_type': 'شبكة طبية'},
      ],
      segmentsByRoute: {
        'route-1': [
          {
            'id': 'segment-1',
            'cable_number': 'CAB-RT-01',
            'from_type': 'outlet_jack',
            'from_id': 'jack-1',
            'from_label': 'غرفة 101 / RJ45 2',
            'to_type': 'switch_port',
            'to_id': 'switch-port-1',
            'to_label': 'SW-02 — منفذ 3',
            'cable_type': 'Cat6A',
            'length_m': 18,
            'length_kind': 'actual',
            'status': 'installed',
          },
        ],
      },
    );

    expect(connections, hasLength(1));
    expect(connections.single['topology_source'], 'route_segment');
    expect(connections.single['route_name'], 'مسار الطابق الأول');
    expect(connections.single['usage_type'], 'شبكة طبية');
    expect(connections.single['endpoint_a_label'], 'غرفة 101 / RJ45 2');
    expect(connections.single['endpoint_b_label'], 'SW-02 — منفذ 3');
  });

  test('returns an empty topology when no connection records exist', () {
    expect(buildNetworkTopologyConnections(), isEmpty);
  });
}
