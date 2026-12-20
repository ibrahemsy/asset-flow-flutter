import 'package:flutter/material.dart';
import 'services/asset_flow_api_client.dart';

const apiUrl = String.fromEnvironment('ASSETFLOW_API_BASE_URL');

Future<void> start(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AssetFlowWebApp());
}

class AssetFlowWebApp extends StatelessWidget {
  const AssetFlowWebApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Asset Flow',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF174A79))),
    home: const WebRoot(),
  );
}

class WebRoot extends StatefulWidget {
  const WebRoot({super.key});
  @override
  State<WebRoot> createState() => _WebRootState();
}

class _WebRootState extends State<WebRoot> {
  final url = TextEditingController(text: apiUrl);
  final username = TextEditingController();
  final displayName = TextEditingController();
  final password = TextEditingController();
  AssetFlowApiClient? api;
  Map<String, dynamic>? user;
  List<Map<String, dynamic>> resources = [];
  List<Map<String, dynamic>> rows = [];
  Map<String, dynamic> schema = {};
  String? selected;
  String? error;
  bool setup = false;
  bool busy = false;
  int offset = 0;
  static const pageSize = 50;

  @override
  void dispose() {
    url.dispose();
    username.dispose();
    displayName.dispose();
    password.dispose();
    api?.close();
    super.dispose();
  }

