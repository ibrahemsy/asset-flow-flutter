import 'package:flutter/material.dart';
import 'services/asset_flow_api_client.dart';

const apiUrl = String.fromEnvironment('ASSETFLOW_API_BASE_URL');

Future<void> runApp(List<String> args) async {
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
