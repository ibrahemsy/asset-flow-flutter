import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../services/device_inventory_service.dart';
import '../services/local_repository.dart';
import '../services/local_auth_service.dart';

class LocalDeviceInventoryScreen extends StatefulWidget {
  const LocalDeviceInventoryScreen({super.key, required this.user});
  final LocalUser user;

  @override
  State<LocalDeviceInventoryScreen> createState() => _LocalDeviceInventoryScreenState();
}

class _LocalDeviceInventoryScreenState extends State<LocalDeviceInventoryScreen> {
  final _inventory = DeviceInventoryService();
  final _repo = LocalRepository();
  final _search = TextEditingController();
  List<Map<String, Object?>> _devices = [];
  List<Map<String, Object?>> _programs = [];
  List<Map<String, Object?>> _documents = [];
  List<Map<String, Object?>> _files = [];
  String _section = 'programs';
  String? _deviceId;
  String? _programName;
  bool _busy = false;
  String _query = '';
  bool get _canScan => widget.user.role == 'director' || widget.user.role == 'technician';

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
    final files = await _inventory.filesFor(id);
    if (!mounted) return;
    setState(() {
      _deviceId = id;
      _programs = programs;
      _programName = null;
      _documents = [];
      _files = files;
      _query = '';
      _search.clear();
    });
  }

  Future<void> _collectPrograms() async {
    if (_deviceId == null || !_canScan) return;
    final host = Platform.localHostname;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد جرد البرامج'),
        content: Text(
          'سيتم جمع قائمة البرامج من هذا الكمبيوتر: $host\\n'
          'الأصل المحدد: ${_devices.firstWhere((d) => d['id']?.toString() == _deviceId)['name']}\\n'
          'تابع فقط إذا كان الأصل المحدد هو هذا الكمبيوتر نفسه.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('متابعة الجرد')),
        ],
      ),
    );
    if (accepted != true) return;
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
    final picked = await FilePicker.platform.pickFiles(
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


  Future<void> _scanFiles() async {
    if (_deviceId == null || !_canScan) return;
    final rootPath = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'اختر مجلداً لفهرسة ملفاته',
    );
    if (rootPath == null || rootPath.isEmpty) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد فهرسة الملفات'),
        content: Text(
          'الكمبيوتر الجاري فحصه: ${Platform.localHostname}\\n'
          'الأصل المحدد: ${_devices.firstWhere((d) => d['id']?.toString() == _deviceId)['name']}\\n'
          'سيتم فهرسة أسماء الملفات وامتداداتها وأحجامها ومساراتها داخل:\\n'
          '$rootPath\\n'
          'لن يتم فتح الملفات أو نسخ محتوياتها. الحد الأقصى 20,000 ملف.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('بدء الفهرسة')),
        ],
      ),
    );
    if (approved != true) return;
    setState(() => _busy = true);
    try {
      final count = await _inventory.scanFolder(
        deviceId: _deviceId!,
        rootPath: rootPath,
      );
      final refreshed = await _inventory.filesFor(_deviceId!);
      if (!mounted) return;
      setState(() {
        _files = refreshed;
        _section = 'files';
        _query = '';
        _search.clear();
      });
      _message('اكتملت فهرسة $count ملفاً ضمن المجلد المحدد.');
    } catch (e) {
      _message('تعذرت فهرسة الملفات: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _formatSize(Object? raw) {
    final bytes = (raw as num?)?.toInt() ?? 0;
    if (bytes < 1024) return '$bytes بايت';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} كيلوبايت';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} ميغابايت';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} غيغابايت';
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _programs.where((p) =>
      (p['name'] ?? '').toString().toLowerCase().contains(_query.toLowerCase())).toList();
    final filteredFiles = _files.where((file) =>
      [file['file_name'], file['full_path'], file['extension']]
        .any((value) => (value ?? '').toString().toLowerCase().contains(_query.toLowerCase()))
    ).toList();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('دليل البرامج ووثائقها', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 6),
          const Text('جرد البرامج المسجلة في Windows، مع شرح وظيفتها وربط وثائقها وفهرسة بيانات الملفات في مجلدات تختارها.'),
          const SizedBox(height: 4),
          Text('الكمبيوتر الذي ينفذ الفحص: ${Platform.localHostname}', style: Theme.of(context).textTheme.bodySmall),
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
              onPressed: _busy || _deviceId == null || !_canScan ? null : _collectPrograms,
              icon: const Icon(Icons.refresh),
              label: const Text('تحديث حالة البرامج على الجهاز'),
            ),
            if (_busy) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 20,height: 20,child:CircularProgressIndicator(strokeWidth:2))),
          ]),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'programs', label: Text('البرامج ووثائقها'), icon: Icon(Icons.apps)),
              ButtonSegment(value: 'files', label: Text('ملفات الجهاز'), icon: Icon(Icons.folder_outlined)),
            ],
            selected: {_section},
            onSelectionChanged: (value) => setState(() {
              _section = value.first;
              _query = '';
              _search.clear();
            }),
          ),
          const SizedBox(height: 10),
          if (_section == 'files')
            Align(alignment: Alignment.centerRight, child: FilledButton.icon(
              onPressed: _busy || _deviceId == null || !_canScan ? null : _scanFiles,
              icon: const Icon(Icons.folder_search_outlined),
              label: const Text('فهرسة مجلد من الجهاز'),
            )),
          TextField(
            controller: _search,
            decoration: InputDecoration(
              labelText: _section == 'programs' ? 'ابحث عن برنامج' : 'ابحث باسم الملف أو مساره أو امتداده',
              prefixIcon: const Icon(Icons.search),
              border: const OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 10),
          Expanded(child: _deviceId == null
            ? const Center(child: Text('أضف جهازاً أولاً من قسم الأصول والأجهزة.'))
            : _section == 'files'
              ? filteredFiles.isEmpty
                ? const Center(child: Text('لا توجد ملفات مفهرسة. اختر مجلداً واضغط «فهرسة مجلد من الجهاز».'))
                : ListView.separated(
                    itemCount: filteredFiles.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final file = filteredFiles[i];
                      return ListTile(
                        leading: const CircleAvatar(child: Icon(Icons.insert_drive_file_outlined)),
                        title: Text((file['file_name'] ?? '').toString()),
                        subtitle: Text(
                          '${file['extension'] ?? 'بدون امتداد'} • ${_formatSize(file['size_bytes'])}\\n'
                          '${file['full_path']}\\n'
                          'آخر تعديل: ${file['modified_at'] ?? 'غير متوفر'}',
                        ),
                        isThreeLine: true,
                        trailing: Text(_formatSize(file['size_bytes'])),
                      );
                    },
                  )
              : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(width: 290, child: Card(child: Column(children: [
                const ListTile(title: Text('البرامج المعروفة'), subtitle: Text('اختر برنامجاً لعرض وثائقه')),
                Expanded(child: ListView.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final p = filtered[i];
                    final name = p['name'].toString();
                    final installed = p['installed'] == 1 || p['installed'] == true;
                    return ListTile(
                      selected: name == _programName,
                      leading: Icon(installed ? Icons.check_circle : Icons.apps, color: installed ? Colors.green : null),
                      title: Text(name),
                      subtitle: Text([
                        installed ? 'مثبت على الجهاز' : 'غير مثبت ضمن القائمة المرجعية',
                        if ((p['publisher'] ?? '').toString().isNotEmpty) p['publisher'],
                        if ((p['version'] ?? '').toString().isNotEmpty) 'الإصدار ${p['version']}',
                        (p['purpose'] ?? 'الغرض غير محدد').toString(),
                      ].join(' • ')),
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
                              if ((row['description'] ?? '').toString().isNotEmpty) Text(row['description'].toString()),
                              SelectableText((row['file_path'] ?? '').toString(), textDirection: TextDirection.ltr),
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
