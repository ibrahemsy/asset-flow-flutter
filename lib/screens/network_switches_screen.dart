import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../providers/app_provider.dart';
import '../utils/network_switch_filter.dart';
import '../utils/network_switch_compat.dart';

class NetworkSwitchesScreen extends StatefulWidget {
  const NetworkSwitchesScreen({super.key});

  @override
  State<NetworkSwitchesScreen> createState() => _NetworkSwitchesScreenState();
}

class _NetworkSwitchesScreenState extends State<NetworkSwitchesScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final filtered = filterNetworkSwitches(app.networkSwitches, _query);
    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                labelText: 'بحث في السويتشات والمنافذ والأجهزة المرتبطة',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'مسح البحث',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Align(
              alignment: Alignment.centerRight,
              child: Text('عرض ${filtered.length} من ${app.networkSwitches.length} سويتش'),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      app.networkSwitches.isEmpty
                          ? 'لا توجد سويتشات مسجلة بعد'
                          : 'لا توجد نتائج مطابقة للبحث',
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final item = filtered[index];
                      final ports = readSwitchPortMappings(item);
                      return Card(
                        child: ListTile(
                          leading: const CircleAvatar(child: Icon(Icons.hub_outlined)),
                          title: Text('${item['name'] ?? 'سويتش بدون اسم'}'),
                          subtitle: Text(
                            'الرقم: ${item['switchNumber'] ?? item['switch_number'] ?? '-'} • '
                            'المنافذ: ${item['portsCount'] ?? item['ports_count'] ?? ports.length} • '
                            '${item['location'] ?? 'الطابق غير محدد'}',
                          ),
                          isThreeLine: true,
                          trailing: PopupMenuButton<String>(
                            onSelected: (value) {
                              if (value == 'edit') _showEditor(context, item);
                              if (value == 'delete') _confirmDelete(context, item);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'edit', child: Text('تعديل')),
                              PopupMenuItem(value: 'delete', child: Text('حذف')),
                            ],
                          ),
                          onTap: () => _showDetails(context, item),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showEditor(context, null),
        icon: const Icon(Icons.add),
        label: const Text('إضافة سويتش'),
      ),
    );
  }

  static Future<void> _showEditor(BuildContext context, Map<String, dynamic>? existing) async {
    final formKey = GlobalKey<FormState>();
    final number = TextEditingController(text: '${existing?['switchNumber'] ?? existing?['switch_number'] ?? ''}');
    final name = TextEditingController(text: '${existing?['name'] ?? ''}');
    final model = TextEditingController(text: '${existing?['model'] ?? ''}');
    final location = TextEditingController(text: '${existing?['location'] ?? ''}');
    final ports = TextEditingController(text: '${existing?['portsCount'] ?? existing?['ports_count'] ?? '24'}');
    final notes = TextEditingController(text: '${existing?['notes'] ?? ''}');
    final mappings = existing == null ? <Map<String, dynamic>>[] : readSwitchPortMappings(existing);
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(existing == null ? 'تسجيل سويتش جديد' : 'تعديل السويتش'),
          content: SizedBox(
            width: 460,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _field(number, 'رقم السويتش', required: true),
                    _field(name, 'اسم السويتش', required: true),
                    _field(model, 'النوع / الموديل'),
                    _field(location, 'الموقع / الطابق'),
                    _field(ports, 'عدد المنافذ', keyboard: TextInputType.number, positiveInteger: true),
                    _field(notes, 'ملاحظات', maxLines: 2),
                    const SizedBox(height: 12),
                    Align(alignment: Alignment.centerRight, child: Text('توزيع المنافذ', style: Theme.of(context).textTheme.titleSmall)),
                    ...mappings.asMap().entries.map((entry) => _PortEditorRow(
                      mapping: entry.value,
                      onRemove: () => setDialogState(() => mappings.removeAt(entry.key)),
                    )),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => setDialogState(() => mappings.add({'portNumber': '', 'pointNumber': '', 'officeLocation': '', 'connectedDevice': '', 'connectionType': 'internal', 'notes': ''})),
                        icon: const Icon(Icons.add),
                        label: const Text('إضافة ربط منفذ'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) Navigator.pop(dialogContext, true);
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
      ),
    );
    if (result == true && context.mounted) {
      final app = context.read<AppProvider>();
      final switchNumber = number.text.trim();
      final duplicate = app.networkSwitches.any((candidate) {
        final candidateId = '${candidate['id'] ?? ''}';
        final candidateNumber = '${candidate['switchNumber'] ?? candidate['switch_number'] ?? ''}'.trim();
        return candidateId != '${existing?['id'] ?? ''}' &&
            candidateNumber.isNotEmpty &&
            candidateNumber.toLowerCase() == switchNumber.toLowerCase();
      });
      if (duplicate) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('رقم السويتش مستخدم مسبقاً')),
        );
        number.dispose(); name.dispose(); model.dispose(); location.dispose(); ports.dispose(); notes.dispose();
        return;
      }
      final maxPorts = int.tryParse(ports.text.trim()) ?? 0;
      final assignedPortNumbers = mappings
          .map((m) => '${m['portNumber'] ?? ''}'.trim())
          .where((value) => value.isNotEmpty)
          .map(int.tryParse)
          .toList();
      final hasInvalidPorts = assignedPortNumbers.any((p) => p == null || p < 1 || p > maxPorts) ||
          assignedPortNumbers.whereType<int>().toSet().length != assignedPortNumbers.length;
      if (hasInvalidPorts) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تأكد من أن أرقام المنافذ بين 1 و$maxPorts وغير مكررة')),
        );
        number.dispose(); name.dispose(); model.dispose(); location.dispose(); ports.dispose(); notes.dispose();
        return;
      }
      final item = <String, dynamic>{
        'id': existing?['id'] ?? const Uuid().v4(),
        'switchNumber': number.text.trim(),
        'name': name.text.trim(),
        'model': model.text.trim(),
        'location': location.text.trim(),
        'portsCount': ports.text.trim(),
        'status': existing?['status'] ?? 'active',
        'notes': notes.text.trim(),
        'portMappings': mappings,
      };
      final error = await context.read<AppProvider>().saveNetworkSwitch(item);
      if (context.mounted && error != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
      }
    }
    number.dispose(); name.dispose(); model.dispose(); location.dispose(); ports.dispose(); notes.dispose();
  }

  static Widget _field(TextEditingController controller, String label, {bool required = false, bool positiveInteger = false, TextInputType? keyboard, int maxLines = 1}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextFormField(
          controller: controller,
          keyboardType: keyboard,
          maxLines: maxLines,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
          validator: (value) {
            if (required && (value == null || value.trim().isEmpty)) return 'هذا الحقل مطلوب';
            if (positiveInteger) {
              final parsed = int.tryParse(value?.trim() ?? '');
              if (parsed == null || parsed < 1) return 'أدخل عدداً صحيحاً أكبر من صفر';
            }
            return null;
          },
        ),
      );

  static Future<void> _confirmDelete(BuildContext context, Map<String, dynamic> item) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف السويتش؟'),
        content: Text('سيتم إرسال طلب حذف ${item['name']} للاعتماد أو تنفيذه حسب صلاحيتك.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('تأكيد الحذف')),
        ],
      ),
    );
    if (yes == true && context.mounted) {
      final error = await context.read<AppProvider>().deleteNetworkSwitch('${item['id']}', '${item['name']}');
      if (context.mounted && error != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
    }
  }

  static void _showDetails(BuildContext context, Map<String, dynamic> item) {
    final mappings = readSwitchPortMappings(item);
    final devices = context.read<AppProvider>().devices;
    final devicesById = {for (final device in devices) device.id: device};
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${item['name']}', style: Theme.of(context).textTheme.titleLarge),
                Text('رقم السويتش: ${item['switchNumber'] ?? item['switch_number'] ?? '-'}'),
                Text('الموديل: ${item['model'] ?? '-'} • الموقع: ${item['location'] ?? '-'}'),
                const Divider(),
                const Text('المنافذ المرتبطة'),
                if (mappings.isEmpty) const Text('لم تتم إضافة ربط للمنافذ'),
                ...mappings.map((raw) {
                  final port = Map<String, dynamic>.from(raw as Map);
                  final linkedDevice = devicesById[port['deviceId']?.toString()];
                  final deviceName = linkedDevice?.name ??
                      (port['connectedDevice'] ?? 'بدون جهاز مرتبط').toString();
                  final serialNumber = linkedDevice?.serialNumber ??
                      (port['serialNumber'] ?? port['serial_number'] ?? '').toString();
                  final ipAddress = linkedDevice?.ipAddress ??
                      (port['ipAddress'] ?? port['ip_address'] ?? '').toString();
                  final details = [
                    if ('${port['officeLocation'] ?? ''}'.trim().isNotEmpty)
                      '${port['officeLocation']}',
                    deviceName,
                    if (serialNumber.trim().isNotEmpty) 'S/N: $serialNumber',
                    if (ipAddress.trim().isNotEmpty) 'IP: $ipAddress',
                  ].join(' • ');
                  return ListTile(
                    dense: true,
                    leading: const Icon(Icons.settings_ethernet),
                    title: Text('منفذ ${port['portNumber'] ?? '-'} • نقطة ${port['pointNumber'] ?? '-'}'),
                    subtitle: Text(details),
                  );
                }),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PortEditorRow extends StatelessWidget {
  final Map<String, dynamic> mapping;
  final VoidCallback onRemove;
  const _PortEditorRow({required this.mapping, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            Row(children: [
              Expanded(child: TextFormField(
                initialValue: '${mapping['portNumber'] ?? ''}',
                decoration: const InputDecoration(labelText: 'رقم المنفذ'),
                validator: (value) {
                  final raw = value?.trim() ?? '';
                  if (raw.isEmpty) return null; // Assign the physical port later if it is not known yet.
                  final n = int.tryParse(raw);
                  return n == null || n < 1 ? 'أدخل رقماً صحيحاً أو اتركه فارغاً مؤقتاً' : null;
                },
                onChanged: (value) => mapping['portNumber'] = value,
              )),
              const SizedBox(width: 8),
              Expanded(child: TextFormField(
                initialValue: '${mapping['pointNumber'] ?? ''}',
                decoration: const InputDecoration(labelText: 'رقم النقطة'),
                onChanged: (value) => mapping['pointNumber'] = value,
              )),
              IconButton(onPressed: onRemove, icon: const Icon(Icons.delete_outline)),
            ]),
            TextFormField(
              initialValue: '${mapping['officeLocation'] ?? ''}',
              decoration: const InputDecoration(labelText: 'المكتب / الموقع'),
              onChanged: (value) => mapping['officeLocation'] = value,
            ),
            DropdownButtonFormField<String>(
              initialValue: const {'internal', 'external', 'other'}.contains(mapping['connectionType'])
                  ? mapping['connectionType'] as String
                  : 'internal',
              decoration: const InputDecoration(labelText: 'نوع اتصال الجهاز'),
              items: const [
                DropdownMenuItem(value: 'internal', child: Text('شبكة داخلية / خادم داخلي')),
                DropdownMenuItem(value: 'external', child: Text('إنترنت خارجي')),
                DropdownMenuItem(value: 'other', child: Text('اتصال آخر / غير مصنف')),
              ],
              onChanged: (value) => mapping['connectionType'] = value ?? 'internal',
            ),
            Consumer<AppProvider>(
              builder: (context, app, _) {
                final deviceIds = app.devices.map((device) => device.id).toSet();
                final selected = mapping['deviceId']?.toString();
                return DropdownButtonFormField<String>(
                  initialValue: selected != null && deviceIds.contains(selected) ? selected : null,
                  decoration: const InputDecoration(labelText: 'ربط بجهاز مسجل في الأصول'),
                  items: [
                    const DropdownMenuItem<String>(value: null, child: Text('بدون جهاز مرتبط')),
                    ...app.devices.map((device) => DropdownMenuItem<String>(
                      value: device.id,
                      child: Text('${device.name} — ${device.serialNumber}'),
                    )),
                  ],
                  onChanged: (value) => mapping['deviceId'] = value,
                );
              },
            ),
            TextFormField(
              initialValue: '${mapping['connectedDevice'] ?? ''}',
              decoration: const InputDecoration(labelText: 'اسم الجهاز / الوصف'),
              onChanged: (value) => mapping['connectedDevice'] = value,
            ),
            TextFormField(
              initialValue: '${mapping['serialNumber'] ?? mapping['serial_number'] ?? ''}',
              decoration: const InputDecoration(labelText: 'الرقم التسلسلي للجهاز (اختياري)'),
              onChanged: (value) => mapping['serialNumber'] = value,
            ),
            TextFormField(
              initialValue: '${mapping['ipAddress'] ?? mapping['ip_address'] ?? ''}',
              decoration: const InputDecoration(labelText: 'عنوان IP للجهاز (اختياري)'),
              keyboardType: TextInputType.url,
              onChanged: (value) => mapping['ipAddress'] = value,
            ),
          ],
        ),
      ),
    );
  }
}
