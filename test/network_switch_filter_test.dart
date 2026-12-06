import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/network_switch_filter.dart';

void main() {
  final switches = <Map<String, dynamic>>[
    {
      'id': 'sw-1',
      'name': 'Core Switch',
      'switchNumber': 'SW-24',
      'model': 'Cisco Catalyst',
      'location': 'الطابق الثاني',
      'portMappings': [
        {
          'portNumber': 8,
          'pointNumber': 'P-208',
          'officeLocation': 'مكتب الاتصالات',
          'connectedDevice': 'حاسوب الراصد',
          'deviceId': 'device-42',
          'connectionType': 'internal',
          'ipAddress': '10.20.0.8',
        },
      ],
    },
    {
      'id': 'sw-2',
      'name': 'Access Switch',
      'switchNumber': 'SW-48',
      'model': 'Aruba',
      'location': 'الطابق الأول',
      'portMappings': [],
    },
  ];

  test('searches switch number, name, model and location', () {
    expect(filterNetworkSwitches(switches, 'sw-24'), hasLength(1));
    expect(filterNetworkSwitches(switches, 'aruba'), hasLength(1));
    expect(filterNetworkSwitches(switches, 'الطابق الثاني'), hasLength(1));
  });

  test('searches port numbers, points, offices and linked devices', () {
    expect(filterNetworkSwitches(switches, 'P-208'), hasLength(1));
    expect(filterNetworkSwitches(switches, 'مكتب الاتصالات'), hasLength(1));
    expect(filterNetworkSwitches(switches, 'حاسوب الراصد'), hasLength(1));
    expect(filterNetworkSwitches(switches, 'device-42'), hasLength(1));
    expect(filterNetworkSwitches(switches, '10.20.0.8'), hasLength(1));
  });

  test('returns all switches for an empty query', () {
    expect(filterNetworkSwitches(switches, '  '), hasLength(2));
  });

  test('returns no results for an unmatched query', () {
    expect(filterNetworkSwitches(switches, 'unknown-switch'), isEmpty);
  });
}
