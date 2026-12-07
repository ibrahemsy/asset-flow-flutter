import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../models/models.dart';
import '../providers/app_provider.dart';
import '../utils/app_theme.dart';
import '../utils/device_lookup.dart';

class MaintenanceScreen extends StatefulWidget {
  const MaintenanceScreen({super.key});

  @override
  State<MaintenanceScreen> createState() => _MaintenanceScreenState();
}

class _MaintenanceScreenState extends State<MaintenanceScreen> {
  String _search = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final list = app.tickets;
    final query = _search.trim().toLowerCase();
    final filtered = list.where((ticket) => query.isEmpty || [
      ticket.ticketNumber, ticket.deviceName, ticket.barcode,
      ticket.faultDescription, ticket.stationOrDept, ticket.assignedTech,
      ticket.actionsTaken, ticket.sparePartsUsed, ticket.reportDate,
      ticket.resolutionDate ?? '', ticket.status.labelAr, ticket.priority.labelAr,
    ].join(' ').toLowerCase().contains(query)).toList(growable: false);

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _search = value),
              decoration: InputDecoration(
                hintText: 'ابحث برقم البلاغ أو الجهاز أو الباركود أو العطل أو الفني...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.isEmpty ? null : IconButton(
                  tooltip: 'مسح البحث',
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _search = '');
                  },
                  icon: const Icon(Icons.close),
                ),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Center(child: Text(list.isEmpty ? 'لا توجد بلاغات صيانة' : 'لا توجد نتائج مطابقة', style: const TextStyle(color: AppTheme.textSecondary)))
                : ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
              itemCount: filtered.length,
              itemBuilder: (_, i) {
                final t = filtered[i];
                return Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: _priorityColor(t.priority).withOpacity(0.15),
                      child: Icon(Icons.build, color: _priorityColor(t.priority)),
                    ),
                    title: Text(t.deviceName, style: const TextStyle(fontWeight: FontWeight.w600)),
                    onTap: () => _showForm(context, app, existing: t),
                    subtitle: Text('${t.faultDescription}\n${t.status.labelAr} • ${t.reportDate}'),
                    isThreeLine: true,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Chip(
                          label: Text(t.priority.labelAr, style: const TextStyle(fontSize: 11)),
                          backgroundColor: _priorityColor(t.priority).withOpacity(0.12),
                          padding: EdgeInsets.zero,
                        ),
                        IconButton(
                          tooltip: 'حذف بلاغ الصيانة',
                          icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.danger),
                          onPressed: () => _confirmDelete(context, app, t),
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
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showForm(context, app),
        icon: const Icon(Icons.add),
        label: const Text('بلاغ صيانة جديد'),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, AppProvider app, MaintenanceTicket ticket) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف بلاغ الصيانة؟'),
        content: Text('سيتم حذف البلاغ رقم ${ticket.ticketNumber} نهائياً من قاعدة البيانات المحلية.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final message = await app.deleteTicket(ticket.id);
    if (!context.mounted) return;
    final failed = message != null && message.startsWith('خطأ:');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message ?? 'تم حذف بلاغ الصيانة وتسجيل العملية في سجل التدقيق'),
        backgroundColor: failed ? AppTheme.danger : null,
      ),
    );
  }

  Color _priorityColor(TicketPriority p) {
    switch (p) {
      case TicketPriority.critical: return AppTheme.danger;
      case TicketPriority.high: return AppTheme.warning;
      case TicketPriority.normal: return AppTheme.primary;
      case TicketPriority.low: return AppTheme.textSecondary;
    }
  }

  void _showForm(BuildContext context, AppProvider app, {MaintenanceTicket? existing}) {
    final ticketNoCtrl = TextEditingController(text: existing?.ticketNumber ?? '');
    final deviceNameCtrl = TextEditingController(text: existing?.deviceName ?? '');
    final faultCtrl = TextEditingController(text: existing?.faultDescription ?? '');
    final stationCtrl = TextEditingController(text: existing?.stationOrDept ?? '');
    final techCtrl = TextEditingController(text: existing?.assignedTech ?? '');
    final barcodeCtrl = TextEditingController(text: existing?.barcode ?? '');
    final actionsCtrl = TextEditingController(text: existing?.actionsTaken ?? '');
    final sparePartsCtrl = TextEditingController(text: existing?.sparePartsUsed ?? '');
    final resolutionDateCtrl = TextEditingController(text: existing?.resolutionDate ?? '');
    Device? selectedDevice = existing?.deviceId == null
        ? null
        : app.devices.where((device) => device.id == existing!.deviceId).firstOrNull;
    TicketPriority priority = existing?.priority ?? TicketPriority.normal;
    TicketStatus status = existing?.status ?? TicketStatus.newTicket;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (ctx, setModal) => Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom, left: 20, right: 20, top: 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(existing == null ? 'بلاغ صيانة جديد' : 'تعديل بلاغ الصيانة', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  TextField(controller: ticketNoCtrl, decoration: const InputDecoration(labelText: 'رقم البلاغ *')),
                  const SizedBox(height: 10),
                  TextField(controller: deviceNameCtrl, decoration: const InputDecoration(labelText: 'اسم / نوع الجهاز *')),
                  const SizedBox(height: 10),
                  TextField(
                    controller: barcodeCtrl,
                    decoration: InputDecoration(
                      labelText: defaultTargetPlatform == TargetPlatform.windows ? 'باركود الجهاز (قارئ USB)' : 'باركود الجهاز (USB أو كاميرا الهاتف)',
                      hintText: 'امسح الرمز لربط البلاغ بالجهاز',
                      prefixIcon: const Icon(Icons.qr_code_scanner_rounded),
                      suffixIcon: defaultTargetPlatform == TargetPlatform.windows ? null : IconButton(
                        tooltip: 'فتح الكاميرا',
                        icon: const Icon(Icons.camera_alt_outlined),
                        onPressed: () async {
                          final scanned = await showModalBottomSheet<String>(
                            context: ctx,
                            isScrollControlled: true,
                            builder: (scanContext) => SizedBox(
                              height: MediaQuery.of(scanContext).size.height * 0.72,
                              child: MobileScanner(
                                onDetect: (capture) {
                                  final value = capture.barcodes
                                      .map((barcode) => barcode.rawValue)
                                      .whereType<String>()
                                      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
                                  if (value.isNotEmpty && scanContext.mounted) {
                                    Navigator.of(scanContext).pop(value);
                                  }
                                },
                              ),
                            ),
                          );
                          if (scanned != null) {
                            barcodeCtrl.text = scanned;
                            setModal(() {
                              selectedDevice = findDeviceByScannedCode(app.devices, scanned);
                              if (selectedDevice != null) {
                                deviceNameCtrl.text = selectedDevice!.name;
                              }
                            });
                          }
                        },
                      ),
                    ),
                    onChanged: (value) {
                      final match = findDeviceByScannedCode(app.devices, value);
                      setModal(() {
                        selectedDevice = match;
                        if (match != null) deviceNameCtrl.text = match.name;
                      });
                    },
                  ),
                  const SizedBox(height: 6),
                  const Text('عند تطابق الرمز يتم ربط البلاغ تلقائياً بسجل الجهاز', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                  const SizedBox(height: 10),
                  TextField(controller: faultCtrl, decoration: const InputDecoration(labelText: 'وصف العطل *'), maxLines: 3),
                  const SizedBox(height: 10),
                  TextField(controller: stationCtrl, decoration: const InputDecoration(labelText: 'القسم / المكتب')),
                  const SizedBox(height: 10),
                  TextField(controller: techCtrl, decoration: const InputDecoration(labelText: 'الفني المكلف')),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<TicketPriority>(
                    value: priority,
                    decoration: const InputDecoration(labelText: 'الأولوية'),
                    items: TicketPriority.values.map((p) => DropdownMenuItem(value: p, child: Text(p.labelAr))).toList(),
                    onChanged: (v) => setModal(() => priority = v!),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<TicketStatus>(
                    value: status,
                    decoration: const InputDecoration(labelText: 'حالة البلاغ'),
                    items: TicketStatus.values.map((value) => DropdownMenuItem(value: value, child: Text(value.labelAr))).toList(),
                    onChanged: (value) => setModal(() => status = value!),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: actionsCtrl, decoration: const InputDecoration(labelText: 'الإجراءات المتخذة'), maxLines: 2),
                  const SizedBox(height: 10),
                  TextField(controller: sparePartsCtrl, decoration: const InputDecoration(labelText: 'قطع الغيار المستخدمة')),
                  const SizedBox(height: 10),
                  TextField(controller: resolutionDateCtrl, decoration: const InputDecoration(labelText: 'تاريخ الإصلاح (اختياري)')),
                  const SizedBox(height: 20),
                  ElevatedButton(
                    onPressed: () async {
                      if (ticketNoCtrl.text.trim().isEmpty || deviceNameCtrl.text.trim().isEmpty || faultCtrl.text.trim().isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('يرجى إدخال رقم البلاغ واسم الجهاز ووصف العطل.')),
                        );
                        return;
                      }
                      final now = DateTime.now().toIso8601String();
                      final t = MaintenanceTicket(
                        id: existing?.id ?? const Uuid().v4(),
                        ticketNumber: ticketNoCtrl.text.trim(),
                        deviceId: selectedDevice?.id ?? existing?.deviceId,
                        deviceName: deviceNameCtrl.text.trim(),
                        serialNumber: selectedDevice?.serialNumber ?? existing?.serialNumber,
                        barcode: selectedDevice?.barcode.isNotEmpty == true
                            ? selectedDevice!.barcode
                            : (barcodeCtrl.text.trim().isNotEmpty ? barcodeCtrl.text.trim() : existing?.barcode),
                        faultDescription: faultCtrl.text.trim(),
                        stationOrDept: stationCtrl.text.trim(),
                        reportDate: existing?.reportDate ?? now.split('T').first,
                        priority: priority,
                        assignedTech: techCtrl.text.trim(),
                        actionsTaken: actionsCtrl.text.trim(),
                        sparePartsUsed: sparePartsCtrl.text.trim(),
                        resolutionDate: resolutionDateCtrl.text.trim().isEmpty ? null : resolutionDateCtrl.text.trim(),
                        status: status,
                        createdAt: existing?.createdAt ?? now,
                      );
                      final msg = await app.saveTicket(t);
                      if (context.mounted) {
                        final failed = msg != null &&
                            (msg.startsWith('خطأ:') || msg.contains('يجب تسجيل الدخول'));
                        if (!failed) Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(msg ?? 'تم الحفظ'),
                            backgroundColor: failed ? AppTheme.danger : null,
                          ),
                        );
                      }
                    },
                    child: Text(existing == null ? 'تسجيل البلاغ' : 'حفظ التعديلات'),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ),
      ),
    ).whenComplete(() {
      ticketNoCtrl.dispose();
      deviceNameCtrl.dispose();
      faultCtrl.dispose();
      stationCtrl.dispose();
      techCtrl.dispose();
      barcodeCtrl.dispose();
      actionsCtrl.dispose();
      sparePartsCtrl.dispose();
      resolutionDateCtrl.dispose();
    });
  }
}