  Future<void> login() async {
    setState(() { busy = true; error = null; });
    final client = AssetFlowApiClient(baseUrl: url.text.trim());
    try {
      if (setup) {
        await client.bootstrap(username: username.text.trim(), displayName: displayName.text.trim(), password: password.text);
      } else {
        await client.signIn(username: username.text.trim(), password: password.text);
      }
      final me = await client.currentUser();
      final list = await client.resources();
      if (!mounted) { await client.close(); return; }
      await api?.close();
      setState(() {
        api = client;
        user = me;
        resources = list;
        selected = list.isEmpty ? null : list.first['name'].toString();
        password.clear();
      });
      await load();
    } catch (e) {
      await client.close();
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    final client = api;
    final name = selected;
    if (client == null || name == null) return;
    setState(() { busy = true; error = null; });
    try {
      final results = await Future.wait([client.schema(name), client.list(name, limit: pageSize, offset: offset)]);
      if (!mounted) return;
      setState(() {
        schema = Map<String, dynamic>.from(results[0] as Map);
        rows = results[1] as List<Map<String, dynamic>>;
      });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> inventoryMovement() async {
    final client = api;
    if (client == null) return;
    setState(() { busy = true; error = null; });
    try {
      final results = await Future.wait([
        client.list('stock-items', limit: 500),
        client.list('warehouses', limit: 500),
        client.list('devices', limit: 500),
        client.list('employees', limit: 500),
      ]);
      if (!mounted) return;
      final values = await showDialog<Map<String, Object?>>(
        context: context,
        builder: (_) => InventoryMovementEditor(
          items: results[0],
          warehouses: results[1],
          devices: results[2],
          employees: results[3],
        ),
      );
      if (values == null) return;
      await client.createInventoryMovement(
        movementType: values['movementType'] as String,
        itemId: values['itemId'] as String,
        quantity: values['quantity'] as num,
        sourceWarehouseId: values['sourceWarehouseId'] as String?,
        destinationWarehouseId: values['destinationWarehouseId'] as String?,
        referenceNumber: values['referenceNumber'] as String?,
        reason: values['reason'] as String,
        serialNumbers: values['serialNumbers'] as List<String>,
        deviceId: values['deviceId'] as String?,
        employeeId: values['employeeId'] as String?,
        notes: values['notes'] as String?,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم تسجيل حركة المخزون على الخادم المركزي.')),
      );
      await load();
    } catch (e) {
      if (mounted) setState(() => error = 'تعذر تسجيل حركة المخزون: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> custody() async {
    final client = api;
    if (client == null) return;
    setState(() { busy = true; error = null; });
    try {
      final results = await Future.wait([
        client.list('employees', limit: 500),
        client.list('devices', limit: 500),
      ]);
      if (!mounted) return;
      final values = await showDialog<Map<String, Object?>>(
        context: context,
        builder: (_) => CustodyEditor(employees: results[0], devices: results[1]),
      );
      if (values == null) return;
      final operation = values['operation'] as String;
      final fromId = values['employeeFromId'] as String?;
      final toId = values['employeeToId'] as String?;
      final notes = values['notes'] as String?;
      final ids = (values['deviceIds'] as List?)?.cast<String>() ?? const <String>[];
      if (operation == 'handover') {
        await client.handoverAssets(employeeToId: toId!, deviceIds: ids, conditionOnIssue: values['condition'] as String?, notes: notes);
      } else if (operation == 'return') {
        await client.returnAssets(employeeFromId: fromId!, deviceIds: ids, conditionOnReturn: values['returnCondition'] as String?, notes: notes);
      } else if (operation == 'transfer') {
        await client.transferAssets(employeeFromId: fromId!, employeeToId: toId!, deviceIds: ids, conditionOnIssue: values['condition'] as String?, notes: notes);
      } else {
        await client.replaceAsset(
          employeeToId: toId!,
          oldDeviceId: values['oldDeviceId'] as String,
          newDeviceId: values['newDeviceId'] as String,
          conditionOnIssue: values['condition'] as String?,
          conditionOnReturn: values['returnCondition'] as String?,
          notes: notes,
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تنفيذ معاملة العهدة وحفظ المحضر في قاعدة البيانات المشتركة.')));
      await load();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> logout() async {
    await api?.signOut();
    await api?.close();
    if (!mounted) return;
    setState(() { api = null; user = null; rows = []; schema = {}; resources = []; selected = null; });
  }

  Future<void> edit([Map<String, dynamic>? row]) async {
    final client = api;
    final name = selected;
    if (client == null || name == null || schema['writable'] != true) return;
    final columns = (schema['columns'] as List? ?? const [])
        .whereType<Map>()
        .map((v) => Map<String, dynamic>.from(v))
        .where((v) => v['system'] != true && v['primaryKey'] != true && v['name'] != 'id')
        .toList();
    final values = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => RecordEditor(columns: columns, initial: row ?? const {}, title: row == null ? 'إضافة سجل' : 'تعديل سجل'),
    );
    if (values == null) return;
    setState(() { busy = true; error = null; });
    try {
      if (row == null) {
        await client.create(name, values);
      } else {
        await client.update(name, row['id'].toString(), values);
      }
      await load();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => user == null ? loginView() : workspaceView();

  Widget loginView() => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.inventory_2_outlined, size: 54),
                    const SizedBox(height: 10),
                    Text('Asset Flow', style: Theme.of(context).textTheme.headlineMedium, textAlign: TextAlign.center),
                    const Text('إدارة الأصول والعهدة والشبكات', textAlign: TextAlign.center),
                    const SizedBox(height: 24),
                    TextField(controller: url, keyboardType: TextInputType.url, textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(labelText: 'عنوان خادم Asset Flow API', hintText: 'https://server.example.com')),
                    const SizedBox(height: 12),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('تسجيل الدخول')),
                        ButtonSegment(value: true, label: Text('التهيئة الأولى')),
                      ],
                      selected: {setup},
                      onSelectionChanged: (v) => setState(() => setup = v.first),
                    ),
                    const SizedBox(height: 12),
                    TextField(controller: username, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'اسم المستخدم')),
                    if (setup) ...[
                      const SizedBox(height: 12),
                      TextField(controller: displayName, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
                    ],
                    const SizedBox(height: 12),
                    TextField(controller: password, obscureText: true, textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(labelText: 'كلمة المرور'), onSubmitted: (_) => login()),
                    if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: busy ? null : login,
                      child: busy ? const CircularProgressIndicator() : Text(setup ? 'إنشاء المدير الأول' : 'دخول'),
                    ),
                    const SizedBox(height: 12),
                    const Text('يتصل إصدار الويب بالخادم المركزي. فعّل HTTPS واسمح بعنوان الموقع ضمن إعدادات CORS للخادم.', textAlign: TextAlign.center),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget workspaceView() {
    final canWrite = schema['writable'] == true && (user?['role'] == 'director' || user?['role'] == 'technician');
    final cols = (schema['columns'] as List? ?? const [])
        .whereType<Map>()
        .map((x) => Map<String, dynamic>.from(x))
        .where((x) => x['name'] != 'data_json' && x['name'] != 'details_json')
        .take(7).toList();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('Asset Flow — إدارة الأصول'),
          actions: [
            Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Center(child: Text((user?['displayName'] ?? '').toString()))),
            IconButton(onPressed: logout, tooltip: 'تسجيل الخروج', icon: const Icon(Icons.logout)),
          ]),
        body: Row(
          children: [
            SizedBox(
              width: 260,
              child: Material(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                child: ListView(
                  children: [
                    for (final r in resources)
                      ListTile(
                        selected: selected == r['name'],
                        leading: const Icon(Icons.table_chart_outlined),
                        title: Text(resourceName(r['name'].toString())),
                        onTap: () { setState(() { selected = r['name'].toString(); offset = 0; }); load(); },
                      ),
                  ],
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 10,
                      children: [
                        Text(resourceName(selected ?? ''), style: Theme.of(context).textTheme.titleLarge),
                        Wrap(spacing: 8, children: [
                          OutlinedButton.icon(onPressed: busy ? null : load, icon: const Icon(Icons.refresh), label: const Text('تحديث')),
                          if (selected == 'devices' || selected == 'custody-documents')
                            OutlinedButton.icon(onPressed: busy ? null : custody, icon: const Icon(Icons.assignment_ind_outlined), label: const Text('معاملة عهدة')),
                          if (selected == 'stock-items' || selected == 'stock-balances' || selected == 'stock-movements' || selected == 'stock-item-serials')
                            OutlinedButton.icon(onPressed: busy || !canWrite ? null : inventoryMovement, icon: const Icon(Icons.swap_horiz), label: const Text('حركة مخزون')),
                          if (canWrite) FilledButton.icon(onPressed: busy ? null : () => edit(), icon: const Icon(Icons.add), label: const Text('إضافة سجل')),
                        ]),
                      ],
                    ),
                  ),
                  if (error != null) Padding(padding: const EdgeInsets.all(12), child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                  if (busy) const LinearProgressIndicator(),
                  Expanded(
                    child: rows.isEmpty && !busy
                        ? const Center(child: Text('لا توجد سجلات في هذا القسم.'))
                        : Scrollbar(
                            thumbVisibility: true,
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.all(12),
                              child: SingleChildScrollView(
                                child: DataTable(
                                  columns: [
                                    for (final c in cols) DataColumn(label: Text(c['name'].toString())),
                                    if (canWrite) const DataColumn(label: Text('تعديل')),
                                  ],
                                  rows: [
                                    for (final r in rows)
                                      DataRow(cells: [
                                        for (final c in cols)
                                          DataCell(ConstrainedBox(
                                            constraints: const BoxConstraints(maxWidth: 220),
                                            child: SelectableText((r[c['name']] ?? '—').toString(), maxLines: 2),
                                          )),
                                        if (canWrite) DataCell(IconButton(onPressed: () => edit(r), icon: const Icon(Icons.edit_outlined))),
                                      ]),
                                  ],
                                ),
                              ),
                            ),
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      OutlinedButton(
                        onPressed: offset == 0 || busy ? null : () { setState(() => offset = (offset - pageSize).clamp(0, 1 << 30)); load(); },
                        child: const Text('السابق'),
                      ),
                      Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text('السجلات ' + (offset + 1).toString() + ' – ' + (offset + rows.length).toString())),
                      OutlinedButton(
                        onPressed: rows.length < pageSize || busy ? null : () { setState(() => offset += pageSize); load(); },
                        child: const Text('التالي'),
                      ),
                    ]),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String resourceName(String value) => switch (value) {
    'devices' => 'الأصول والأجهزة', 'employees' => 'الموظفون', 'departments' => 'الأقسام',
    'movements' => 'حركات الأصول', 'maintenance-tickets' => 'الصيانة', 'phone-directory' => 'دليل الهواتف',
    'network-switches' => 'السويتشات', 'network-switch-ports' => 'منافذ السويتشات',
    'network-buildings' => 'المباني', 'network-floors' => 'الطوابق', 'network-rooms' => 'الغرف',
    'network-outlets' => 'نقاط الشبكة', 'network-outlet-jacks' => 'مخارج النقاط',
    'network-cables' => 'الكابلات', 'network-racks' => 'الخزائن الشبكية',
    'network-patch-panels' => 'Patch Panels', 'network-patch-panel-ports' => 'منافذ Patch Panels',
    'network-cable-routes' => 'مسارات الكابلات', 'network-cable-route-segments' => 'مقاطع المسارات',
    'custody-documents' => 'محاضر العهدة', 'asset-accessories' => 'ملحقات الأصول',
    'device-components' => 'مكونات الأجهزة', 'warehouses' => 'المستودعات',
    'stock-items' => 'مواد المخزون', 'stock-balances' => 'أرصدة المخزون',
    'stock-movements' => 'حركات المخزون', 'stock-item-serials' => 'الأرقام التسلسلية',
    'pending-requests' => 'طلبات الموافقة', _ => value,
  };
}

class RecordEditor extends StatefulWidget {
  const RecordEditor({super.key, required this.columns, required this.initial, required this.title});
  final List<Map<String, dynamic>> columns;
  final Map<String, dynamic> initial;
  final String title;
  @override
  State<RecordEditor> createState() => _RecordEditorState();
}

class _RecordEditorState extends State<RecordEditor> {
  final key = GlobalKey<FormState>();
  final controllers = <String, TextEditingController>{};
  final booleans = <String, bool>{};

  @override
  void initState() {
    super.initState();
    for (final c in widget.columns) {
      final name = c['name'].toString();
      final type = (c['type'] ?? '').toString().toUpperCase();
      if (type.contains('INT') && (name.startsWith('is_') || name == 'track_serial')) {
        booleans[name] = widget.initial[name] == 1 || widget.initial[name] == true;
      } else {
        controllers[name] = TextEditingController(text: widget.initial[name]?.toString() ?? '');
      }
    }
  }

  @override
  void dispose() {
    for (final c in controllers.values) { c.dispose(); }
    super.dispose();
  }

  void save() {
    if (!key.currentState!.validate()) return;
    final values = <String, Object?>{};
    for (final c in widget.columns) {
      final name = c['name'].toString();
      if (booleans.containsKey(name)) {
        values[name] = booleans[name] == true;
        continue;
      }
      final raw = controllers[name]?.text.trim() ?? '';
      final type = (c['type'] ?? '').toString().toUpperCase();
      values[name] = raw.isEmpty ? null : type.contains('INT')
          ? (int.tryParse(raw) ?? raw)
          : (type.contains('REAL') || type.contains('NUM') || type.contains('FLOA') || type.contains('DOUB'))
              ? (num.tryParse(raw) ?? raw) : raw;
    }
    Navigator.of(context).pop(values);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 560,
      child: Form(
        key: key,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final c in widget.columns) ...[
              if (booleans.containsKey(c['name']))
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(c['name'].toString()),
                  value: booleans[c['name']] == true,
                  onChanged: (v) => setState(() => booleans[c['name'].toString()] = v),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextFormField(
                    controller: controllers[c['name']],
                    decoration: InputDecoration(labelText: c['name'].toString(), helperText: c['type']?.toString()),
                    minLines: c['name'] == 'notes' ? 2 : 1,
                    maxLines: c['name'] == 'notes' ? 4 : 1,
                    validator: c['required'] == true && c['defaultValue'] == null
                      ? (v) => v == null || v.trim().isEmpty ? 'هذا الحقل مطلوب' : null
                      : null,
                  ),
                ),
            ],
          ]),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
      FilledButton(onPressed: save, child: const Text('حفظ')),
    ],
  );
}

class CustodyEditor extends StatefulWidget {
  const CustodyEditor({super.key, required this.employees, required this.devices});
  final List<Map<String, dynamic>> employees;
  final List<Map<String, dynamic>> devices;
  @override
  State<CustodyEditor> createState() => _CustodyEditorState();
}

class _CustodyEditorState extends State<CustodyEditor> {
  final _formKey = GlobalKey<FormState>();
  final _notes = TextEditingController();
  String _operation = 'handover';
  String? _fromId;
  String? _toId;
  String? _oldDeviceId;
  String? _newDeviceId;
  String _condition = 'good';
  String _returnCondition = 'good';
  final Set<String> _selectedDevices = {};

  @override
  void dispose() { _notes.dispose(); super.dispose(); }

  String _employeeName(Map<String, dynamic> e) =>
      (e['full_name'] ?? e['employee_number'] ?? e['id']).toString();

  String _deviceName(Map<String, dynamic> d) =>
      [d['asset_number'], d['name'], d['serial_number']]
          .where((v) => v != null && v.toString().isNotEmpty)
          .join(' — ');

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    if (_operation != 'replacement' && _selectedDevices.isEmpty) return;
    if (_operation == 'replacement' && (_oldDeviceId == null || _newDeviceId == null || _oldDeviceId == _newDeviceId)) return;
    Navigator.of(context).pop(<String, Object?>{
      'operation': _operation,
      'employeeFromId': _fromId,
      'employeeToId': _toId,
      'deviceIds': _selectedDevices.toList(),
      'oldDeviceId': _oldDeviceId,
      'newDeviceId': _newDeviceId,
      'condition': _condition,
      'returnCondition': _returnCondition,
      'notes': _notes.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final normalAction = _operation != 'replacement';
    return AlertDialog(
      title: const Text('معاملة العهدة'),
      content: SizedBox(
        width: 620,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  value: _operation,
                  decoration: const InputDecoration(labelText: 'نوع المعاملة'),
                  items: const [
                    DropdownMenuItem(value: 'handover', child: Text('تسليم عهدة')),
                    DropdownMenuItem(value: 'return', child: Text('إرجاع عهدة')),
                    DropdownMenuItem(value: 'transfer', child: Text('نقل عهدة بين موظفين')),
                    DropdownMenuItem(value: 'replacement', child: Text('استبدال جهاز')),
                  ],
                  onChanged: (v) => setState(() { _operation = v ?? 'handover'; _selectedDevices.clear(); }),
                ),
                const SizedBox(height: 12),
                if (_operation == 'return' || _operation == 'transfer')
                  DropdownButtonFormField<String>(
                    value: _fromId,
                    decoration: const InputDecoration(labelText: 'الموظف الحالي'),
                    items: widget.employees.map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text(_employeeName(e)))).toList(),
                    onChanged: (v) => setState(() => _fromId = v),
                    validator: (v) => v == null ? 'اختر الموظف الحالي' : null,
                  ),
                if (_operation != 'return') ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _toId,
                    decoration: InputDecoration(labelText: _operation == 'handover' ? 'الموظف المستلم' : 'الموظف الجديد'),
                    items: widget.employees.map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text(_employeeName(e)))).toList(),
                    onChanged: (v) => setState(() => _toId = v),
                    validator: (v) => v == null ? 'اختر الموظف' : null,
                  ),
                ],
                const SizedBox(height: 14),
                if (normalAction) ...[
                  Text('حدد الأجهزة (' + _selectedDevices.length.toString() + ')', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView(
                      shrinkWrap: true,
                      children: widget.devices.map((d) {
                        final id = d['id'].toString();
                        final selected = _selectedDevices.contains(id);
                        return CheckboxListTile(
                          dense: true,
                          value: selected,
                          title: Text(_deviceName(d)),
                          subtitle: Text((d['status'] ?? '').toString()),
                          onChanged: (v) => setState(() {
                            if (v == true) { _selectedDevices.add(id); } else { _selectedDevices.remove(id); }
                          }),
                        );
                      }).toList(),
                    ),
                  ),
                ] else ...[
                  DropdownButtonFormField<String>(
                    value: _oldDeviceId,
                    decoration: const InputDecoration(labelText: 'الجهاز المستبدل / المُعاد'),
                    items: widget.devices.map((d) => DropdownMenuItem(value: d['id'].toString(), child: Text(_deviceName(d)))).toList(),
                    onChanged: (v) => setState(() => _oldDeviceId = v),
                    validator: (v) => v == null ? 'اختر الجهاز القديم' : null,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _newDeviceId,
                    decoration: const InputDecoration(labelText: 'الجهاز البديل / الجديد'),
                    items: widget.devices.map((d) => DropdownMenuItem(value: d['id'].toString(), child: Text(_deviceName(d)))).toList(),
                    onChanged: (v) => setState(() => _newDeviceId = v),
                    validator: (v) => v == null ? 'اختر الجهاز البديل' : null,
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: _condition,
                  decoration: const InputDecoration(labelText: 'حالة الجهاز المسلم'),
                  items: const [
                    DropdownMenuItem(value: 'good', child: Text('سليم')),
                    DropdownMenuItem(value: 'needs_inspection', child: Text('يحتاج إلى فحص')),
                    DropdownMenuItem(value: 'damaged', child: Text('متضرر')),
                  ],
                  onChanged: (v) => setState(() => _condition = v ?? 'good'),
                ),
                if (_operation == 'return' || _operation == 'replacement') ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _returnCondition,
                    decoration: const InputDecoration(labelText: 'حالة الجهاز المرتجع'),
                    items: const [
                      DropdownMenuItem(value: 'good', child: Text('سليم')),
                      DropdownMenuItem(value: 'needs_inspection', child: Text('يحتاج إلى فحص')),
                      DropdownMenuItem(value: 'damaged', child: Text('متضرر')),
                    ],
                    onChanged: (v) => setState(() => _returnCondition = v ?? 'good'),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(controller: _notes, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'ملاحظات')),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('إلغاء')),
        FilledButton(onPressed: _submit, child: const Text('تنفيذ المعاملة')),
      ],
    );
  }
}



