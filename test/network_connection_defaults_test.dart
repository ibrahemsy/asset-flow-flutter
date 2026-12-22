import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/network_connection_defaults.dart';

void main() {
  test('selects the correct endpoint pair for each known cable connection', () {
    expect(endpointTypesForNetworkConnection('computer_to_outlet'), ['device', 'outlet_jack']);
    expect(endpointTypesForNetworkConnection('outlet_to_switch'), ['outlet_back', 'switch_port']);
    expect(endpointTypesForNetworkConnection('switch_to_switch'), ['switch_port', 'switch_port']);
    expect(endpointTypesForNetworkConnection('switch_to_hub'), ['switch_port', 'device']);
    expect(endpointTypesForNetworkConnection('hub_to_switch'), ['device', 'switch_port']);
    expect(endpointTypesForNetworkConnection('hub_to_hub'), ['device', 'device']);
    expect(endpointTypesForNetworkConnection('device_to_device'), ['device', 'device']);
  });

  test('leaves arbitrary connection endpoints under manual user control', () {
    expect(endpointTypesForNetworkConnection('other'), isNull);
    expect(endpointTypesForNetworkConnection('custom-connection'), isNull);
  });

  test('requires hub-classified devices only for hub connection endpoints', () {
    expect(networkConnectionRequiresHubDevice('switch_to_hub', 'device'), isTrue);
    expect(networkConnectionRequiresHubDevice('hub_to_switch', 'device'), isTrue);
    expect(networkConnectionRequiresHubDevice('hub_to_hub', 'device'), isTrue);
    expect(networkConnectionRequiresHubDevice('device_to_device', 'device'), isFalse);
    expect(networkConnectionRequiresHubDevice('switch_to_hub', 'switch_port'), isFalse);
  });

  test('filters direct cable endpoint choices to types accepted by its service', () {
    final labels = filterNetworkEndpointLabels(
      labels: const {
        'device': 'جهاز',
        'outlet_jack': 'واجهة مقبس',
        'outlet_back': 'الجهة الخلفية للمقبس',
        'switch_port': 'منفذ سويتش',
        'patch_panel_port': 'منفذ Patch Panel',
      },
      supportedTypes: const {
        'device',
        'outlet_jack',
        'outlet_back',
        'switch_port',
      },
    );

    expect(labels.keys, containsAll([
      'device',
      'outlet_jack',
      'outlet_back',
      'switch_port',
    ]));
    expect(labels.containsKey('patch_panel_port'), isFalse);
    expect(() => labels['patch_panel_port'] = 'invalid', throwsUnsupportedError);
  });

  test('recognizes common English and Arabic network hub categories', () {
    expect(isNetworkHubDeviceCategory('Hub'), isTrue);
    expect(isNetworkHubDeviceCategory('Network Hub'), isTrue);
    expect(isNetworkHubDeviceCategory('موزع شبكة'), isTrue);
    expect(isNetworkHubDeviceCategory('Switch'), isFalse);
    expect(isNetworkHubDeviceCategory(null), isFalse);
  });
}

