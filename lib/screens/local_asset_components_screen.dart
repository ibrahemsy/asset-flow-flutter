import 'package:flutter/material.dart';
import '../services/local_auth_service.dart';
import '../services/local_asset_component_service.dart';
import '../services/local_repository.dart';

class LocalAssetComponentsScreen extends StatefulWidget {
  const LocalAssetComponentsScreen({super.key, required this.user});
  final LocalUser user;
  @override
  State<LocalAssetComponentsScreen> createState() => _LocalAssetComponentsScreenState();
}

class _LocalAssetComponentsScreenState extends State<LocalAssetComponentsScreen> {
  final service = LocalAssetComponentService();
  final repo = LocalRepository();
  List<Map<String,Object?>> devices = [], parts = [];
  String? deviceId;
  bool loading = true;
  bool get canWrite => widget.user.role == 'director' || widget.user.role == 'technician';

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    if (mounted) setState(() => loading = true);
    try {
      devices = await repo.all('devices', actorId: widget.user.id, actorUsername: widget.user.username);
      if (deviceId == null && devices.isNotEmpty) deviceId = devices.first['id'].toString();
      parts = await service.components(deviceId: deviceId, actorId: widget.user.id, actorUsername: widget.user.username);
    } catch (e) { message('تعذر التحميل: $e'); }
    if (mounted) setState(() => loading = false);
  }

  void message(String s) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s))); }

  String _newComponentNumber() {
    final now = DateTime.now().toUtc();
    final stamp = '${now.year.toString().padLeft(4,'0')}${now.month.toString().padLeft(2,'0')}${now.day.toString().padLeft(2,'0')}-${now.microsecondsSinceEpoch}';
    return 'CMP-$stamp';
  }

  Future<void> registerPart() async {
    final name = TextEditingController();
    final manufacturer = TextEditingController();
    final model = TextEditingController();
    final serial = TextEditingController();
    const reasons = ['مكوّن أصلي عند شراء الجهاز','إضافة مكوّن جديد','استبدال مكوّن تالف','ترقية الجهاز','نقل مكوّن من جهاز آخر','تسجيل مكوّن موجود سابقاً','صيانة وإعادة تركيب','أخرى'];
    String reason = reasons.first;
    String type = LocalAssetComponentService.componentTypes.first;
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(
        title: const Text('تسجيل مكوّن داخلي'),
        content: SizedBox(width: 460, child: SingleChildScrollView(child: Form(
          key: form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              value: type, isExpanded: true,
              decoration: const InputDecoration(labelText: 'نوع المكوّن', border: OutlineInputBorder()),
              items: LocalAssetComponentService.componentTypes.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (v) => setLocal(() => type = v ?? type),
            ),
            const SizedBox(height: 10),
            TextFormField(controller: name, decoration: const InputDecoration(labelText: 'اسم المكوّن *', border: OutlineInputBorder()), validator: (v) => v == null || v.trim().isEmpty ? 'اسم المكوّن مطلوب' : null),
            const SizedBox(height: 10),
            TextField(controller: manufacturer, decoration: const InputDecoration(labelText: 'الشركة المصنعة (اختياري)', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: model, decoration: const InputDecoration(labelText: 'رقم موديل القطعة (اختياري)', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: serial, decoration: const InputDecoration(labelText: 'الرقم التسلسلي للقطعة (إن وجد)', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(value: reason, isExpanded: true, decoration: const InputDecoration(labelText: 'سبب التسجيل *', border: OutlineInputBorder()), items: reasons.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setLocal(() => reason = v ?? reason)),
            const SizedBox(height: 8),
            const Align(alignment: Alignment.centerRight, child: Text('ينشئ النظام رقم المكوّن الداخلي تلقائياً. لا يلزم إدخال رقم موديل أو رقم تسلسلي إذا لم تكن بياناتهما متوفرة.', style: TextStyle(fontSize: 12))),
          ]),
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () { if (form.currentState!.validate()) Navigator.pop(ctx, true); }, child: const Text('حفظ')),
        ],
      )),
    );
    if (ok == true && deviceId != null) {
      final internalNumber = _newComponentNumber();
      try {
        await service.register(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          number: internalNumber,
          deviceId: deviceId!,
          componentType: type,
          name: name.text.trim(),
          manufacturer: manufacturer.text.trim().isEmpty ? null : manufacturer.text.trim(),
          model: model.text.trim().isEmpty ? null : model.text.trim(),
          serialNumber: serial.text.trim().isEmpty ? null : serial.text.trim(),
          actorId: widget.user.id,
          actorUsername: widget.user.username,
          reason: reason,
        );
        await load();
        message('تم تسجيل المكوّن بالرقم الداخلي $internalNumber');
      } catch (e) { message('فشل التسجيل: $e'); }
    }
    for (final x in [name, manufacturer, model, serial]) { x.dispose(); }
  }

  Future<void> act(Map<String,Object?> p, String action) async {
    if (action == 'replace') { await replacePart(p); return; }
    final reason = TextEditingController();
    String condition = 'سليم';
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(
      title: Text(action == 'install' ? 'تركيب القطعة' : 'فك القطعة'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(p['name'].toString()),
        if (action != 'install') DropdownButtonFormField<String>(value: condition, items: const ['سليم','يحتاج فحص','متضرر','تالف'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setLocal(() => condition = v ?? condition)),
        TextField(controller: reason, decoration: const InputDecoration(labelText: 'سبب العملية')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => reason.text.trim().isEmpty ? null : Navigator.pop(ctx, true), child: const Text('تنفيذ')),
      ],
    )));
    if (ok == true) {
      try {
        if (action == 'install') {
          await service.install(componentId: p['id'].toString(), actorId: widget.user.id, actorUsername: widget.user.username, reason: reason.text);
        } else {
          await service.remove(componentId: p['id'].toString(), actorId: widget.user.id, actorUsername: widget.user.username, reason: reason.text, condition: condition);
        }
        await load();
      } catch (e) { message('فشلت العملية: $e'); }
    }
    reason.dispose();
  }

  Future<void> replacePart(Map<String,Object?> oldPart) async {
    final candidates = parts.where((p) => p['id'] != oldPart['id'] && p['component_type'] == oldPart['component_type'] && (p['status'] == 'in_stock' || p['status'] == 'removed')).toList();
    if (candidates.isEmpty) { message('لا توجد قطعة بديلة متاحة من النوع نفسه. سجّل القطعة البديلة أولاً.'); return; }
    String? replacementId;
    final reason = TextEditingController();
    String condition = 'سليم';
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(
      title: const Text('استبدال مكوّن داخلي'),
      content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text('المكوّن الحالي: ${oldPart['name']}'), subtitle: Text('رقمه الداخلي: ${oldPart['component_number']}')),
        DropdownButtonFormField<String>(value: replacementId, isExpanded: true, decoration: const InputDecoration(labelText: 'المكوّن البديل', border: OutlineInputBorder()), items: candidates.map((p) => DropdownMenuItem(value: p['id'].toString(), child: Text('${p['name']} — ${p['component_number']}'))).toList(), onChanged: (v) => setLocal(() => replacementId = v)),
        DropdownButtonFormField<String>(value: condition, decoration: const InputDecoration(labelText: 'حالة المكوّن القديم', border: OutlineInputBorder()), items: const ['سليم','يحتاج فحص','متضرر','تالف'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setLocal(() => condition = v ?? condition)),
        TextField(controller: reason, decoration: const InputDecoration(labelText: 'سبب الاستبدال', border: OutlineInputBorder())),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => replacementId == null || reason.text.trim().isEmpty ? null : Navigator.pop(ctx, true), child: const Text('تنفيذ الاستبدال')),
      ],
    )));
    if (ok == true) {
      try {
        await service.replace(oldComponentId: oldPart['id'].toString(), newComponentId: replacementId!, actorId: widget.user.id, actorUsername: widget.user.username, reason: reason.text.trim(), oldCondition: condition);
        await load();
        message('تم استبدال المكوّن وتسجيل القطعتين في سجل الحركة.');
      } catch (e) { message('فشل الاستبدال: $e'); }
    }
    reason.dispose();
  }

  Future<void> history(Map<String,Object?> p) async {
    final rows = await service.history(p['id'].toString(), actorId: widget.user.id, actorUsername: widget.user.username);
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text('سجل المكوّن: ${p['name']}'),
      content: SizedBox(width: 500, child: ListView(shrinkWrap: true, children: rows.map((r) => ListTile(title: Text('${r['movement_type']} — ${r['movement_number']}'), subtitle: Text('${r['created_at']} • ${r['reason']}'))).toList())),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
    ));
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Padding(
    padding: const EdgeInsets.all(16),
    child: Column(children: [
      Row(children: [
        Expanded(child: DropdownButtonFormField<String>(value: deviceId, isExpanded: true, decoration: const InputDecoration(labelText: 'الأصل / الجهاز', border: OutlineInputBorder()), items: devices.map((d) => DropdownMenuItem(value: d['id'].toString(), child: Text('${d['name']} — ${d['asset_number'] ?? '—'}'))).toList(), onChanged: (v) async { setState(() => deviceId = v); await load(); })),
        IconButton(onPressed: load, icon: const Icon(Icons.refresh)),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: Text('المكوّنات الداخلية (${parts.length})', style: Theme.of(context).textTheme.titleMedium)),
        if (canWrite) FilledButton.icon(onPressed: registerPart, icon: const Icon(Icons.add), label: const Text('إضافة مكوّن')),
      ]),
      Expanded(child: loading ? const Center(child: CircularProgressIndicator()) : ListView(children: parts.map((p) {
        final status = p['status'].toString();
        final manufacturer = p['manufacturer']?.toString().trim() ?? '';
        final model = p['model']?.toString().trim() ?? '';
        final serial = p['serial_number']?.toString().trim() ?? '';
        return ListTile(
          title: Text('${p['name']} — ${p['component_type']}'),
          subtitle: Text('الرقم الداخلي: ${p['component_number']} • الشركة: ${manufacturer.isEmpty ? '—' : manufacturer} • موديل القطعة: ${model.isEmpty ? '—' : model} • الرقم التسلسلي: ${serial.isEmpty ? 'غير متوفر' : serial} • الحالة: $status'),
          trailing: PopupMenuButton<String>(
            onSelected: (v) { if (v == 'history') history(p); if (v == 'install') act(p, 'install'); if (v == 'remove') act(p, 'remove'); if (v == 'replace') act(p, 'replace'); },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'history', child: Text('سجل الحركة')),
              if (canWrite && status != 'installed') const PopupMenuItem(value: 'install', child: Text('تركيب')),
              if (canWrite && status == 'installed') const PopupMenuItem(value: 'remove', child: Text('فك')),
              if (canWrite && status == 'installed') const PopupMenuItem(value: 'replace', child: Text('استبدال بمكوّن آخر')),
            ],
          ),
        );
      }).toList())),
    ]),
  ));
}