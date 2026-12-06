import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../providers/app_provider.dart';
import '../utils/app_theme.dart';

class TelecomScreen extends StatefulWidget {
  const TelecomScreen({super.key});

  @override
  State<TelecomScreen> createState() => _TelecomScreenState();
}

class _TelecomScreenState extends State<TelecomScreen> {
  String _phoneSearch = '';
  String _networkSearch = '';
  final TextEditingController _phoneSearchController = TextEditingController();
  final TextEditingController _networkSearchController = TextEditingController();

  @override
  void dispose() {
    _phoneSearchController.dispose();
    _networkSearchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final phoneQuery = _phoneSearch.trim().toLowerCase();
    final networkQuery = _networkSearch.trim().toLowerCase();
    final phones = app.phoneDirectory.where((entry) => phoneQuery.isEmpty || [entry.employeeName, entry.phoneNumber, entry.department, entry.officeLocation, entry.pbxPortNumber].join(' ').toLowerCase().contains(phoneQuery)).toList(growable: false);
    final networks = app.telecomNetworks.where((entry) => networkQuery.isEmpty || [entry.name, entry.type, entry.location, entry.ipRange ?? '', entry.gateway ?? ''].join(' ').toLowerCase().contains(networkQuery)).toList(growable: false);

    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const TabBar(
            labelColor: AppTheme.primary,
            tabs: [
              Tab(text: 'دليل الهواتف'),
              Tab(text: 'الشبكات'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                // Phone Directory
                Scaffold(
                  backgroundColor: AppTheme.background,
                  body: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                        child: TextField(
                          controller: _phoneSearchController,
                          onChanged: (value) => setState(() => _phoneSearch = value),
                          decoration: InputDecoration(
                            hintText: 'ابحث بالاسم أو الرقم أو القسم أو المكتب...',
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: _phoneSearch.isEmpty ? null : IconButton(
                              tooltip: 'مسح البحث',
                              onPressed: () {
                                _phoneSearchController.clear();
                                setState(() => _phoneSearch = '');
                              },
                              icon: const Icon(Icons.close),
                            ),
                            isDense: true,
                          ),
                        ),
                      ),
                      Expanded(
                        child: phones.isEmpty
                            ? Center(child: Text(app.phoneDirectory.isEmpty ? 'لا توجد أرقام' : 'لا توجد نتائج مطابقة'))
                            : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
                          itemCount: phones.length,
                          itemBuilder: (_, i) {
                            final p = phones[i];
                            return Card(
                              child: ListTile(
                                leading: const CircleAvatar(
                                  backgroundColor: Color(0xFFE0E7FF),
                                  child: Icon(Icons.phone, color: AppTheme.primary),
                                ),
                                title: Text(p.employeeName, style: const TextStyle(fontWeight: FontWeight.w600)),
                                subtitle: Text('${p.department} • ${p.officeLocation}'),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(p.phoneNumber, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.primary)),
                                    PopupMenuButton<String>(
                                      tooltip: 'إجراءات الرقم',
                                      onSelected: (value) {
                                        if (value == 'edit') _addPhone(context, app, existing: p);
                                        if (value == 'delete') _deletePhone(context, app, p);
                                      },
                                      itemBuilder: (_) => const [
                                        PopupMenuItem(value: 'edit', child: Text('تعديل')),
                                        PopupMenuItem(value: 'delete', child: Text('حذف')),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  floatingActionButton: FloatingActionButton(
                    onPressed: () => _addPhone(context, app),
                    child: const Icon(Icons.add),
                  ),
                ),
                // Networks
                Scaffold(
                  backgroundColor: AppTheme.background,
                  body: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                        child: TextField(
                          controller: _networkSearchController,
                          onChanged: (value) => setState(() => _networkSearch = value),
                          decoration: InputDecoration(
                            hintText: 'ابحث باسم الشبكة أو النوع أو الموقع أو IP...',
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: _networkSearch.isEmpty ? null : IconButton(
                              tooltip: 'مسح البحث',
                              onPressed: () {
                                _networkSearchController.clear();
                                setState(() => _networkSearch = '');
                              },
                              icon: const Icon(Icons.close),
                            ),
                            isDense: true,
                          ),
                        ),
                      ),
                      Expanded(
                        child: networks.isEmpty
                            ? Center(child: Text(app.telecomNetworks.isEmpty ? 'لا توجد شبكات مسجلة' : 'لا توجد نتائج مطابقة'))
                            : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
                          itemCount: networks.length,
                          itemBuilder: (_, i) {
                            final n = networks[i];
                            return Card(
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: n.status == 'active'
                                      ? AppTheme.success.withOpacity(0.15)
                                      : AppTheme.danger.withOpacity(0.15),
                                  child: Icon(Icons.lan, color: n.status == 'active' ? AppTheme.success : AppTheme.danger),
                                ),
                                title: Text(n.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                                subtitle: Text('${n.type}\n${n.location}${n.ipRange != null ? ' • ${n.ipRange}' : ''}'),
                                isThreeLine: true,
                                trailing: PopupMenuButton<String>(
                                  tooltip: 'إجراءات الشبكة',
                                  onSelected: (value) {
                                    if (value == 'edit') _addNetwork(context, app, existing: n);
                                    if (value == 'delete') _deleteNetwork(context, app, n);
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(value: 'edit', child: Text('تعديل')),
                                    PopupMenuItem(value: 'delete', child: Text('حذف')),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  floatingActionButton: FloatingActionButton(
                    onPressed: () => _addNetwork(context, app),
                    child: const Icon(Icons.add),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _deletePhone(BuildContext context, AppProvider app, PhoneDirectoryEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تأكيد حذف رقم الهاتف'),
        content: Text('هل تريد حذف الرقم ' + entry.phoneNumber + ' الخاص بـ ' + entry.employeeName + '؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true) return;
    final msg = await app.deletePhoneEntry(entry.id);
    if (context.mounted) {
      final failed = msg != null && msg.startsWith('خطأ:');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg ?? 'تم حذف رقم الهاتف'),
        backgroundColor: failed ? AppTheme.danger : AppTheme.success,
      ));
    }
  }

  Future<void> _deleteNetwork(BuildContext context, AppProvider app, TelecomNetworkInfo network) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تأكيد حذف الشبكة'),
        content: Text('هل تريد حذف الشبكة ' + network.name + '؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true) return;
    final msg = await app.deleteTelecomNetwork(network.id);
    if (context.mounted) {
      final failed = msg != null && msg.startsWith('خطأ:');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg ?? 'تم حذف الشبكة'),
        backgroundColor: failed ? AppTheme.danger : AppTheme.success,
      ));
    }
  }

  void _addPhone(BuildContext context, AppProvider app, {PhoneDirectoryEntry? existing}) {
    final nameCtrl = TextEditingController(text: existing?.employeeName ?? '');
    final phoneCtrl = TextEditingController(text: existing?.phoneNumber ?? '');
    final deptCtrl = TextEditingController(text: existing?.department ?? '');
    final officeCtrl = TextEditingController(text: existing?.officeLocation ?? '');
    final pbxCtrl = TextEditingController(text: existing?.pbxPortNumber ?? '');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom, left: 20, right: 20, top: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(existing == null ? 'إضافة رقم هاتف' : 'تعديل رقم هاتف', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم الموظف')),
              const SizedBox(height: 10),
              TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'رقم الهاتف'), keyboardType: TextInputType.phone),
              const SizedBox(height: 10),
              TextField(controller: deptCtrl, decoration: const InputDecoration(labelText: 'القسم')),
              const SizedBox(height: 10),
              TextField(controller: officeCtrl, decoration: const InputDecoration(labelText: 'موقع المكتب')),
              const SizedBox(height: 10),
              TextField(controller: pbxCtrl, decoration: const InputDecoration(labelText: 'منفذ المقسم (PBX)')),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty || phoneCtrl.text.trim().isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('اسم الموظف ورقم الهاتف حقول مطلوبة')),
                    );
                    return;
                  }
                  final e = PhoneDirectoryEntry(
                    id: existing?.id ?? const Uuid().v4(),
                    phoneNumber: phoneCtrl.text.trim(),
                    employeeName: nameCtrl.text.trim(),
                    department: deptCtrl.text.trim(),
                    officeLocation: officeCtrl.text.trim(),
                    pbxPortNumber: pbxCtrl.text.trim(),
                    status: existing?.status ?? 'active',
                    pointNumber: existing?.pointNumber,
                    notes: existing?.notes,
                  );
                  final msg = await app.savePhoneEntry(e);
                  final failed = msg != null && msg.startsWith('خطأ:');
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(msg ?? 'تم الحفظ'),
                      backgroundColor: failed ? AppTheme.danger : AppTheme.success,
                    ));
                    if (!failed) Navigator.pop(context);
                  }
                },
                child: const Text('حفظ'),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  void _addNetwork(BuildContext context, AppProvider app, {TelecomNetworkInfo? existing}) {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final typeCtrl = TextEditingController(text: existing?.type ?? 'شبكة داخلية');
    final locCtrl = TextEditingController(text: existing?.location ?? '');
    final ipCtrl = TextEditingController(text: existing?.ipRange ?? '');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom, left: 20, right: 20, top: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(existing == null ? 'إضافة شبكة' : 'تعديل شبكة', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم الشبكة')),
              const SizedBox(height: 10),
              TextField(controller: typeCtrl, decoration: const InputDecoration(labelText: 'النوع')),
              const SizedBox(height: 10),
              TextField(controller: locCtrl, decoration: const InputDecoration(labelText: 'الموقع')),
              const SizedBox(height: 10),
              TextField(controller: ipCtrl, decoration: const InputDecoration(labelText: 'نطاق IP')),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty || typeCtrl.text.trim().isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('اسم الشبكة ونوعها حقول مطلوبة')),
                    );
                    return;
                  }
                  final n = TelecomNetworkInfo(
                    id: existing?.id ?? const Uuid().v4(),
                    name: nameCtrl.text.trim(),
                    type: typeCtrl.text.trim(),
                    location: locCtrl.text.trim(),
                    ipRange: ipCtrl.text.trim().isEmpty ? null : ipCtrl.text.trim(),
                    status: existing?.status ?? 'active',
                    gateway: existing?.gateway,
                    bandwidth: existing?.bandwidth,
                    frequency: existing?.frequency,
                    notes: existing?.notes,
                  );
                  final msg = await app.saveTelecomNetwork(n);
                  final failed = msg != null && msg.startsWith('خطأ:');
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(msg ?? 'تم الحفظ'),
                      backgroundColor: failed ? AppTheme.danger : AppTheme.success,
                    ));
                    if (!failed) Navigator.pop(context);
                  }
                },
                child: const Text('حفظ'),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }
}
