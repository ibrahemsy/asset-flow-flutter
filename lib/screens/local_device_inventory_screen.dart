import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../services/device_inventory_service.dart';
import '../services/local_repository.dart';

class LocalDeviceInventoryScreen extends StatefulWidget {
  const LocalDeviceInventoryScreen({super.key, required this.user});
  final dynamic user;

  @override
  State<LocalDeviceInventoryScreen> createState() => _LocalDeviceInventoryScreenState();
}

class _LocalDeviceInventoryScreenState extends State<LocalDeviceInventoryScreen> {
  final _inventory = DeviceInventoryService();
  final _repo = LocalRepository();
  final _search = TextEditingController();
  List<Map<String, Object?>> _devices = [];
  List<Map<String, Object?>> _programs = DeviceInventoryService.knownPrograms
      .map((name) => <String, Object?>{'name': name, 'installed': null}).toList();
  List<Map<String, Object?>> _documents = [];
  String? _deviceId;
  String? _programName;
  bool _busy = false;
  String _query = '';

  @override
  void initState() { super.initState(); _loadDevices(); }

  @override
  void dispose() { _search.dispose(); super.dispose(); }

  Future<void> _loadDevices() async {
    final devices = await _repo.all('devices');
    if (!mounted) return;
    setState(() => _devices = devices);
    if (_devices.isNotEmpty && _deviceId == null) {
      await _selectDevice(_devices.first);
    }
  }

  Future<void> _selectDevice(Map<String, Object?> device) async {
    final id = device['id'].toString();
    final programs = await _inventory.softwareFor(id);
    if (!mounted) return;
    setState(() {
      _deviceId = id;
      _programs = programs.isEmpty
          ? DeviceInventoryService.knownPrograms.map((name) => <String, Object?>{'name': name, 'installed': null}).toList()
          : programs;
      _programName = null;
      _documents = [];
      _query = '';
      _search.clear();
    });
  }

