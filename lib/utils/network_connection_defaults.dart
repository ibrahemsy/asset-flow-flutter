const Map<String, List<String>> networkConnectionEndpointDefaults = {
  'computer_to_outlet': ['device', 'outlet_jack'],
  'outlet_to_switch': ['outlet_back', 'switch_port'],
  'switch_to_switch': ['switch_port', 'switch_port'],
  'switch_to_hub': ['switch_port', 'device'],
  'hub_to_switch': ['device', 'switch_port'],
  'hub_to_hub': ['device', 'device'],
  'device_to_device': ['device', 'device'],
};

List<String>? endpointTypesForNetworkConnection(String connectionType) {
  final defaults = networkConnectionEndpointDefaults[connectionType];
  return defaults == null ? null : List<String>.unmodifiable(defaults);
}

bool networkConnectionRequiresHubDevice(String connectionType, String endpointType) {
  if (endpointType != 'device') return false;
  return connectionType == 'switch_to_hub' || connectionType == 'hub_to_switch' || connectionType == 'hub_to_hub';
}

bool isNetworkHubDeviceCategory(Object? category) {
  final value = category?.toString().trim().toLowerCase() ?? '';
  return value == 'hub' || value.contains('network hub') || value.contains('موزع شبكة') || value.contains('موزع الشبكة');
}