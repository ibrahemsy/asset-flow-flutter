/// Aggregated, defensive statistics for the local network inventory report.
class NetworkInventorySummary {
  final int switchCount;
  final int networkCount;
  final int phoneCount;
  final int totalPorts;
  final int assignedPorts;

  const NetworkInventorySummary({
    required this.switchCount,
    required this.networkCount,
    required this.phoneCount,
    required this.totalPorts,
    required this.assignedPorts,
  });

  int get availablePorts => (totalPorts - assignedPorts).clamp(0, totalPorts).toInt();

  factory NetworkInventorySummary.from({
    required List<Map<String, dynamic>> switches,
    required int networkCount,
    required int phoneCount,
  }) {
    var totalPorts = 0;
    var assignedPorts = 0;

    for (final networkSwitch in switches) {
      final rawCount =
          networkSwitch['portsCount'] ?? networkSwitch['ports_count'] ?? 0;
      final count = int.tryParse(rawCount.toString()) ?? 0;
      if (count > 0) totalPorts += count;

      final current = networkSwitch['portMappings'];
      final legacy = networkSwitch['port_mappings'];
      final mappings = current is List && current.isNotEmpty
          ? current
          : legacy is List && legacy.isNotEmpty
              ? legacy
              : current is List
                  ? current
                  : legacy is List
                      ? legacy
                      : const <dynamic>[];

      for (final raw in mappings) {
        if (raw is! Map) continue;
        final deviceId =
            (raw['deviceId'] ?? raw['device_id'] ?? '').toString().trim();
        if (deviceId.isNotEmpty) assignedPorts++;
      }
    }

    return NetworkInventorySummary(
      switchCount: switches.length,
      networkCount: networkCount,
      phoneCount: phoneCount,
      totalPorts: totalPorts,
      assignedPorts: assignedPorts,
    );
  }
}
