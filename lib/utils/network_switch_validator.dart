/// Selects the populated current or legacy mapping list without allowing an
/// empty current alias to hide existing legacy assignments.
dynamic _switchMappings(Map<String, dynamic> record) {
  final current = record['portMappings'];
  final legacy = record['port_mappings'];
  if (current is List && current.isNotEmpty) return current;
  if (legacy is List && legacy.isNotEmpty) return legacy;
  if (current != null && current is! List) return current;
  if (legacy != null && legacy is! List) return legacy;
  return current ?? legacy;
}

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

  final mappings = _switchMappings(item);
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


/// Prevents one inventory device from being assigned to ports on multiple
/// physical switches. The current switch is excluded so editing its existing
/// mapping does not look like a cross-switch duplicate.
void validateDeviceAssignmentsAcrossSwitches(
  Map<String, dynamic> item, {
  Iterable<Map<String, dynamic>> existingSwitches = const [],
}) {
  final currentId = (item['id'] ?? '').toString().trim();
  final candidateMappings = _switchMappings(item);
  if (candidateMappings is! List) return;

  final candidateDeviceIds = <String>{};
  for (final raw in candidateMappings) {
    if (raw is! Map) continue;
    final deviceId =
        (raw['deviceId'] ?? raw['device_id'] ?? '').toString().trim();
    if (deviceId.isNotEmpty) candidateDeviceIds.add(deviceId);
  }
  if (candidateDeviceIds.isEmpty) return;

  for (final other in existingSwitches) {
    final otherId = (other['id'] ?? '').toString().trim();
    if (currentId.isNotEmpty && otherId == currentId) continue;
    final otherMappings = _switchMappings(other);
    if (otherMappings is! List) continue;
    for (final raw in otherMappings) {
      if (raw is! Map) continue;
      final deviceId =
          (raw['deviceId'] ?? raw['device_id'] ?? '').toString().trim();
      if (deviceId.isNotEmpty && candidateDeviceIds.contains(deviceId)) {
        throw ArgumentError(
          'الجهاز مرتبط مسبقاً بمنفذ في سويتش آخر: $deviceId',
        );
      }
    }
  }
}
