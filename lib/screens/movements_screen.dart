import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../models/models.dart';
import '../providers/app_provider.dart';
import '../utils/app_theme.dart';
import '../utils/device_lookup.dart';

class MovementsScreen extends StatefulWidget {
  const MovementsScreen({super.key});

  @override
  State<MovementsScreen> createState() => _MovementsScreenState();
}

class _MovementsScreenState extends State<MovementsScreen> {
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
    final list = app.movements;
    final query = _search.trim().toLowerCase();
    final filtered = list.where((movement) => query.isEmpty || [
      movement.referenceNumber, movement.deviceName, movement.barcode,
      movement.fromEntity, movement.toEntity, movement.reason,
      movement.notes ?? '', movement.date, movement.type.labelAr,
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
                hintText: 'ابحث برقم السند أو الجهاز أو الباركود أو الجهة أو السبب...',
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
                ? Center(child: Text(list.isEmpty ? 'لا توجد حركات' : 'لا توجد نتائج مطابقة', style: const TextStyle(color: AppTheme.textSecondary)))
                : ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
              itemCount: filtered.length,
              itemBuilder: (_, i) {
                final m = filtered[i];
                return Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppTheme.accent.withOpacity(0.15),
                      child: const Icon(Icons.swap_horiz, color: AppTheme.accent),
                    ),
                    title: Text(m.deviceName, style: const TextStyle(fontWeight: FontWeight.w600)),
                    onTap: () => _showForm(context, app, existing: m),
                    subtitle: Text('${m.type.labelAr}\nمن: ${m.fromEntity} → إلى: ${m.toEntity}'),
                    isThreeLine: true,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(m.referenceNumber, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            Text(m.date, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                          ],
                        ),
                        IconButton(
                          tooltip: 'حذف سند الحركة',
                          icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.danger),
                          onPressed: () => _confirmDelete(context, app, m),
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
        label: const Text('سند حركة جديد'),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, AppProvider app, Movement movement) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف سند الحركة؟'),
        content: Text('سيتم حذف السند رقم ${movement.referenceNumber} نهائياً من قاعدة البيانات المحلية.'),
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
    final message = await app.deleteMovement(movement.id);
    if (!context.mounted) return;
    final failed = message != null && message.startsWith('خطأ:');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message ?? 'تم حذف سند الحركة وتسجيل العملية في سجل التدقيق'),
        backgroundColor: failed ? AppTheme.danger : null,
      ),
    );
  }

  void _showForm(BuildContext context, AppProvider app, {Movement? existing}) {
    final refCtrl = TextEditingController(text: existing?.referenceNumber ?? '');
    final fromCtrl = TextEditingController(text: existing?.fromEntity ?? '');
    final toCtrl = TextEditingController(text: existing?.toEntity ?? '');
    final reasonCtrl = TextEditingController(text: existing?.reason ?? '');
    final barcodeCtrl = TextEditingController(text: existing?.barcode ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    MovementType type = existing?.type ?? MovementType.handover;
    Device? selectedDevice = existing == null
        ? null
        : app.devices.where((device) => device.id == existing.deviceId).firstOrNull;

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
                  Text(existing == null ? 'سند حركة جديد' : 'تعديل سند الحركة', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  TextField(controller: refCtrl, decoration: const InputDecoration(labelText: 'رقم السند *')),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<MovementType>(
                    value: type,
                    decoration: const InputDecoration(labelText: 'نوع الحركة'),
                    items: MovementType.values.map((t) => DropdownMenuItem(value: t, child: Text(t.labelAr))).toList(),
                    onChanged: (v) => setModal(() => type = v!),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<Device>(
                    value: selectedDevice,
                    decoration: const InputDecoration(labelText: 'الجهاز'),
                    items: app.devices.map((d) => DropdownMenuItem(value: d, child: Text('${d.name} (${d.serialNumber})'))).toList(),
                    onChanged: (v) => setModal(() => selectedDevice = v),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: barcodeCtrl,
                    autofocus: false,
                    decoration: InputDecoration(
                      labelText: defaultTargetPlatform == TargetPlatform.windows ? 'مسح الباركود بقارئ USB' : 'مسح الباركود (USB أو كاميرا الهاتف)',
                      hintText: 'امسح الرمز أو اكتبه هنا',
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
                            setModal(() => selectedDevice = findDeviceByScannedCode(app.devices, scanned));
                          }
                        },
                      ),
                    ),
                    onChanged: (value) {
                      final code = value.trim().toLowerCase();
                      if (code.isEmpty) return;
                      setModal(() => selectedDevice = findDeviceByScannedCode(app.devices, code));
                    },
                  ),
                  const SizedBox(height: 6),
                  const Text('يدعم قارئ USB الذي يكتب الرمز عبر لوحة المفاتيح، أو كاميرا الهاتف', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                  const SizedBox(height: 10),
                  TextField(controller: fromCtrl, decoration: const InputDecoration(labelText: 'من (المسلّم)')),
                  const SizedBox(height: 10),
                  TextField(controller: toCtrl, decoration: const InputDecoration(labelText: 'إلى (المستلم)')),
                  const SizedBox(height: 10),
                  TextField(controller: reasonCtrl, decoration: const InputDecoration(labelText: 'السبب'), maxLines: 2),
                  const SizedBox(height: 10),
                  TextField(controller: notesCtrl, decoration: const InputDecoration(labelText: 'ملاحظات إضافية (اختياري)'), maxLines: 2),
                  const SizedBox(height: 20),
                  ElevatedButton(
                    onPressed: () async {
                      if (refCtrl.text.trim().isEmpty || (selectedDevice == null && existing == null)) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('يرجى إدخال رقم السند واختيار جهاز أو مسح باركوده.')),
                        );
                        return;
                      }
                      final now = DateTime.now().toIso8601String();
                      final m = Movement(
                        id: existing?.id ?? const Uuid().v4(),
                        referenceNumber: refCtrl.text.trim(),
                        type: type,
                        deviceId: selectedDevice?.id ?? existing!.deviceId,
                        deviceName: selectedDevice?.name ?? existing!.deviceName,
                        serialNumber: selectedDevice?.serialNumber ?? existing!.serialNumber,
                        barcode: selectedDevice?.barcode.isNotEmpty == true
                            ? selectedDevice!.barcode
                            : (barcodeCtrl.text.trim().isNotEmpty ? barcodeCtrl.text.trim() : existing?.barcode),
                        fromEntity: fromCtrl.text.trim(),
                        toEntity: toCtrl.text.trim(),
                        executorName: app.currentUserName,
                        date: existing?.date ?? now.split('T').first,
                        reason: reasonCtrl.text.trim(),
                        notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                        createdAt: existing?.createdAt ?? now,
                      );
                      final msg = await app.saveMovement(m);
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
                    child: Text(existing == null ? 'حفظ السند' : 'حفظ التعديلات'),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ),
      ),
    ).whenComplete(() {
      refCtrl.dispose();
      fromCtrl.dispose();
      toCtrl.dispose();
      reasonCtrl.dispose();
      barcodeCtrl.dispose();
      notesCtrl.dispose();
    });
  }
}