class InventoryMovementEditor extends StatefulWidget {
  const InventoryMovementEditor({
    super.key,
    required this.items,
    required this.warehouses,
    required this.devices,
    required this.employees,
  });

  final List<Map<String, dynamic>> items;
  final List<Map<String, dynamic>> warehouses;
  final List<Map<String, dynamic>> devices;
  final List<Map<String, dynamic>> employees;

  @override
  State<InventoryMovementEditor> createState() => _InventoryMovementEditorState();
}

class _InventoryMovementEditorState extends State<InventoryMovementEditor> {
  final _key = GlobalKey<FormState>();
  final _quantity = TextEditingController(text: '1');
  final _reason = TextEditingController();
  final _reference = TextEditingController();
  final _serials = TextEditingController();
  final _notes = TextEditingController();
  String _type = 'receipt';
  String? _itemId;
  String? _sourceId;
  String? _destinationId;
  String? _deviceId;
  String? _employeeId;

  bool get _needsSource => !{'receipt', 'return'}.contains(_type);
  bool get _needsDestination => {'receipt', 'return', 'transfer'}.contains(_type);

  @override
  void dispose() {
    for (final c in [_quantity, _reason, _reference, _serials, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  String _itemLabel(Map<String, dynamic> row) =>
      '\${row['item_code'] ?? ''} — \${row['name'] ?? ''} (\${row['unit'] ?? ''})';

  String _warehouseLabel(Map<String, dynamic> row) =>
      '\${row['code'] ?? ''} — \${row['name'] ?? ''}';

  void _submit() {
    if (!_key.currentState!.validate()) return;
    final quantity = num.tryParse(_quantity.text.trim().replaceAll(',', '.'));
    if (quantity == null || quantity <= 0) return;
    final serials = _serials.text
        .split(RegExp(r'[\\r\\n,;]+'))
        .map((x) => x.trim())
        .where((x) => x.isNotEmpty)
        .toSet()
        .toList();
    if (_serials.text.trim().isNotEmpty && serials.length != _serials.text
        .split(RegExp(r'[\\r\\n,;]+')).where((x) => x.trim().isNotEmpty).length) {
      return;
    }
    Navigator.of(context).pop(<String, Object?>{
      'movementType': _type,
      'itemId': _itemId!,
      'quantity': quantity,
      'sourceWarehouseId': _needsSource ? _sourceId : null,
      'destinationWarehouseId': _needsDestination ? _destinationId : null,
      'referenceNumber': _reference.text.trim().isEmpty ? null : _reference.text.trim(),
      'reason': _reason.text.trim(),
      'serialNumbers': serials,
      'deviceId': _deviceId,
      'employeeId': _employeeId,
      'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: AlertDialog(
      title: const Text('تسجيل حركة مخزون'),
      content: SizedBox(
        width: 560,
        child: Form(
          key: _key,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'نوع الحركة'),
                items: const [
                  DropdownMenuItem(value: 'receipt', child: Text('استلام إلى المستودع')),
                  DropdownMenuItem(value: 'return', child: Text('إرجاع من عهدة')),
                  DropdownMenuItem(value: 'issue', child: Text('صرف من المستودع')),
                  DropdownMenuItem(value: 'transfer', child: Text('نقل بين مستودعين')),
                  DropdownMenuItem(value: 'adjustment_in', child: Text('تسوية زيادة')),
                  DropdownMenuItem(value: 'adjustment_out', child: Text('تسوية نقص')),
                ],
                onChanged: (v) => setState(() {
                  _type = v ?? 'receipt';
                  _sourceId = null;
                  _destinationId = null;
                }),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _itemId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'الصنف'),
                items: widget.items.map((x) => DropdownMenuItem(
                  value: x['id'].toString(), child: Text(_itemLabel(x), overflow: TextOverflow.ellipsis),
                )).toList(),
                onChanged: (v) => setState(() => _itemId = v),
                validator: (v) => v == null ? 'اختر الصنف' : null,
              ),
              if (_needsSource) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _sourceId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'المستودع المصدر'),
                  items: widget.warehouses.map((x) => DropdownMenuItem(
                    value: x['id'].toString(), child: Text(_warehouseLabel(x), overflow: TextOverflow.ellipsis),
                  )).toList(),
                  onChanged: (v) => setState(() => _sourceId = v),
                  validator: (v) => _needsSource && v == null ? 'اختر المستودع المصدر' : null,
                ),
              ],
              if (_needsDestination) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _destinationId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'المستودع الوجهة'),
                  items: widget.warehouses.map((x) => DropdownMenuItem(
                    value: x['id'].toString(), child: Text(_warehouseLabel(x), overflow: TextOverflow.ellipsis),
                  )).toList(),
                  onChanged: (v) => setState(() => _destinationId = v),
                  validator: (v) => _needsDestination && v == null ? 'اختر المستودع الوجهة' : null,
                ),
              ],
              const SizedBox(height: 10),
              TextFormField(
                controller: _quantity,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'الكمية'),
                validator: (v) {
                  final value = num.tryParse((v ?? '').trim().replaceAll(',', '.'));
                  return value == null || value <= 0 ? 'أدخل كمية أكبر من صفر' : null;
                },
              ),
              if (_type == 'issue') ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _deviceId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'الجهاز المرتبط (اختياري)'),
                  items: widget.devices.map((x) => DropdownMenuItem(
                    value: x['id'].toString(), child: Text((x['name'] ?? x['asset_number'] ?? '').toString()),
                  )).toList(),
                  onChanged: (v) => setState(() => _deviceId = v),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _employeeId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'الموظف المستلم (اختياري)'),
                  items: widget.employees.map((x) => DropdownMenuItem(
                    value: x['id'].toString(), child: Text((x['full_name'] ?? x['employee_number'] ?? '').toString()),
                  )).toList(),
                  onChanged: (v) => setState(() => _employeeId = v),
                ),
              ],
              const SizedBox(height: 10),
              TextFormField(
                controller: _serials,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'الأرقام التسلسلية (اختياري)',
                  helperText: 'رقم في كل سطر؛ إلزامي للأصناف المتتبعة بالتسلسل.',
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(controller: _reference, decoration: const InputDecoration(labelText: 'رقم مرجعي (اختياري)')),
              const SizedBox(height: 10),
              TextFormField(controller: _reason, minLines: 2, maxLines: 3,
                decoration: const InputDecoration(labelText: 'سبب الحركة'),
                validator: (v) => v == null || v.trim().isEmpty ? 'سبب الحركة مطلوب' : null),
              const SizedBox(height: 10),
              TextFormField(controller: _notes, minLines: 2, maxLines: 3,
                decoration: const InputDecoration(labelText: 'ملاحظات (اختياري)')),
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('إلغاء')),
        FilledButton(onPressed: _submit, child: const Text('تنفيذ الحركة')),
      ],
    ),
  );
}
