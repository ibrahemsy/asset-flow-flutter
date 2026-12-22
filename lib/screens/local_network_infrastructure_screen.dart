import 'dart:convert';
import '../services/asset_flow_api_client.dart';
import '../services/asset_flow_sync_service.dart';
import 'package:flutter/material.dart';
import '../utils/field_hints.dart';
import '../utils/field_catalog_options.dart';
import '../services/local_field_catalog_service.dart';
import '../widgets/catalog_autocomplete_field.dart';

import '../services/local_auth_service.dart';
import '../services/local_network_infrastructure_service.dart';
import '../utils/network_connection_defaults.dart';

class LocalNetworkInfrastructureScreen extends StatefulWidget {
  const LocalNetworkInfrastructureScreen({super.key, required this.user, this.centralApi});
  final LocalUser user;
  final AssetFlowApiClient? centralApi;

  @override
  State<LocalNetworkInfrastructureScreen> createState() => _LocalNetworkInfrastructureScreenState();
}

class _LocalNetworkInfrastructureScreenState extends State<LocalNetworkInfrastructureScreen> {
  final _service = LocalNetworkInfrastructureService();
  final _fieldCatalog = LocalFieldCatalogService();
  final _formKey = GlobalKey<FormState>();
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _number = TextEditingController();
  final _label = TextEditingController();
  final _cableNumber = TextEditingController();
  final _cableType = TextEditingController(text: 'Cat6');
  final _length = TextEditingController();
  final _endpointAPort = TextEditingController();
  final _endpointBPort = TextEditingController();

  List<Map<String, Object?>> _buildings = [], _floors = [], _rooms = [],
      _outlets = [], _devices = [], _switchPorts = [], _cables = [],
      _stockItems = [], _warehouses = [], _lengthSummary = [], _patchPanels = [], _routes = [], _panelPorts = [];
  String? _buildingId, _floorId, _roomId;
  bool _loading = true, _saving = false;
  bool get _canWrite => widget.user.role == 'director' || widget.user.role == 'technician';