  Future<void> _collectPrograms() async {
    if (_deviceId == null) return;
    setState(() => _busy = true);
    try {
      final found = await _inventory.installedSoftware();
      await _inventory.saveSoftware(deviceId: _deviceId!, items: found);
      final refreshed = await _inventory.softwareFor(_deviceId!);
      if (!mounted) return;
      setState(() { _programs = refreshed; _programName = null; _documents = []; });
      final installed = found.where((p) => p['installed'] == true).length;
      _message('تم تحديث القائمة الجاهزة. البرامج المكتشفة على الجهاز: $installed من ${found.length}.');
    } catch (e) { _message('تعذر فحص البرامج: $e'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _selectProgram(String name) async {
    final docs = await _inventory.documentsFor(_deviceId!, name);
    if (!mounted) return;
    setState(() { _programName = name; _documents = docs; });
  }

  Future<void> _addDocument() async {
    if (_deviceId == null || _programName == null) return;
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'اختر الوثيقة المرتبطة بـ $_programName',
      type: FileType.any,
      allowMultiple: false,
    );
    if (picked == null || picked.files.isEmpty) return;
    final path = picked.files.single.path;
    if (path == null || path.isEmpty) {
      _message('تعذر الحصول على مسار الملف.');
      return;
    }
    final nameController = TextEditingController(text: picked.files.single.name);
    final descriptionController = TextEditingController();
    var primary = _documents.isEmpty;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => AlertDialog(
        title: const Text('إضافة وثيقة للبرنامج'),
        content: SizedBox(width: 480, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameController, decoration: const InputDecoration(labelText: 'اسم الملف أو الوثيقة')),
            const SizedBox(height: 10),
            TextField(controller: descriptionController, maxLines: 3,
              decoration: const InputDecoration(labelText: 'ما المعلومات المهمة التي تحتويها؟', hintText: 'مثال: ملف قوالب المراسلات الرسمية وإعدادات الطباعة')),
            const SizedBox(height: 8),
            SelectableText(path, textDirection: TextDirection.ltr),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: primary,
              onChanged: (v) => setDialogState(() => primary = v ?? false),
              title: const Text('هذه هي النسخة الأساسية المعتمدة'),
            ),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      )),
    );
    if (save == true && nameController.text.trim().isNotEmpty) {
      try {
        await _inventory.saveDocument(
          deviceId: _deviceId!,
          softwareName: _programName!,
          documentName: nameController.text.trim(),
          filePath: path,
          description: descriptionController.text.trim().isEmpty ? null : descriptionController.text.trim(),
          isPrimary: primary,
        );
        await _selectProgram(_programName!);
        _message('تم تسجيل الوثيقة وموقعها محلياً.');
      } on StateError catch (error) {
        _message(error.message);
      } catch (error) {
        _message('تعذر تسجيل الوثيقة: $error');
      }
    }
    nameController.dispose();
    descriptionController.dispose();
  }

  Future<void> _deleteDocument(Map<String, Object?> row) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('حذف سجل الوثيقة؟'),
      content: const Text('سيُحذف سجلها من الدليل فقط، ولن يُحذف الملف الأصلي من الجهاز.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف السجل')),
      ],
    ));
    if (ok == true) {
      await _inventory.deleteDocument(row['id'].toString());
      await _selectProgram(_programName!);
    }
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _programs.where((p) =>
      (p['name'] ?? '').toString().toLowerCase().contains(_query.toLowerCase())).toList();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('دليل البرامج ووثائقها', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 6),
          const Text('قائمة برامج جاهزة، ووثائقها المهمة والنسخة الأساسية وموقع كل ملف على الجهاز.'),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            value: _deviceId,
            decoration: const InputDecoration(labelText: 'الأصل / الجهاز', border: OutlineInputBorder()),
            items: _devices.map((d) => DropdownMenuItem(
              value: d['id'].toString(),
              child: Text('${d['name']} • ${d['asset_number'] ?? d['id']}'),
            )).toList(),
            onChanged: (id) {
              for (final device in _devices) {
                if (device['id']?.toString() == id) { _selectDevice(device); break; }
              }
            },
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, children: [
            FilledButton.icon(
              onPressed: _busy || _deviceId == null ? null : _collectPrograms,
              icon: const Icon(Icons.refresh),
              label: const Text('تحديث حالة البرامج على الجهاز'),
            ),
            if (_busy) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 20,height: 20,child:CircularProgressIndicator(strokeWidth:2))),
          ]),
          const SizedBox(height: 10),
          TextField(
            controller: _search,
            decoration: const InputDecoration(labelText: 'ابحث عن برنامج', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 10),
          Expanded(child: _deviceId == null
            ? const Center(child: Text('أضف جهازاً أولاً من قسم الأصول والأجهزة.'))
            : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(width: 290, child: Card(child: Column(children: [
                const ListTile(title: Text('البرامج المعروفة'), subtitle: Text('اختر برنامجاً لعرض وثائقه')),
                Expanded(child: ListView.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final p = filtered[i];
                    final name = p['name'].toString();
                    final status = p['installed'];
                    final installed = status == 1 || status == true;
                    final checked = status != null;
                    return ListTile(
                      selected: name == _programName,
                      leading: Icon(installed ? Icons.check_circle : Icons.apps, color: installed ? Colors.green : null),
                      title: Text(name),
                      subtitle: Text(!checked ? 'لم يتم التحقق بعد' : installed ? 'مثبت على الجهاز' : 'غير مثبت على الجهاز'),
                      onTap: () => _selectProgram(name),
                    );
                  },
                )),
              ]))),
              const SizedBox(width: 12),
              Expanded(child: Card(child: _programName == null
                ? const Center(child: Text('اختر برنامجاً من القائمة لعرض الوثائق المرتبطة به.'))
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    ListTile(
                      title: Text(_programName!, style: Theme.of(context).textTheme.titleLarge),
                      subtitle: Text('الوثائق والملفات المهمة • ${_documents.length}'),
                      trailing: FilledButton.icon(onPressed: _addDocument, icon: const Icon(Icons.add), label: const Text('إضافة وثيقة')),
                    ),
                    const Divider(height: 1),
                    Expanded(child: _documents.isEmpty
                      ? const Center(child: Text('لا توجد وثائق مسجلة لهذا البرنامج. أضف الوثيقة وحدد النسخة الأساسية.'))
                      : ListView.separated(
                        itemCount: _documents.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (ctx, i) {
                          final row = _documents[i];
                          final primary = row['is_primary'] == 1;
                          return ListTile(
                            leading: Icon(primary ? Icons.verified : Icons.description_outlined, color: primary ? Colors.green : null),
                            title: Text((row['document_name'] ?? '').toString()),
                            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(primary ? 'النسخة الأساسية المعتمدة' : 'نسخة إضافية'),
                              if ((row['description'] ?? '').toString().isNotEmpty) Text(row['description'].toString()),
                              SelectableText((row['file_path'] ?? '').toString(), textDirection: TextDirection.ltr),
                              FutureBuilder<bool>(
                                future: File((row['file_path'] ?? '').toString()).exists(),
                                builder: (context, snapshot) {
                                  if (snapshot.connectionState != ConnectionState.done) {
                                    return const Text('جارٍ التحقق من وجود الملف…');
                                  }
                                  if (snapshot.data == true) {
                                    return const Row(mainAxisSize: MainAxisSize.min, children: [
                                      Icon(Icons.check_circle_outline, size: 16, color: Colors.green),
                                      SizedBox(width: 4),
                                      Text('الملف موجود في هذا المسار'),
                                    ]);
                                  }
                                  return const Row(mainAxisSize: MainAxisSize.min, children: [
                                    Icon(Icons.warning_amber_rounded, size: 16, color: Colors.orange),
                                    SizedBox(width: 4),
                                    Flexible(child: Text('المسار غير متاح حالياً على هذا الجهاز؛ تحقق من القرص أو مسار الشبكة.')),
                                  ]);
                                },
                              ),
                            ]),
                            isThreeLine: true,
                            trailing: PopupMenuButton<String>(
                              onSelected: (v) { if (v == 'delete') _deleteDocument(row); },
                              itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('حذف السجل'))],
                            ),
                          );
                        },
                      )),
                  ]))),
            ]),
          ),
        ]),
      ),
    );
  }
}
