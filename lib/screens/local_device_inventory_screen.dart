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
  List<Map<String, Object?>> _software = [];
  List<Map<String, Object?>> _files = [];
  String? _deviceId;
  String? _deviceName;
  bool _busy = false;
  String _query = '';
  String _section = 'software';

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
    final software = await _inventory.softwareFor(id);
    final files = await _inventory.filesFor(id);
    if (!mounted) return;
    setState(() {
      _deviceId = id;
      _deviceName = device['name']?.toString() ?? 'جهاز';
      _software = software;
      _files = files;
      _query = '';
      _search.clear();
    });
  }

  Future<void> _collectSoftware() async {
    if (_deviceId == null) return;
    setState(() => _busy = true);
    try {
      final found = await _inventory.installedSoftware();
      final count = await _inventory.saveSoftware(deviceId: _deviceId!, items: found);
      final refreshed = await _inventory.softwareFor(_deviceId!);
      if (!mounted) return;
      setState(() { _software = refreshed; _section = 'software'; });
      _message('تم تسجيل $count برنامجاً من سجل البرامج المثبتة في Windows.');
    } catch (e) { _message('تعذر جمع البرامج: $e'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _scanFiles() async {
    if (_deviceId == null) return;
    final selected = await FilePicker.platform.getDirectoryPath(dialogTitle: 'اختر مجلداً لفهرسة ملفاته');
    if (selected == null || selected.isEmpty) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد فهرسة الملفات'),
        content: Text('سيتم فهرسة أسماء الملفات وامتداداتها وأحجامها ومساراتها داخل:\n$selected\nلن يتم فتح الملفات أو نسخ محتوياتها. الحد الأقصى 20,000 ملف لكل عملية.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('بدء الفهرسة')),
        ],
      ),
    );
    if (approved != true) return;
    setState(() => _busy = true);
    try {
      final count = await _inventory.scanFolder(deviceId: _deviceId!, rootPath: selected);
      final refreshed = await _inventory.filesFor(_deviceId!);
      if (!mounted) return;
      setState(() { _files = refreshed; _section = 'files'; });
      _message('اكتملت فهرسة $count ملفاً. لم يتم نسخ أي ملف.');
    } catch (e) { _message('تعذرت فهرسة المجلد: $e'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _refresh() async {
    if (_deviceId == null) return;
    final software = await _inventory.softwareFor(_deviceId!);
    final files = await _inventory.filesFor(_deviceId!, query: _query);
    if (mounted) setState(() { _software = software; _files = files; });
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  String _size(Object? raw) {
    final bytes = (raw as num?)?.toInt() ?? 0;
    if (bytes < 1024) return '$bytes بايت';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} كيلوبايت';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} ميغابايت';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} غيغابايت';
  }

  @override
  Widget build(BuildContext context) {
    final selected = _devices.where((d) => d['id']?.toString() == _deviceId).firstOrNull;
    final visibleFiles = _query.isEmpty ? _files : _files.where((f) =>
      ['file_name', 'full_path', 'extension'].any((k) => (f[k] ?? '').toString().toLowerCase().contains(_query.toLowerCase()))
    ).toList();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('برامج وملفات الأجهزة', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('جرد محلي اختياري للبرامج المثبتة وفهرسة بيانات الملفات دون نسخ محتوياتها.'),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            value: _deviceId,
            decoration: const InputDecoration(labelText: 'الأصل / الجهاز', border: OutlineInputBorder()),
            items: _devices.map((d) => DropdownMenuItem(
              value: d['id'].toString(),
              child: Text('${d['name']} • ${d['asset_number'] ?? d['id']}'),
            )).toList(),
            onChanged: (id) {
              final device = _devices.where((d) => d['id']?.toString() == id).firstOrNull;
              if (device != null) _selectDevice(device);
            },
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(onPressed: _busy || _deviceId == null ? null : _collectSoftware,
              icon: const Icon(Icons.install_desktop), label: const Text('جرد البرامج المثبتة')),
            OutlinedButton.icon(onPressed: _busy || _deviceId == null ? null : _scanFiles,
              icon: const Icon(Icons.folder_search_outlined), label: const Text('فهرسة مجلد ملفات')),
            IconButton(onPressed: _busy ? null : _refresh, tooltip: 'تحديث', icon: const Icon(Icons.refresh)),
          ]),
          if (_busy) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'software', label: Text('البرامج'), icon: Icon(Icons.apps)),
              ButtonSegment(value: 'files', label: Text('الملفات'), icon: Icon(Icons.folder_outlined)),
            ],
            selected: {_section},
            onSelectionChanged: (v) => setState(() => _section = v.first),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _search,
            decoration: InputDecoration(
              labelText: _section == 'software' ? 'بحث باسم البرنامج أو الشركة أو الوظيفة' : 'بحث باسم الملف أو المسار أو الامتداد',
              prefixIcon: const Icon(Icons.search),
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(onPressed: () { _search.clear(); setState(() => _query = ''); _refresh(); }, icon: const Icon(Icons.clear)),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 8),
          Expanded(child: _deviceId == null
            ? const Center(child: Text('أضف أصلاً أولاً من قسم الأصول والأجهزة.'))
            : _section == 'software'
              ? _software.isEmpty
                ? const Center(child: Text('لم يتم جرد البرامج بعد. اضغط «جرد البرامج المثبتة».'))
                : ListView.separated(
                    itemCount: _software.where((s) => [s['name'], s['publisher'], s['purpose']].any((v) => (v ?? '').toString().toLowerCase().contains(_query.toLowerCase()))).length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final rows = _software.where((s) => [s['name'], s['publisher'], s['purpose']].any((v) => (v ?? '').toString().toLowerCase().contains(_query.toLowerCase()))).toList();
                      final row = rows[i];
                      return ListTile(
                        leading: const CircleAvatar(child: Icon(Icons.apps)),
                        title: Text((row['name'] ?? '').toString()),
                        subtitle: Text([
                          if ((row['publisher'] ?? '').toString().isNotEmpty) row['publisher'],
                          if ((row['version'] ?? '').toString().isNotEmpty) 'الإصدار ${row['version']}',
                          row['purpose'],
                          if ((row['install_location'] ?? '').toString().isNotEmpty) row['install_location'],
                        ].join(' • ')),
                      );
                    },
                  )
              : visibleFiles.isEmpty
                ? const Center(child: Text('لا توجد ملفات مفهرسة ضمن هذا النطاق.'))
                : ListView.separated(
                    itemCount: visibleFiles.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final row = visibleFiles[i];
                      return ListTile(
                        leading: const CircleAvatar(child: Icon(Icons.insert_drive_file_outlined)),
                        title: Text((row['file_name'] ?? '').toString()),
                        subtitle: Text('${row['extension'] ?? 'بدون امتداد'} • ${_size(row['size_bytes'])}\n${row['full_path']}'),
                        isThreeLine: true,
                        trailing: Text(_size(row['size_bytes'])),
                      );
                    },
                  )),
        ]),
      ),
    );
  }
}