  static const _usageLabels = <String, String>{
    'lan': 'شبكة محلية LAN',
    'internet': 'إنترنت WAN',
    'shared': 'مشترك',
    'ip_phone': 'هواتف IP / VoIP',
    'cctv': 'كاميرات مراقبة CCTV',
    'private': 'شبكة خاصة',
    'spare': 'احتياطي',
    'wifi': 'شبكة لاسلكية Wi-Fi',
    'server': 'شبكة الخوادم ومراكز البيانات',
    'guest': 'شبكة الضيوف',
    'management': 'شبكة إدارة الأجهزة',
    'voice': 'شبكة صوت واتصالات',
    'access_control': 'التحكم بالدخول والأبواب',
    'iot': 'أجهزة إنترنت الأشياء IoT',
    'backup': 'شبكة النسخ الاحتياطي',
    'other': 'أخرى',
  };
  static const _connectionLabels = <String, String>{
    'computer_to_outlet': 'كمبيوتر ← نقطة الشبكة',
    'outlet_to_switch': 'نقطة الشبكة ← السويتش',
    'switch_to_switch': 'سويتش ← سويتش',
    'switch_to_hub': 'سويتش ← Hub',
    'hub_to_switch': 'Hub ← سويتش',
    'hub_to_hub': 'Hub ← Hub',
    'device_to_device': 'جهاز ← جهاز',
    'other': 'توصيل آخر',
  };
  static const _endpointLabels = <String, String>{
    'device': 'جهاز / Hub / Patch Panel',
    'outlet_jack': 'واجهة مقبس الشبكة',
    'outlet_back': 'الجهة الخلفية للمقبس',
    'switch_port': 'منفذ سويتش',
    'patch_panel_port': 'منفذ Patch Panel',
  };
  static final _directCableEndpointLabels = filterNetworkEndpointLabels(
    labels: _endpointLabels,
    supportedTypes: LocalNetworkInfrastructureService.endpointTypes,
  );

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in [
      _code, _name, _number, _label, _cableNumber, _cableType,
      _length, _endpointAPort, _endpointBPort,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  String _usageCodeFromInput(String value) {
    final input=value.trim();
    for(final entry in _usageLabels.entries) {
      if(entry.value==input) return entry.key;
    }
    return input;
  }

  Future<void> _rememberCustomUsage(String value) async {
    final input=value.trim();
    if(input.isNotEmpty && !_usageLabels.values.contains(input)) {
      await _fieldCatalog.remember('network_usage_types',input);
    }
  }

  Widget _usageInput({
    required TextEditingController controller,
    required ValueChanged<String> onChanged,
  }) => CatalogAutocompleteField(
    controller:controller,
    catalogKey:'network_usage_types',
    suggestions:AssetFlowFieldOptions.networkUsageTypes,
    decoration:InputDecoration(
      labelText:'نوع الاستخدام',
      hintText:'اختر نوع استخدام مقترحاً أو اكتب نوعاً جديداً',
      border:const OutlineInputBorder(),
    ),
    onChanged:onChanged,
  );

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      if (widget.centralApi != null) {
        final sync = await AssetFlowSyncService().synchronize(widget.centralApi!);
        if (sync.hasAlerts && mounted) {
          final details = [
            ...sync.warnings.take(2),
            ...sync.failures.take(2),
          ].join(' | ');
          _message('تنبيهات تحديث عناصر الشبكة: $details');
        }
      }
      final values = await Future.wait([
        _service.buildings(actorId: widget.user.id, username: widget.user.username),
        _service.outlets(actorId: widget.user.id, username: widget.user.username),
        _service.devices(actorId: widget.user.id, username: widget.user.username),
        _service.switchPorts(actorId: widget.user.id, username: widget.user.username),
        _service.cables(actorId: widget.user.id, username: widget.user.username),
        _service.stockItems(actorId: widget.user.id, username: widget.user.username),
        _service.warehouses(actorId: widget.user.id, username: widget.user.username),
        _service.cableLengthSummary(actorId: widget.user.id, username: widget.user.username),
        _service.racks(actorId: widget.user.id, username: widget.user.username),
        _service.patchPanels(actorId: widget.user.id, username: widget.user.username),
        _service.cableRoutes(actorId: widget.user.id, username: widget.user.username),
        _service.allPatchPanelPorts(actorId: widget.user.id, username: widget.user.username),
      ]);
      if (!mounted) return;
      setState(() {
        _buildings = values[0];
        _outlets = values[1];
        _devices = values[2];
        _switchPorts = values[3];
        _cables = values[4];
        _stockItems = values[5];
        _warehouses = values[6];
        _lengthSummary = values[7];
        _patchPanels = values[9];
        _routes = values[10];
        _panelPorts = values[11];
        _buildingId = _buildings.any((x) => x['id'] == _buildingId)
            ? _buildingId : (_buildings.isEmpty ? null : _buildings.first['id']?.toString());
      });
      await _loadFloors();
    } catch (error) {
      _message('تعذر تحميل سجل البنية الشبكية: $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadFloors() async {
    final id = _buildingId;
    if (id == null) { if (mounted) setState(() { _floors = []; _rooms = []; }); return; }
    final rows = await _service.floors(buildingId: id, actorId: widget.user.id, username: widget.user.username);
    if (!mounted) return;
    setState(() {
      _floors = rows;
      _floorId = rows.any((x) => x['id'] == _floorId)
          ? _floorId : (rows.isEmpty ? null : rows.first['id']?.toString());
    });
    await _loadRooms();
  }

  Future<void> _loadRooms() async {
    final id = _floorId;
    if (id == null) { if (mounted) setState(() => _rooms = []); return; }
    final rows = await _service.rooms(floorId: id, actorId: widget.user.id, username: widget.user.username);
    if (!mounted) return;
    setState(() {
      _rooms = rows;
      _roomId = rows.any((x) => x['id'] == _roomId)
          ? _roomId : (rows.isEmpty ? null : rows.first['id']?.toString());
    });
  }

  Future<void> _runSave(Future<void> Function() action, String success) async {
    if (!_canWrite) { _message('صلاحية المشاهدة لا تسمح بالتعديل.'); return; }
    setState(() => _saving = true);
    try {
      await action();
      _message(success);
      await _load();
    } catch (error) {
      _message('تعذر الحفظ: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _simpleDialog({
    required String title,
    required List<Widget> fields,
    required Future<void> Function() save,
  }) async {
    _code.clear(); _name.clear(); _number.clear(); _label.clear();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 440, child: Form(
          key: _formKey,
          child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: fields,
          )),
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () {
            if (_formKey.currentState?.validate() ?? false) Navigator.pop(ctx, true);
          }, child: const Text('حفظ')),
        ],
      ),
    );
    if (accepted == true) await _runSave(save, 'تم الحفظ بنجاح.');
  }

  Widget _textField(TextEditingController controller, String label, {TextInputType? keyboard, bool required = true}) =>
      Padding(padding: const EdgeInsets.only(bottom: 10), child: TextFormField(
        controller: controller, keyboardType: keyboard,
        decoration: InputDecoration(labelText: label, hintText: assetFlowFieldHint(label), border: const OutlineInputBorder()),
        validator: (v) => required && (v?.trim().isEmpty ?? true) ? 'هذا الحقل مطلوب.' : null,
      ));

  Future<void> _addBuilding() => _simpleDialog(
    title: 'إضافة مبنى',
    fields: [_textField(_code, 'رمز المبنى'), _textField(_name, 'اسم المبنى')],
    save: () async {
      await _service.createBuilding(code: _code.text, name: _name.text,
        actorId: widget.user.id, username: widget.user.username);
    },
  );

  Future<void> _addFloor() async {
    if (_buildings.isEmpty) { _message('أضف مبنى أولاً.'); return; }
    await _simpleDialog(
      title: 'إضافة طابق',
      fields: [
        DropdownButtonFormField<String>(
          initialValue: _buildingId,
          decoration: InputDecoration(labelText: 'المبنى', hintText: assetFlowFieldHint('المبنى'), border: OutlineInputBorder()),
          items: _buildings.map((x) => DropdownMenuItem(value: x['id'].toString(), child: Text(x['name'].toString()))).toList(),
          onChanged: (v) => _buildingId = v,
        ),
        const SizedBox(height: 10),
        _textField(_number, 'رقم الطابق'),
        _textField(_label, 'اسم الطابق (اختياري)', required: false),
      ],
      save: () async {
        await _service.createFloor(buildingId: _buildingId!, floorNumber: _number.text,
          name: _label.text, actorId: widget.user.id, username: widget.user.username);
      },
    );
  }

  Future<void> _addRoom() async {
    if (_floors.isEmpty) { _message('أضف طابقاً للمبنى أولاً.'); return; }
    await _simpleDialog(
      title: 'إضافة غرفة',
      fields: [
        DropdownButtonFormField<String>(
          initialValue: _floorId,
          decoration: InputDecoration(labelText: 'الطابق', hintText: assetFlowFieldHint('الطابق'), border: OutlineInputBorder()),
          items: _floors.map((x) => DropdownMenuItem(value: x['id'].toString(), child: Text(x['floor_number'].toString()))).toList(),
          onChanged: (v) => _floorId = v,
        ),
        const SizedBox(height: 10),
        _textField(_number, 'رقم الغرفة'),
        _textField(_label, 'اسم الغرفة أو المكتب (اختياري)', required: false),
      ],
      save: () async {
        await _service.createRoom(floorId: _floorId!, roomNumber: _number.text,
          name: _label.text, actorId: widget.user.id, username: widget.user.username);
      },
    );
  }

  Future<void> _addOutlet() async {
    if (_rooms.isEmpty) { _message('أضف غرفة أولاً.'); return; }
    await _simpleDialog(
      title: 'إضافة نقطة شبكة',
      fields: [
        DropdownButtonFormField<String>(
          initialValue: _roomId,
          decoration: InputDecoration(labelText: 'الغرفة', hintText: assetFlowFieldHint('الغرفة'), border: OutlineInputBorder()),
          items: _rooms.map((x) => DropdownMenuItem(value: x['id'].toString(), child: Text('${x['room_number']} — ${x['name'] ?? ''}'))).toList(),
          onChanged: (v) => _roomId = v,
        ),
        const SizedBox(height: 10),
        _textField(_number, 'رقم نقطة الشبكة'),
        _textField(_label, 'الوصف أو المكتب (اختياري)', required: false),
      ],
      save: () async {
        await _service.createOutlet(roomId: _roomId!, outletNumber: _number.text,
          label: _label.text, actorId: widget.user.id, username: widget.user.username);
      },
    );
  }

  Future<void> _addJack() async {
    final uniqueOutlets = <String, Map<String, Object?>>{};
    for (final row in _outlets) {
      uniqueOutlets[row['outlet_id'].toString()] = row;
    }
    if (uniqueOutlets.isEmpty) { _message('أضف نقطة شبكة أولاً.'); return; }
    String selectedUsage = 'lan';
    String selectedOutlet = uniqueOutlets.keys.first;
    final number = TextEditingController(text: '1');
    final network = TextEditingController();
    final usageInput = TextEditingController(text:_usageLabels[selectedUsage]!);
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialog) => AlertDialog(
        title: const Text('إضافة منفذ RJ45 إلى نقطة الشبكة'),
        content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: selectedOutlet,
            decoration: InputDecoration(labelText: 'نقطة الشبكة', hintText: assetFlowFieldHint('نقطة الشبكة'), border: OutlineInputBorder()),
            items: uniqueOutlets.entries.map((e) => DropdownMenuItem(
              value: e.key, child: Text('${e.value['building_code']} / ${e.value['room_number']} / ${e.value['outlet_number']}'),
            )).toList(),
            onChanged: (v) => setDialog(() => selectedOutlet = v!),
          ),
          const SizedBox(height: 10),
          TextField(controller: number, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: 'رقم منفذ RJ45', hintText: assetFlowFieldHint('رقم منفذ RJ45'), border: OutlineInputBorder())),
          const SizedBox(height: 10),
          _usageInput(
            controller:usageInput,
            onChanged:(value)=>setDialog(()=>selectedUsage=_usageCodeFromInput(value)),
          ),
          const SizedBox(height: 10),
          TextField(controller: network, decoration: InputDecoration(labelText: 'اسم الشبكة أو VLAN (اختياري)', hintText: assetFlowFieldHint('اسم الشبكة أو VLAN (اختياري)'), border: OutlineInputBorder())),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ المنفذ')),
        ],
      ),
    ));
    if (accepted == true) {
      await _runSave(() async {
        await _service.createJack(outletId: selectedOutlet,
          jackNumber: int.parse(number.text.trim()), usageType: selectedUsage,
          networkName: network.text, actorId: widget.user.id, username: widget.user.username);
        await _rememberCustomUsage(usageInput.text);
      }, 'تمت إضافة منفذ RJ45.');
    }
    number.dispose(); network.dispose(); usageInput.dispose();
  }

  List<Map<String, Object?>> _endpointRows(
    String type, {
    String? connectionType,
  }) {
    switch (type) {
      case 'device':
        if (connectionType != null &&
            networkConnectionRequiresHubDevice(connectionType, type)) {
          return _devices
              .where((row) => isNetworkHubDeviceCategory(row['category']))
              .toList();
        }
        return _devices;
      case 'outlet_jack':
      case 'outlet_back':
        final unique = <String, Map<String, Object?>>{};
        for (final row in _outlets) {
          if (row['jack_id'] != null) unique[row['jack_id'].toString()] = row;
        }
        return unique.entries.map((e) => {...e.value, 'id': e.key}).toList();
      case 'switch_port': return _switchPorts;
      case 'patch_panel_port': return _panelPorts;
      default: return [];
    }
  }

  String _endpointLabel(String type, Map<String, Object?> row) {
    switch (type) {
      case 'device': return '${row['name']} — ${row['asset_number'] ?? ''}';
      case 'switch_port': return '${row['switch_number']} / منفذ ${row['port_number']}';
      case 'patch_panel_port': return '${row['panel_code']} / منفذ ${row['port_number']}';
      case 'outlet_jack':
        return 'واجهة المقبس — ${row['building_code']} / غرفة ${row['room_number']} / ${row['outlet_number']} / RJ45 ${row['jack_number']}';
      case 'outlet_back':
        return 'الجهة الخلفية — ${row['building_code']} / غرفة ${row['room_number']} / ${row['outlet_number']} / RJ45 ${row['jack_number']}';
      default: return '${row['building_code']} / غرفة ${row['room_number']} / ${row['outlet_number']} / RJ45 ${row['jack_number']}';
    }
  }

  Future<void> _addCable() async {
    if (_devices.isEmpty && _outlets.isEmpty && _switchPorts.isEmpty) {
      _message('سجّل طرفاً واحداً على الأقل من أطراف الشبكة قبل توثيق الكابلات.');
      return;
    }
    _cableNumber.clear(); _length.clear(); _endpointAPort.clear(); _endpointBPort.clear();
    _cableType.text = 'Cat6';
    String connection = 'computer_to_outlet';
    String aType = 'device', bType = 'outlet_jack';
    String? aId, bId;
    String usage = 'lan', lengthKind = 'estimated';
    final usageInput=TextEditingController(text:_usageLabels[usage]!);
    bool issueFromStock = false;
    String? selectedStockItemId = _stockItems.isEmpty ? null : _stockItems.first['id']?.toString();
    String? selectedWarehouseId = _warehouses.isEmpty ? null : _warehouses.first['id']?.toString();
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialog) {
        final endpointDefaults = endpointTypesForNetworkConnection(connection);
        final aRows = _endpointRows(aType, connectionType: connection);
        final bRows = _endpointRows(bType, connectionType: connection);
        if (aId != null && !aRows.any((x) => x['id'] == aId)) aId = null;
        if (bId != null && !bRows.any((x) => x['id'] == bId)) bId = null;
        final endpointsReady = aId != null &&
            bId != null &&
            (aType != 'device' || _endpointAPort.text.trim().isNotEmpty) &&
            (bType != 'device' || _endpointBPort.text.trim().isNotEmpty);
        Widget endpointSelector(String type, List<Map<String, Object?>> rows, String? value, ValueChanged<String?> changed) =>
          DropdownButtonFormField<String>(
            isExpanded: true, initialValue: value,
            decoration: InputDecoration(labelText: _endpointLabels[type], hintText: assetFlowFieldHint(_endpointLabels[type]), border: const OutlineInputBorder()),
            items: rows.map((x) => DropdownMenuItem(value: x['id'].toString(), child: Text(_endpointLabel(type, x), overflow: TextOverflow.ellipsis))).toList(),
            onChanged: changed,
          );
        return AlertDialog(
          title: const Text('تسجيل كابل أو وصلة شبكة'),
          content: SizedBox(width: 540, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: _cableNumber, decoration: InputDecoration(labelText: 'رقم الكابل CAB-...', hintText: assetFlowFieldHint('رقم الكابل CAB-...'), border: OutlineInputBorder())),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: connection,
              decoration: InputDecoration(labelText: 'نوع التوصيل', hintText: assetFlowFieldHint('نوع التوصيل'), border: OutlineInputBorder()),
              items: _connectionLabels.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
              onChanged: (v) => setDialog(() {
                connection = v!;
                final defaults = endpointTypesForNetworkConnection(connection);
                if (defaults != null) {
                  aType = defaults[0];
                  bType = defaults[1];
                }
                aId = null;
                bId = null;
                _endpointAPort.clear();
                _endpointBPort.clear();
              }),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: DropdownButtonFormField<String>(
                initialValue: aType,
                decoration: InputDecoration(
                  labelText: 'نوع الطرف الأول',
                  hintText: assetFlowFieldHint('نوع الطرف الأول'),
                  helperText: endpointDefaults == null ? 'تحديد يدوي' : 'يُحدد تلقائياً حسب نوع التوصيل',
                ),
                items: _directCableEndpointLabels.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))).toList(),
                onChanged: endpointDefaults == null ? (v) => setDialog(() {
                  aType = v!;
                  aId = null;
                  _endpointAPort.clear();
                }) : null,
              )),
              const SizedBox(width: 8),
              Expanded(child: DropdownButtonFormField<String>(
                initialValue: bType,
                decoration: InputDecoration(
                  labelText: 'نوع الطرف الثاني',
                  hintText: assetFlowFieldHint('نوع الطرف الثاني'),
                  helperText: endpointDefaults == null ? 'تحديد يدوي' : 'يُحدد تلقائياً حسب نوع التوصيل',
                ),
                items: _directCableEndpointLabels.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))).toList(),
                onChanged: endpointDefaults == null ? (v) => setDialog(() {
                  bType = v!;
                  bId = null;
                  _endpointBPort.clear();
                }) : null,
              )),
            ]),
            const SizedBox(height: 10),
            endpointSelector(aType, aRows, aId, (v) => setDialog(() => aId = v)),
            const SizedBox(height: 10),
            endpointSelector(bType, bRows, bId, (v) => setDialog(() => bId = v)),
            if (aType == 'device') Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextField(
                controller: _endpointAPort,
                onChanged: (_) => setDialog(() {}),
                decoration: InputDecoration(
                  labelText: 'منفذ الطرف الأول (مثل NIC1 أو LAN1)',
                  hintText: assetFlowFieldHint('منفذ الطرف الأول (مثل NIC1 أو LAN1)'),
                ),
              ),
            ),
            if (bType == 'device') Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextField(
                controller: _endpointBPort,
                onChanged: (_) => setDialog(() {}),
                decoration: InputDecoration(
                  labelText: 'منفذ الطرف الثاني (مثل NIC1 أو LAN1)',
                  hintText: assetFlowFieldHint('منفذ الطرف الثاني (مثل NIC1 أو LAN1)'),
                ),
              ),
            ),
            if ((networkConnectionRequiresHubDevice(connection, aType) && aRows.isEmpty) ||
                (networkConnectionRequiresHubDevice(connection, bType) && bRows.isEmpty))
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    'لا يوجد جهاز مصنف Hub. أضف جهازاً من نوع Hub في سجل الأصول أولاً.',
                    style: TextStyle(color: Colors.deepOrange),
                  ),
                ),
              ),
            const SizedBox(height: 10),
            CatalogAutocompleteField(controller:_cableType,catalogKey:'cable_types',suggestions:AssetFlowFieldOptions.cableTypes,decoration:InputDecoration(labelText:'نوع الكابل (Cat5e / Cat6 / Fiber...)',hintText:assetFlowFieldHint('نوع الكابل (Cat5e / Cat6 / Fiber...)'),border:const OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: _length, keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: 'الطول بالمتر', hintText: assetFlowFieldHint('الطول بالمتر'), border: OutlineInputBorder())),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: lengthKind, decoration: InputDecoration(labelText: 'مصدر الطول', hintText: assetFlowFieldHint('مصدر الطول')),
              items: const [DropdownMenuItem(value: 'actual', child: Text('طول فعلي')), DropdownMenuItem(value: 'estimated', child: Text('طول تقديري'))],
              onChanged: (v) => setDialog(() => lengthKind = v!),
            ),
            const SizedBox(height: 10),
            _usageInput(
              controller:usageInput,
              onChanged:(value)=>setDialog(()=>usage=_usageCodeFromInput(value)),
            ),
            const Divider(height: 24),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: issueFromStock,
              title: const Text('صرف طول الكابل من المستودع'),
              subtitle: const Text('يتطلب طولاً فعلياً وصنفاً وحدته متر؛ يسجل الصرف في دفتر حركات المخزون.'),
              onChanged: _stockItems.isEmpty || _warehouses.isEmpty || lengthKind != 'actual'
                  ? null : (v) => setDialog(() => issueFromStock = v ?? false),
            ),
            if (issueFromStock) ...[
              DropdownButtonFormField<String>(
                isExpanded: true, initialValue: selectedStockItemId,
                decoration: InputDecoration(labelText: 'صنف الكابل بالمتر', hintText: assetFlowFieldHint('صنف الكابل بالمتر'), border: OutlineInputBorder()),
                items: _stockItems.map((x) => DropdownMenuItem(value: x['id'].toString(), child: Text('${x['name']} — ${x['item_code']}'))).toList(),
                onChanged: (v) => setDialog(() => selectedStockItemId = v),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                isExpanded: true, initialValue: selectedWarehouseId,
                decoration: InputDecoration(labelText: 'المستودع المصدر', hintText: assetFlowFieldHint('المستودع المصدر'), border: OutlineInputBorder()),
                items: _warehouses.map((x) => DropdownMenuItem(value: x['id'].toString(), child: Text(x['name'].toString()))).toList(),
                onChanged: (v) => setDialog(() => selectedWarehouseId = v),
              ),
            ],
          ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(
              onPressed: endpointsReady ? () => Navigator.pop(ctx, true) : null,
              child: const Text('حفظ الكابل'),
            ),
          ],
        );
      },
    ));
    if (accepted == true) {
      await _runSave(() async {
        final amount = double.parse(_length.text.trim().replaceAll(',', '.'));
        final central = widget.centralApi;
        if (central != null) {
          await central.createNetworkCable({
            'id': DateTime.now().microsecondsSinceEpoch.toString(),
            'cableNumber': _cableNumber.text.trim(),
            'connectionType': connection,
            'endpointAType': aType,
            'endpointAId': aId!,
            'endpointAPort': aType == 'device' ? _endpointAPort.text.trim() : null,
            'endpointBType': bType,
            'endpointBId': bId!,
            'endpointBPort': bType == 'device' ? _endpointBPort.text.trim() : null,
            'cableType': _cableType.text.trim(),
            'lengthMeters': amount,
            'lengthKind': lengthKind,
            'usageType': usage,
            'status': 'installed',
            'stockItemId': issueFromStock ? selectedStockItemId : null,
            'stockWarehouseId': issueFromStock ? selectedWarehouseId : null,
            'notes': null,
          });
        } else {
          await _service.createCable(
            cableNumber: _cableNumber.text,
            connectionType: connection,
            endpointAType: aType, endpointAId: aId!,
            endpointAPort: aType == 'device' ? _endpointAPort.text : null,
            endpointBType: bType, endpointBId: bId!,
            endpointBPort: bType == 'device' ? _endpointBPort.text : null,
            cableType: _cableType.text,
            lengthMeters: amount,
            lengthKind: lengthKind, usageType: usage,
            stockItemId: issueFromStock ? selectedStockItemId : null,
            stockWarehouseId: issueFromStock ? selectedWarehouseId : null,
            actorId: widget.user.id, username: widget.user.username,
          );
        }
        await _fieldCatalog.remember('cable_types',_cableType.text);
        await _rememberCustomUsage(usageInput.text);
      }, 'تم تسجيل الكابل وحفظ أطرافه وطوله.');
    }
    usageInput.dispose();
  }

  Future<void> _changeCableStatus(Map<String, Object?> cable, String status) async {
    final reason = TextEditingController();
    final label = switch (status) {
      'faulty' => 'تسجيل عطل',
      'disconnected' => 'تسجيل فصل فعلي',
      'removed' => 'إزالة من الخدمة',
      'spare' => 'تحويل إلى احتياطي',
      _ => 'تغيير الحالة',
    };
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(label),
      content: TextField(controller: reason, decoration: InputDecoration(labelText: 'السبب أو الملاحظات', hintText: assetFlowFieldHint('السبب أو الملاحظات'))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد')),
      ],
    ));
    if (accepted == true) {
      await _runSave(() async {
        final central = widget.centralApi;
        if (central != null) {
          if (status == 'removed') {
            await central.removeNetworkCable(
              cable['id'].toString(),
              reason: reason.text.trim().isEmpty ? 'إزالة الكابل من الخدمة' : reason.text.trim(),
              recoverStock: true,
            );
          } else {
            await central.updateNetworkCable(cable['id'].toString(), {
              'status': status,
              'notes': reason.text.trim(),
            });
          }
        } else {
          await _service.updateCableStatus(
            cableId: cable['id'].toString(), status: status, reason: reason.text,
            actorId: widget.user.id, username: widget.user.username,
          );
        }
      }, 'تم تحديث حالة الكابل وحفظ الحركة التاريخية.');
    }
    reason.dispose();
  }

  Future<void> _addRouteSegment(String routeId, int nextSequence) async {
    final number = TextEditingController(text: 'CAB-SEG-${DateTime.now().millisecondsSinceEpoch}');
    final length = TextEditingController();
    final cableType = TextEditingController(text: 'Cat6');
    final fromDevicePort = TextEditingController(text: 'LAN1');
    final toDevicePort = TextEditingController(text: 'LAN1');
    String fromType = 'outlet_back', toType = 'patch_panel_port';
    String? fromId, toId;
    String? fromSide, toSide;
    String? selectedStockItemId = _stockItems.isEmpty ? null : _stockItems.first['id']?.toString();
    String? selectedWarehouseId = _warehouses.isEmpty ? null : _warehouses.first['id']?.toString();
    bool issueFromStock = false;
    String lengthKind = 'actual';
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialog) {
        final fromRows = _endpointRows(fromType), toRows = _endpointRows(toType);
        if (!fromRows.any((x) => x['id']?.toString() == fromId)) fromId = fromRows.isEmpty ? null : fromRows.first['id'].toString();
        if (!toRows.any((x) => x['id']?.toString() == toId)) toId = toRows.isEmpty ? null : toRows.first['id'].toString();
        Widget endpoint(String type, List<Map<String,Object?>> rows, String? value, ValueChanged<String?> onChanged) =>
          DropdownButtonFormField<String>(isExpanded: true, initialValue: value,
            decoration: InputDecoration(labelText: _endpointLabels[type], hintText: assetFlowFieldHint(_endpointLabels[type])),
            items: rows.map((row) => DropdownMenuItem(value: row['id'].toString(), child: Text(_endpointLabel(type,row), overflow: TextOverflow.ellipsis))).toList(),
            onChanged: onChanged);
        return AlertDialog(
          title: Text('إضافة المقطع رقم $nextSequence'),
          content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: number, decoration: InputDecoration(labelText: 'رقم الكابل / المقطع', hintText: assetFlowFieldHint('رقم الكابل / المقطع'))),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: DropdownButtonFormField<String>(initialValue: fromType, decoration: InputDecoration(labelText: 'من', hintText: assetFlowFieldHint('من')),
                items: _endpointLabels.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value))).toList(),
                onChanged:(v)=>setDialog(()=>fromType=v??fromType))),
              const SizedBox(width: 8),
              Expanded(child: DropdownButtonFormField<String>(initialValue: toType, decoration: InputDecoration(labelText: 'إلى', hintText: assetFlowFieldHint('إلى')),
                items: _endpointLabels.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value))).toList(),
                onChanged:(v)=>setDialog(()=>toType=v??toType))),
            ]),
            const SizedBox(height: 8),
            endpoint(fromType,fromRows,fromId,(v)=>setDialog(()=>fromId=v)),
            if (fromType == 'device') TextField(controller: fromDevicePort, decoration: InputDecoration(labelText: 'منفذ الجهاز (مثلاً LAN1 أو NIC1)', hintText: assetFlowFieldHint('منفذ الجهاز (مثلاً LAN1 أو NIC1)'))),
            if (fromType == 'patch_panel_port') DropdownButtonFormField<String>(initialValue: fromSide,
              decoration: InputDecoration(labelText: 'جهة منفذ Patch Panel (من)', hintText: assetFlowFieldHint('جهة منفذ Patch Panel (من)')),
              items: const [DropdownMenuItem(value:'rear',child:Text('الخلفية — الكابل القادم من الغرفة')),DropdownMenuItem(value:'front',child:Text('الأمامية — Patch Cord'))],
              onChanged:(v)=>setDialog(()=>fromSide=v)),
            const SizedBox(height: 8),
            endpoint(toType,toRows,toId,(v)=>setDialog(()=>toId=v)),
            if (toType == 'device') TextField(controller: toDevicePort, decoration: InputDecoration(labelText: 'منفذ الجهاز (مثلاً LAN1 أو NIC1)', hintText: assetFlowFieldHint('منفذ الجهاز (مثلاً LAN1 أو NIC1)'))),
            if (toType == 'patch_panel_port') DropdownButtonFormField<String>(initialValue: toSide,
              decoration: InputDecoration(labelText: 'جهة منفذ Patch Panel (إلى)', hintText: assetFlowFieldHint('جهة منفذ Patch Panel (إلى)')),
              items: const [DropdownMenuItem(value:'rear',child:Text('الخلفية — الكابل القادم من الغرفة')),DropdownMenuItem(value:'front',child:Text('الأمامية — Patch Cord'))],
              onChanged:(v)=>setDialog(()=>toSide=v)),
            const SizedBox(height: 8),
            CatalogAutocompleteField(controller:cableType,catalogKey:'cable_types',suggestions:AssetFlowFieldOptions.cableTypes,decoration:InputDecoration(labelText:'نوع الكابل',hintText:assetFlowFieldHint('نوع الكابل'))),
            TextField(controller: length, keyboardType: const TextInputType.numberWithOptions(decimal:true), decoration: InputDecoration(labelText: 'الطول بالمتر', hintText: assetFlowFieldHint('الطول بالمتر'))),
            DropdownButtonFormField<String>(initialValue:lengthKind, decoration: InputDecoration(labelText: 'نوع القياس', hintText: assetFlowFieldHint('نوع القياس')),
              items: const [DropdownMenuItem(value:'actual',child:Text('طول فعلي مقاس')),DropdownMenuItem(value:'estimated',child:Text('طول تقديري'))],
              onChanged:(v)=>setDialog(() { lengthKind=v??lengthKind; if(lengthKind!='actual') issueFromStock=false; })),
            const Divider(height:20),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: issueFromStock,
              title: const Text('صرف هذا المقطع من المستودع'),
              subtitle: const Text('يخصم طول هذا المقطع فقط من رصيد الكابل بالمتر.'),
              onChanged: lengthKind!='actual' || _stockItems.isEmpty || _warehouses.isEmpty ? null : (v)=>setDialog(()=>issueFromStock=v??false)),
            if(issueFromStock) ...[
              DropdownButtonFormField<String>(isExpanded:true, initialValue:selectedStockItemId,
                decoration: InputDecoration(labelText: 'صنف الكابل بالمتر', hintText: assetFlowFieldHint('صنف الكابل بالمتر')),
                items:_stockItems.map((x)=>DropdownMenuItem(value:x['id'].toString(),child:Text('${x['name']} — ${x['item_code']}'))).toList(),
                onChanged:(v)=>setDialog(()=>selectedStockItemId=v)),
              DropdownButtonFormField<String>(isExpanded:true, initialValue:selectedWarehouseId,
                decoration: InputDecoration(labelText: 'المستودع المصدر', hintText: assetFlowFieldHint('المستودع المصدر')),
                items:_warehouses.map((x)=>DropdownMenuItem(value:x['id'].toString(),child:Text(x['name'].toString()))).toList(),
                onChanged:(v)=>setDialog(()=>selectedWarehouseId=v)),
            ],
          ]))),
          actions: [
            TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
            FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حفظ المقطع')),
          ],
        );
      }));
    if (accepted == true) {
      await _runSave(() async {
        if (fromId == null || toId == null) throw StateError('اختر طرفي المقطع أولاً.');
        final measuredLength = double.parse(length.text.replaceAll(',', '.'));
        final cableNumber = number.text.trim();
        final fromPort = fromType == 'patch_panel_port' ? fromSide : (fromType == 'device' ? fromDevicePort.text.trim() : null);
        final toPort = toType == 'patch_panel_port' ? toSide : (toType == 'device' ? toDevicePort.text.trim() : null);
        final stockItem = issueFromStock ? selectedStockItemId : null;
        final stockWarehouse = issueFromStock ? selectedWarehouseId : null;
        final central = widget.centralApi;
        if (central != null) {
          await central.createRouteSegment(routeId, {
            'id': DateTime.now().microsecondsSinceEpoch.toString(),
            'sequenceNumber': nextSequence,
            'cableNumber': cableNumber,
            'fromType': fromType,
            'fromId': fromId!,
            'fromPort': fromPort,
            'toType': toType,
            'toId': toId!,
            'toPort': toPort,
            'cableType': cableType.text.trim(),
            'lengthMeters': measuredLength,
            'lengthKind': lengthKind,
            'status': 'installed',
            'stockItemId': stockItem,
            'stockWarehouseId': stockWarehouse,
          });
        } else {
          await _service.addCableRouteSegment(routeId: routeId, sequenceNumber: nextSequence,
            cableNumber: cableNumber, fromType: fromType, fromId: fromId!, fromPort: fromPort,
            toType: toType, toId: toId!, toPort: toPort,
            cableType: cableType.text, lengthMeters: measuredLength, lengthKind: lengthKind,
            stockItemId: stockItem, stockWarehouseId: stockWarehouse,
            actorId: widget.user.id, username: widget.user.username);
        }
        await _fieldCatalog.remember('cable_types',cableType.text);
      }, 'تم حفظ مقطع المسار.');
    }
    number.dispose(); length.dispose(); cableType.dispose(); fromDevicePort.dispose(); toDevicePort.dispose();
  }

  Future<void> _showRouteSegmentHistory(Map<String, Object?> segment) async {
    if (widget.centralApi != null) {
      await AssetFlowSyncService().synchronize(widget.centralApi!);
    }
    final rows = await _service.cableRouteSegmentHistory(segmentId: segment['id'].toString(), actorId: widget.user.id, username: widget.user.username);
    if (!mounted) return;
    String value(Object? raw, String key) {
      if (raw == null || raw.toString().isEmpty) return '—';
      try { final decoded = jsonDecode(raw.toString()); if (decoded is Map) return decoded[key]?.toString() ?? '—'; } catch (_) {}
      return '—';
    }
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text('سجل المقطع ${segment['cable_number']}'),
      content: SizedBox(width: 560, height: 420, child: rows.isEmpty
        ? const Center(child: Text('لا توجد تغييرات مسجلة لهذا المقطع.'))
        : ListView.separated(itemCount: rows.length, separatorBuilder: (_, __) => const Divider(),
          itemBuilder: (ctx, index) {
            final row = rows[index]; final action = row['action']?.toString() ?? 'تغيير';
            return ListTile(leading: const Icon(Icons.history), title: Text(action == 'remove' ? 'إزالة المقطع' : action),
              subtitle: Text('التاريخ: ${row['created_at'] ?? '—'}\\nالسبب: ${row['reason'] ?? '—'}\\nالطول السابق: ${value(row['old_data_json'], 'length_m')} م — الحالة السابقة: ${value(row['old_data_json'], 'status')}\\nالطول الجديد: ${value(row['new_data_json'], 'length_m')} م — الحالة الجديدة: ${value(row['new_data_json'], 'status')}\\nحركة الاسترجاع: ${row['stock_movement_number'] ?? 'لا توجد'}\\nالمنفذ: ${row['actor_username'] ?? '—'}'), isThreeLine: true);
          })),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
    ));
  }
  Future<void> _manageRoute(Map<String,Object?> route) async {
    var segments = await _service.cableRouteSegments(routeId: route['id'].toString(),
      actorId: widget.user.id, username: widget.user.username);
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx,setDialog) => AlertDialog(
      title: Text('مقاطع المسار ${route['route_code']}'),
      content: SizedBox(width: 560,height: 420,child: segments.isEmpty
        ? const Center(child: Text('لم تتم إضافة مقاطع لهذا المسار بعد.'))
        : ListView(children: segments.map((s)=>ListTile(
            leading: CircleAvatar(child: Text('${s['sequence_number']}')),
            title: Text('${s['cable_number']} — ${s['cable_type']}'),
            subtitle: Text('${s['from_label']} → ${s['to_label']} | ${s['length_m']} م (${s['length_kind']=='actual'?'فعلي':'تقديري'}) | ${s['status']}${s['stock_movement_number'] == null ? '' : '\\nصرف: ${s['stock_item_name']} من ${s['stock_warehouse_name']} — ${s['stock_movement_number']}'}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: 'عرض سجل التعديلات والإزالة', icon: const Icon(Icons.history), onPressed: () => _showRouteSegmentHistory(s)),
              if (_canWrite && s['status'] != 'removed') IconButton(
                tooltip: 'إزالة المقطع وتسجيل المسترجع', icon: const Icon(Icons.link_off),
                onPressed: () async {
                  await _removeRouteSegment(s);
                  segments = await _service.cableRouteSegments(routeId: route['id'].toString(), actorId: widget.user.id, username: widget.user.username);
                  if (mounted) setDialog(() {});
                },
              ) else if (s['status'] == 'removed') const Icon(Icons.check_circle_outline, color: Colors.grey),
            ]),
          )).toList())),
      actions: [
        if (_canWrite) FilledButton.icon(onPressed: () async {
          await _addRouteSegment(route['id'].toString(), segments.length+1);
          segments = await _service.cableRouteSegments(routeId: route['id'].toString(),
            actorId: widget.user.id, username: widget.user.username);
          if (mounted) setDialog(() {});
        }, icon: const Icon(Icons.add_link), label: const Text('إضافة مقطع')),
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق')),
      ],
    )));
  }

  Future<void> _removeRouteSegment(Map<String,Object?> segment) async {
    final reason = TextEditingController();
    final recovered = TextEditingController(text: '0');
    final preferredItemId = segment['stock_item_id']?.toString();
    String? itemId = preferredItemId != null && _stockItems.any((x) => x['id']?.toString() == preferredItemId)
        ? preferredItemId : (_stockItems.isEmpty ? null : _stockItems.first['id']?.toString());
    String? warehouseId = _warehouses.isEmpty ? null : _warehouses.first['id']?.toString();
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialog) => AlertDialog(
        title: Text('إزالة المقطع ${segment['cable_number']}'),
        content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('سيُحرر طرفا المقطع وتُحفظ الإزالة في سجل التدقيق. لا يُعاد أي رصيد تلقائياً.'),
          TextField(controller: reason, decoration: InputDecoration(labelText: 'سبب الإزالة', hintText: assetFlowFieldHint('سبب الإزالة'))),
          TextField(controller: recovered, keyboardType: const TextInputType.numberWithOptions(decimal:true), decoration: InputDecoration(labelText: 'الطول المسترجع فعلياً بالمتر (حد أقصى ${segment['length_m']} م)', hintText: assetFlowFieldHint('الطول المسترجع فعلياً بالمتر (حد أقصى ${segment['length_m']} م)'))),
          DropdownButtonFormField<String>(isExpanded:true, initialValue:itemId, decoration: InputDecoration(labelText: 'صنف الكابل المسترجع', hintText: assetFlowFieldHint('صنف الكابل المسترجع')),
            items:_stockItems.map((x)=>DropdownMenuItem(value:x['id'].toString(), child:Text('${x['name']} — ${x['unit']}'))).toList(), onChanged:(v)=>setDialog(()=>itemId=v)),
          DropdownButtonFormField<String>(isExpanded:true, initialValue:warehouseId, decoration: InputDecoration(labelText: 'مستودع استلام الكابل المسترجع', hintText: assetFlowFieldHint('مستودع استلام الكابل المسترجع')),
            items:_warehouses.map((x)=>DropdownMenuItem(value:x['id'].toString(), child:Text(x['name'].toString()))).toList(), onChanged:(v)=>setDialog(()=>warehouseId=v)),
        ]))),
        actions: [TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
          FilledButton.icon(onPressed:()=>Navigator.pop(ctx,true),icon:const Icon(Icons.link_off),label:const Text('تأكيد الإزالة'))],
      ),
    ));
    if (accepted == true) {
      final quantity = double.tryParse(recovered.text.trim().replaceAll(',', '.'));
      if (quantity == null) _message('أدخل طولاً مسترجعاً صحيحاً.');
      else await _runSave(() async {
        final central = widget.centralApi;
        if (central != null) {
          await central.removeRouteSegment(
            segment['id'].toString(),
            reason: reason.text.trim(),
            recoveredLengthMeters: quantity,
            recoveredStockItemId: itemId,
            recoveryWarehouseId: warehouseId,
          );
        } else {
          await _service.removeCableRouteSegment(
            segmentId:segment['id'].toString(), reason:reason.text,
            recoveredLengthMeters:quantity, recoveredStockItemId:quantity > 0 ? itemId : null,
            recoveryWarehouseId:quantity > 0 ? warehouseId : null,
            actorId:widget.user.id, username:widget.user.username,
          );
        }
      }, 'تمت إزالة المقطع وتوثيق حركة الاسترجاع إن وُجدت.');
    }
    reason.dispose(); recovered.dispose();
  }

  Future<void> _addRoute() async {
    final code = TextEditingController(), name = TextEditingController(), description = TextEditingController();
    String usage = 'lan';
    final usageInput=TextEditingController(text:_usageLabels[usage]!);
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
      title: const Text('إنشاء مسار تمديد شبكي'),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: code, decoration: InputDecoration(labelText: 'رقم المسار', hintText: assetFlowFieldHint('رقم المسار'))),
        TextField(controller: name, decoration: InputDecoration(labelText: 'اسم المسار', hintText: assetFlowFieldHint('اسم المسار'))),
        TextField(controller: description, decoration: InputDecoration(labelText: 'الوصف / من أين إلى أين', hintText: assetFlowFieldHint('الوصف / من أين إلى أين'))),
        _usageInput(
          controller:usageInput,
          onChanged:(value)=>setDialog(()=>usage=_usageCodeFromInput(value)),
        ),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إنشاء')),
      ],
    )));
    if (accepted == true) {
      await _runSave(() async {
        await _service.createCableRoute(code: code.text, name: name.text,
          description: description.text, usageType: usage,
          actorId: widget.user.id, username: widget.user.username);
        await _rememberCustomUsage(usageInput.text);
      }, 'تم إنشاء المسار. أضف مقاطعه بالترتيب من واجهة إدارة المسارات.');
    }
    for (final x in [code,name,description,usageInput]) { x.dispose(); }
  }

  Future<void> _addRackAndPanel() async {
    final rackCode = TextEditingController(), rackName = TextEditingController();
    final panelCode = TextEditingController(), panelName = TextEditingController();
    final units = TextEditingController(text: '42'), ports = TextEditingController(text: '24');
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('إضافة Rack وPatch Panel'),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: rackCode, decoration: InputDecoration(labelText: 'رمز الراك', hintText: assetFlowFieldHint('رمز الراك'))),
        TextField(controller: rackName, decoration: InputDecoration(labelText: 'اسم الراك / موقعه', hintText: assetFlowFieldHint('اسم الراك / موقعه'))),
        TextField(controller: units, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'سعة الراك بوحدات U', hintText: assetFlowFieldHint('سعة الراك بوحدات U'))),
        const Divider(height: 24),
        TextField(controller: panelCode, decoration: InputDecoration(labelText: 'رمز Patch Panel', hintText: assetFlowFieldHint('رمز Patch Panel'))),
        TextField(controller: panelName, decoration: InputDecoration(labelText: 'اسم لوحة التوزيع', hintText: assetFlowFieldHint('اسم لوحة التوزيع'))),
        TextField(controller: ports, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'عدد المنافذ', hintText: assetFlowFieldHint('عدد المنافذ'))),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
      ],
    ));
    if (accepted == true) {
      await _runSave(() async {
        final rackId = await _service.createRack(code: rackCode.text, name: rackName.text,
          buildingId: _buildingId, roomId: _roomId, rackUnits: int.parse(units.text),
          actorId: widget.user.id, username: widget.user.username);
        await _service.createPatchPanel(code: panelCode.text, name: panelName.text,
          rackId: rackId, portsCount: int.parse(ports.text),
          actorId: widget.user.id, username: widget.user.username);
      }, 'تم إنشاء الراك ولوحة التوزيع ومنافذها.');
    }
    for (final c in [rackCode,rackName,panelCode,panelName,units,ports]) { c.dispose(); }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final uniqueOutlets = <String, Map<String, Object?>>{};
    for (final row in _outlets) {
      if (row['outlet_id'] != null) uniqueOutlets[row['outlet_id'].toString()] = row;
    }
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('نقاط الشبكة وتمديدات الكابلات', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 6),
        const Text('سجّل المباني والطوابق والغرف، ثم كل مقبس RJ45 ومنافذه، ووثّق كل كابل بين طرفيه مع الطول الفعلي أو التقديري.'),
        if (!_canWrite) const Card(child: Padding(
          padding: EdgeInsets.all(10), child: Text('وضع المشاهدة: يمكنك استعراض السجلات دون تعديلها.'),
        )),
        if (_canWrite) Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(onPressed: _saving ? null : _addBuilding, icon: const Icon(Icons.domain_add), label: const Text('مبنى')),
          OutlinedButton.icon(onPressed: _saving ? null : _addFloor, icon: const Icon(Icons.stairs), label: const Text('طابق')),
          OutlinedButton.icon(onPressed: _saving ? null : _addRoom, icon: const Icon(Icons.meeting_room), label: const Text('غرفة')),
          OutlinedButton.icon(onPressed: _saving ? null : _addOutlet, icon: const Icon(Icons.settings_ethernet), label: const Text('نقطة شبكة')),
          OutlinedButton.icon(onPressed: _saving ? null : _addJack, icon: const Icon(Icons.cable), label: const Text('منفذ RJ45')),
          FilledButton.icon(onPressed: _saving ? null : _addCable, icon: const Icon(Icons.add_link), label: const Text('تسجيل كابل')),
          OutlinedButton.icon(onPressed: _saving ? null : _addRackAndPanel, icon: const Icon(Icons.dns_outlined), label: const Text('Rack وPatch Panel')),
          OutlinedButton.icon(onPressed: _saving ? null : _addRoute, icon: const Icon(Icons.route_outlined), label: const Text('مسار تمديد')),
        ]),
        const SizedBox(height: 12),
        if (_buildings.isNotEmpty) Wrap(spacing: 10, runSpacing: 8, children: [
          SizedBox(width: 220, child: DropdownButtonFormField<String>(
            initialValue: _buildingId,
            decoration: InputDecoration(labelText: 'تصفية حسب المبنى', hintText: assetFlowFieldHint('تصفية حسب المبنى'), border: OutlineInputBorder()),
            items: _buildings.map((x) => DropdownMenuItem(value: x['id'].toString(), child: Text('${x['building_code']} — ${x['name']}'))).toList(),
            onChanged: (v) async { setState(() => _buildingId = v); await _loadFloors(); },
          )),
          SizedBox(width: 180, child: DropdownButtonFormField<String>(
            initialValue: _floorId,
            decoration: InputDecoration(labelText: 'الطابق', hintText: assetFlowFieldHint('الطابق'), border: OutlineInputBorder()),
            items: _floors.map((x) => DropdownMenuItem(value: x['id'].toString(), child: Text(x['floor_number'].toString()))).toList(),
            onChanged: (v) async { setState(() => _floorId = v); await _loadRooms(); },
          )),
          SizedBox(width: 180, child: DropdownButtonFormField<String>(
            initialValue: _roomId,
            decoration: InputDecoration(labelText: 'الغرفة', hintText: assetFlowFieldHint('الغرفة'), border: OutlineInputBorder()),
            items: _rooms.map((x) => DropdownMenuItem(value: x['id'].toString(), child: Text(x['room_number'].toString()))).toList(),
            onChanged: (v) => setState(() => _roomId = v),
          )),
        ]),
        const SizedBox(height: 12),
        Expanded(child: DefaultTabController(
          length: 4,
          child: Column(children: [
            const TabBar(tabs: [
              Tab(text: 'نقاط الشبكة والمخارج'),
              Tab(text: 'مسارات الكابلات'),
              Tab(text: 'تقرير أطوال الكابلات'),
              Tab(text: 'Racks وPatch Panels'),
            ]),
            Expanded(child: TabBarView(children: [
              _outlets.isEmpty ? const Center(child: Text('لا توجد نقاط شبكة مسجلة.')) : ListView(
                children: uniqueOutlets.values.map((row) {
                  final jacks = _outlets.where((x) => x['outlet_id'] == row['outlet_id'] && x['jack_id'] != null).toList();
                  return Card(child: ExpansionTile(
                    leading: const Icon(Icons.settings_ethernet),
                    title: Text('${row['building_code']} / طابق ${row['floor_number']} / غرفة ${row['room_number']}'),
                    subtitle: Text('النقطة ${row['outlet_number']} — ${row['label'] ?? ''} — ${jacks.length} منفذ RJ45'),
                    children: jacks.map((jack) => ListTile(
                      dense: true, leading: const Icon(Icons.lan_outlined),
                      title: Text('RJ45 ${jack['jack_number']} — ${_usageLabels[jack['usage_type']] ?? jack['usage_type']}'),
                      subtitle: Text('الشبكة: ${jack['network_name'] ?? 'غير محددة'} | VLAN: ${jack['vlan_id'] ?? '—'} | السويتش: ${jack['switch_number'] ?? 'غير مربوط'}'),
                    )).toList(),
                  ));
                }).toList(),
              ),
              _cables.isEmpty ? const Center(child: Text('لا توجد كابلات موثقة بعد.')) : ListView(
                children: _cables.map((cable) => Card(child: ListTile(
                  leading: const Icon(Icons.cable),
                  title: Text('${cable['cable_number']} — ${_connectionLabels[cable['connection_type']] ?? cable['connection_type']}'),
                  subtitle: Text('${cable['endpoint_a_label']} ← ${cable['endpoint_b_label']}\n${cable['cable_type']} | ${cable['length_m']} متر (${cable['length_kind'] == 'actual' ? 'فعلي' : 'تقديري'}) | ${_usageLabels[cable['usage_type']] ?? cable['usage_type']} | ${cable['status']}${cable['stock_movement_number'] == null ? '' : ' | سند الصرف: ${cable['stock_movement_number']}'}'),
                  trailing: _canWrite && !{'removed', 'disconnected'}.contains(cable['status'])
                    ? PopupMenuButton<String>(
                        tooltip: 'تغيير حالة الكابل',
                        onSelected: (status) => _changeCableStatus(cable, status),
                        itemBuilder: (_) => [
                          if (cable['status'] != 'faulty')
                            const PopupMenuItem(value: 'faulty', child: Text('تسجيل عطل')),
                          const PopupMenuItem(value: 'disconnected', child: Text('تسجيل فصل فعلي')),
                          const PopupMenuItem(value: 'removed', child: Text('إزالة الكابل من الخدمة')),
                        ],
                      )
                    : null,
                ))).toList(),
              ),
              _lengthSummary.isEmpty
                ? const Center(child: Text('لا توجد بيانات كافية لإعداد تقرير الأطوال.'))
                : ListView(
                    children: _lengthSummary.map((row) => Card(child: ListTile(
                      leading: const Icon(Icons.straighten),
                      title: Text(row['room_id'] == null
                        ? 'روابط بين أجهزة الشبكة'
                        : '${row['building_code']} — طابق ${row['floor_number']} — غرفة ${row['room_number']}'),
                      subtitle: Text('${row['cable_type']} | ${_usageLabels[row['usage_type']] ?? row['usage_type']} | ${row['length_kind'] == 'actual' ? 'طول فعلي' : 'طول تقديري'} | ${row['status']} | عدد الكابلات: ${row['cable_count']}'),
                      trailing: Text('${(row['total_meters'] as num).toStringAsFixed(1)} م'),
                    ))).toList(),
                  ),
              _patchPanels.isEmpty
                ? const Center(child: Text('لا توجد لوحات Patch Panel مسجلة بعد.'))
                : ListView(children: [
                    const ListTile(title: Text('لوحات التوزيع Patch Panel', style: TextStyle(fontWeight: FontWeight.bold))),
                    ..._patchPanels.map((panel) => Card(child: ListTile(
                      leading: const Icon(Icons.dns_outlined),
                      title: Text('${panel['panel_code']} — ${panel['name']}'),
                      subtitle: Text('الراك: ${panel['rack_code'] ?? 'غير محدد'} | المنافذ: ${panel['ports_count']} | الموضع U: ${panel['rack_unit'] ?? 'غير محدد'}'),
                      trailing: TextButton(
                        onPressed: () async {
                          final ports = await _service.patchPanelPorts(panelId: panel['id'].toString(),
                            actorId: widget.user.id, username: widget.user.username);
                          if (!mounted) return;
                          showDialog<void>(context: context, builder: (ctx) => AlertDialog(
                            title: Text('منافذ ${panel['panel_code']}'),
                            content: SizedBox(width: 320, height: 360, child: ListView(children: ports.map((p) =>
                              ListTile(dense: true, title: Text('Port ${p['port_number']}'),
                                subtitle: Text(p['status'].toString()))).toList())),
                            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
                          ));
                        },
                        child: const Text('عرض المنافذ'),
                      ),
                    ))),
                    const Divider(),
                    const ListTile(title: Text('مسارات التمديد', style: TextStyle(fontWeight: FontWeight.bold))),
                    ..._routes.map((route) => Card(child: ListTile(
                      leading: const Icon(Icons.route_outlined),
                      title: Text('${route['route_code']} — ${route['name']}'),
                      subtitle: Text('المقاطع المركّبة: ${route['active_segment_count']} | احتياطية: ${route['spare_segment_count']} | معطوبة: ${route['faulty_segment_count']} | مفصولة: ${route['disconnected_segment_count']} | فعلي: ${route['actual_meters']} م | تقديري: ${route['estimated_meters']} م | أزيل: ${route['removed_segment_count']} مقطع / ${route['removed_meters']} م | مصروف مخزنياً: ${route['issued_meters']} م | ${_usageLabels[route['usage_type']] ?? route['usage_type']}'),
                      trailing: TextButton(onPressed: () => _manageRoute(route), child: const Text('إدارة المقاطع')),
                    ))),
                    if (_routes.isEmpty) const ListTile(title: Text('لا توجد مسارات تمديد مسجلة.')),
                  ]),
            ])),
          ]),
        )),
      ]),
    );
  }
}
