/// Builds the relational port rows sent to the Supabase atomic switch RPC.
///
/// A port may be registered before its physical port number is known. Blank
/// port numbers are represented as SQL NULL; assigned numbers remain unique
/// and within the physical switch capacity.
List<Map<String, dynamic>> buildNetworkSwitchPortPayload({
  required String switchId,
  required int portsCount,
  required List<dynamic> mappings,
}) {
  if (switchId.trim().isEmpty) {
    throw ArgumentError('معرّف السويتش مطلوب');
  }
  if (portsCount < 1) {
    throw ArgumentError('عدد منافذ السويتش غير صالح');
  }
  if (mappings.length > portsCount) {
    throw ArgumentError('عدد الأجهزة المسجلة يتجاوز سعة السويتش');
  }

  final seenPorts = <int>{};
  final seenDevices = <String>{};
  final rows = <Map<String, dynamic>>[];

  for (var index = 0; index < mappings.length; index++) {
    final raw = mappings[index];
    if (raw is! Map) {
      throw ArgumentError('بيانات أحد منافذ السويتش غير صالحة');
    }
    final mapping = Map<String, dynamic>.from(raw);
    final rawPort = (mapping['portNumber'] ?? '').toString().trim();
    final portNumber = rawPort.isEmpty ? null : int.tryParse(rawPort);
    if (rawPort.isNotEmpty &&
        (portNumber == null || portNumber < 1 || portNumber > portsCount)) {
      throw ArgumentError('رقم منفذ خارج نطاق السويتش');
    }
    if (portNumber != null && !seenPorts.add(portNumber)) {
      throw ArgumentError('أرقام المنافذ يجب أن تكون غير مكررة');
    }

    final rawDeviceId = (mapping['deviceId'] ?? '').toString().trim();
    final deviceId = rawDeviceId.isEmpty ? null : rawDeviceId;
    if (deviceId != null && !seenDevices.add(deviceId)) {
      throw ArgumentError('لا يمكن ربط الجهاز نفسه بأكثر من منفذ');
    }

    final suppliedId = (mapping['id'] ?? '').toString().trim();
    rows.add({
      'id': suppliedId.isNotEmpty ? suppliedId : 'swp_${switchId}_${index + 1}',
      'port_number': portNumber,
      'point_number': (mapping['pointNumber'] ?? '').toString().trim(),
      'office_location': (mapping['officeLocation'] ?? '').toString().trim(),
      'device_id': deviceId,
      'connected_device_label': (mapping['connectedDevice'] ?? '').toString().trim(),
      'notes': (mapping['notes'] ?? '').toString().trim(),
    });
  }
  return rows;
}
