/// Pure validation for switch port assignments, shared by persistence and tests.
void validateNetworkSwitch(
  Map<String, dynamic> item, {
  Iterable<Map<String, dynamic>> existing = const [],
}) {
  final number = (item['switchNumber'] ?? item['switch_number'] ?? '').toString().trim().toLowerCase();
  final id = (item['id'] ?? '').toString().trim();
  if (number.isNotEmpty) {
    for (final other in existing) {
      if ((other['id'] ?? '').toString().trim() == id) continue;
      final otherNumber = (other['switchNumber'] ?? other['switch_number'] ?? '').toString().trim().toLowerCase();
      if (otherNumber == number) {
        throw ArgumentError('رقم السويتش مسجل مسبقاً: $number');
      }
    }
  }
  final rawCount = item['portsCount'] ?? item['ports_count'];
  final maxPorts = int.tryParse((rawCount ?? '').toString());
  if (maxPorts == null || maxPorts < 1) {
    throw ArgumentError('عدد منافذ السويتش غير صالح');
  }

  final mappings = item['portMappings'] ?? item['port_mappings'];
  if (mappings == null) return;
  if (mappings is! List) {
    throw ArgumentError('قائمة توصيلات منافذ السويتش غير صالحة');
  }

  if (mappings.length > maxPorts) {
    throw ArgumentError('عدد توصيلات المنافذ يتجاوز السعة الفعلية للسويتش');
  }

  final seenPorts = <int>{};
  final seenDevices = <String>{};
  for (final raw in mappings) {
    if (raw is! Map) {
      throw ArgumentError('يوجد توصيل منفذ بتنسيق غير صالح');
    }
    final mapping = Map<String, dynamic>.from(raw);
    final rawPort = (mapping['portNumber'] ?? mapping['port_number'] ?? '').toString().trim();
    final device = (mapping['deviceId'] ?? mapping['device_id'] ?? '').toString().trim();

    // An unassigned port is allowed while the physical cabling is pending.
    if (rawPort.isNotEmpty) {
      final port = int.tryParse(rawPort);
      if (port == null || port < 1 || port > maxPorts || !seenPorts.add(port)) {
        throw ArgumentError('أرقام المنافذ يجب أن تكون صحيحة وغير مكررة وضمن عدد منافذ السويتش');
      }
    }
    if (device.isNotEmpty && !seenDevices.add(device)) {
      throw ArgumentError('لا يمكن ربط الجهاز نفسه بأكثر من منفذ');
    }
  }
}

/// Ensures every non-empty device reference on a switch port points to an
/// existing inventory device. Unassigned ports remain valid.
void validateSwitchDeviceReferences(
  Map<String, dynamic> item, {
  required Set<String> knownDeviceIds,
}) {
  final mappings = item['portMappings'] ?? item['port_mappings'];
  if (mappings is! List) return;
  for (var index = 0; index < mappings.length; index++) {
    final raw = mappings[index];
    if (raw is! Map) continue; // Shape validation is handled by validateNetworkSwitch.
    final deviceId = (raw['deviceId'] ?? raw['device_id'] ?? '').toString().trim();
    if (deviceId.isNotEmpty && !knownDeviceIds.contains(deviceId)) {
      throw ArgumentError('الجهاز المرتبط بالمنفذ رقم ${index + 1} غير موجود في سجل الأجهزة: $deviceId');
    }
  }
}
