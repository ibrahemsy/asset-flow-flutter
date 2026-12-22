import 'package:flutter/material.dart';
import '../utils/field_hints.dart';
import '../utils/field_catalog_options.dart';
import '../services/local_field_catalog_service.dart';
import '../widgets/catalog_autocomplete_field.dart';
import '../services/asset_flow_api_client.dart';
import '../services/asset_flow_sync_service.dart';
import 'package:uuid/uuid.dart';

import '../services/local_auth_service.dart';
import '../services/local_inventory_service.dart';

/// واجهة إدارة المخزون المحلي والمستودعات وسجل حركاتها.
class LocalInventoryScreen extends StatefulWidget {
  const LocalInventoryScreen({super.key, required this.user, this.centralApi});
  final LocalUser user;
  final AssetFlowApiClient? centralApi;

  @override
  State<LocalInventoryScreen> createState() => _LocalInventoryScreenState();
}

class _LocalInventoryScreenState extends State<LocalInventoryScreen> {
  final _service = LocalInventoryService();
  final _uuid = const Uuid();
  final _fieldCatalog = LocalFieldCatalogService();
  int _section = 0;
  bool _busy = false;
  List<Map<String, Object?>> _warehouses = [];
  List<Map<String, Object?>> _items = [];
  List<Map<String, Object?>> _devices = [];
  List<Map<String, Object?>> _balances = [];
  List<Map<String, Object?>> _movements = [];
  List<Map<String, Object?>> _compatibilities = [];
  List<Map<String, Object?>> _serials = [];
  String? _error;

  bool get _canWrite => widget.user.role == 'director' || widget.user.role == 'technician';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _busy = true; _error = null; });
    try {
      if (widget.centralApi != null) {
        final sync = await AssetFlowSyncService().synchronize(widget.centralApi!);
        if (sync.hasFailures && mounted) {
          setState(() => _error = 'تعذر تحديث بعض بيانات الخادم: ${sync.failures.take(3).join(' | ')}');
        }
      }
      final values = await Future.wait([
        _service.warehouses(actorId: widget.user.id, actorUsername: widget.user.username),
        _service.items(actorId: widget.user.id, actorUsername: widget.user.username),
        _service.devices(actorId: widget.user.id, actorUsername: widget.user.username),
        _service.balances(actorId: widget.user.id, actorUsername: widget.user.username),
        _service.movements(actorId: widget.user.id, actorUsername: widget.user.username),
        _service.compatibilities(actorId: widget.user.id, actorUsername: widget.user.username),
        _service.serials(actorId: widget.user.id, actorUsername: widget.user.username),
      ]);
      if (!mounted) return;
      setState(() {
        _warehouses = values[0];
        _items = values[1];
        _devices = values[2];
        _balances = values[3];
        _movements = values[4];
        _compatibilities = values[5];
        _serials = values[6];
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!_canWrite || _busy) return;
    setState(() => _busy = true);
    try {
      await action();
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ العملية محلياً.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذرت العملية: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Map<String, String>?> _formDialog(String title, List<({String key, String label, bool required})> fields, {bool includeSerialTracking = false, Map<String, List<String>> choices = const {}}) async {
    bool trackSerial = false;
    final controllers = <String, TextEditingController>{
      for (final field in fields)
        field.key: TextEditingController(
          text: choices[field.key]?.isNotEmpty == true ? choices[field.key]!.first : '',
        ),
    };
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 460,
          child: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final field in fields) ...[
                    if (choices.containsKey(field.key))
                      CatalogAutocompleteField(
                        controller:controllers[field.key]!,
                        catalogKey:field.key=='category'
                            ? 'inventory_categories'
                            : AssetFlowFieldOptions.catalogKeyForField(field.key),
                        suggestions:choices[field.key]!,
                        decoration:InputDecoration(labelText:field.label,hintText:'اختر قيمة مقترحة أو اكتب قيمة جديدة',border:const OutlineInputBorder()),
                        validator:(value)=>field.required&&(value==null||value.trim().isEmpty)?'هذا الحقل مطلوب':null,
                      )
                    else if (field.key=='manufacturer')
                      CatalogAutocompleteField(
                        controller:controllers[field.key]!,
                        catalogKey:'manufacturers',
                        suggestions:AssetFlowFieldOptions.manufacturers,
                        decoration:InputDecoration(labelText:field.label,hintText:assetFlowFieldHint(field.label),border:const OutlineInputBorder()),
                        onChanged:(_)=>refresh((){}),
                        validator:(value)=>field.required&&(value==null||value.trim().isEmpty)?'هذا الحقل مطلوب':null,
                      )
                    else if (field.key=='model' && controllers.containsKey('manufacturer'))
                      CatalogAutocompleteField(
                        controller:controllers[field.key]!,
                        catalogKey:AssetFlowFieldOptions.catalogKeyForField(
                          'model',
                          manufacturer:controllers['manufacturer']!.text,
                        ),
                        suggestions:AssetFlowFieldOptions.modelsForAssetType(
                          'general',
                          manufacturer:controllers['manufacturer']!.text,
                        ),
                        decoration:InputDecoration(labelText:field.label,hintText:assetFlowFieldHint(field.label),border:const OutlineInputBorder()),
                        validator:(value)=>field.required&&(value==null||value.trim().isEmpty)?'هذا الحقل مطلوب':null,
                      )
                    else if (AssetFlowFieldOptions.suggestionsForField(field.key).isNotEmpty)
                      CatalogAutocompleteField(
                        controller:controllers[field.key]!,
                        catalogKey:AssetFlowFieldOptions.catalogKeyForField(field.key),
                        suggestions:AssetFlowFieldOptions.suggestionsForField(field.key),
                        decoration:InputDecoration(labelText:field.label,hintText:assetFlowFieldHint(field.label),border:const OutlineInputBorder()),
                        validator:(value){
                          if(field.required&&(value==null||value.trim().isEmpty))return 'هذا الحقل مطلوب';
                          return null;
                        },
                      )
                    else
                      TextFormField(
                        controller: controllers[field.key],
                        keyboardType: field.key == 'minimum' ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(labelText: field.label, hintText: assetFlowFieldHint(field.label), border: const OutlineInputBorder()),
                        validator: (v) {
                          if (field.required && (v == null || v.trim().isEmpty)) return 'هذا الحقل مطلوب';
                          if (field.key == 'minimum' && v != null && v.trim().isNotEmpty) {
                            final number = double.tryParse(v.trim());
                            if (number == null || !number.isFinite || number < 0) return 'أدخل رقماً صحيحاً يساوي صفراً أو أكبر';
                          }
                          return null;
                        },
                      ),
                    const SizedBox(height: 10),
                  ],
                  if (includeSerialTracking)
                    StatefulBuilder(builder: (ctx, refresh) => CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: trackSerial,
                      title: const Text('تتبع الرقم التسلسلي لكل قطعة'),
                      subtitle: const Text('فعّله للأقراص والذاكرة والقطع التي يجب تتبع كل وحدة منها منفردة.'),
                      onChanged: (value) => refresh(() => trackSerial = value ?? false),
                    )),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () {
              if (!(formKey.currentState?.validate() ?? false)) return;
              Navigator.pop(ctx, {
                for (final f in fields) f.key: controllers[f.key]!.text.trim(),
                if (includeSerialTracking) '_track_serial': trackSerial ? '1' : '0',
              });
            },
            child: const Text('حفظ'),
          ),
        ],
      )),
    );
    for (final controller in controllers.values) {
      controller.dispose();
    }
    return result;
  }

  Future<void> _addWarehouse() async {
    final form = await _formDialog('إضافة مستودع', [
      (key: 'code', label: 'رمز المستودع', required: true),
      (key: 'name', label: 'اسم المستودع', required: true),
      (key: 'type', label: 'نوع المستودع', required: true),
      (key: 'location', label: 'الموقع', required: false),
      (key: 'manager', label: 'مسؤول المستودع', required: false),
    ], choices: const {
      'type': ['رئيسي', 'فرعي', 'صيانة', 'تالف', 'عزل', 'إخراج'],
    });
    if (form == null) return;
    await _run(() async {
      await _service.saveWarehouse(
        id: _uuid.v4(), code: form['code']!, name: form['name']!,
        type: form['type']!, location: form['location'], managerName: form['manager'],
        actorId: widget.user.id, actorUsername: widget.user.username,
      );
      await _fieldCatalog.remember('values.type',form['type']);
    });
  }

  Future<void> _addItem() async {
    final form = await _formDialog('إضافة صنف أو قطعة', [
      (key: 'code', label: 'رمز الصنف', required: true),
      (key: 'name', label: 'الاسم (مثال: تونر HP 85A أو RAM DDR4)', required: true),
      (key: 'category', label: 'تصنيف الصنف', required: true),
      (key: 'unit', label: 'وحدة القياس', required: true),
      (key: 'manufacturer', label: 'الشركة المصنعة', required: false),
      (key: 'model', label: 'الموديل أو رقم القطعة', required: false),
      (key: 'minimum', label: 'حد التنبيه الأدنى (رقم)', required: true),
    ], includeSerialTracking: true, choices: const {
      'category': AssetFlowFieldOptions.inventoryCategories,
      'unit': AssetFlowFieldOptions.units,
    });
    if (form == null) return;
    final minimum = double.tryParse(form['minimum']!);
    if (minimum == null || minimum < 0 || !minimum.isFinite) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أدخل حداً أدنى رقمياً صحيحاً.')));
      return;
    }
    await _run(() async {
      await _service.saveItem(
        id: _uuid.v4(), code: form['code']!, name: form['name']!,
        category: form['category']!, unit: form['unit']!,
        manufacturer: form['manufacturer'], model: form['model'],
        minimumQuantity: minimum, trackSerial: form['_track_serial'] == '1',
        actorId: widget.user.id, actorUsername: widget.user.username,
      );
      await _fieldCatalog.rememberAll({
        'inventory_categories':form['category'],
        'values.unit':form['unit'],
        'manufacturers':form['manufacturer'],
        AssetFlowFieldOptions.catalogKeyForField('model',manufacturer:form['manufacturer']??''):form['model'],
      });
    });
  }

  Future<void> _movement({required bool receipt}) async {
    if (_items.isEmpty || _warehouses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أضف صنفاً ومستودعاً أولاً.')));
      return;
    }
    String itemId = _items.first['id'].toString();
    String warehouseId = _warehouses.first['id'].toString();
    String? deviceId;
    final quantity = TextEditingController();
    final reason = TextEditingController(text: receipt ? 'استلام' : 'صرف');
    final formKey = GlobalKey<FormState>();
    final form = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: Text(receipt ? 'استلام إلى المستودع' : 'صرف من المستودع'),
        content: SizedBox(
          width: 440,
          child: Form(
            key: formKey,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                value: itemId,
                isExpanded: true,
                decoration: InputDecoration(labelText: 'الصنف', hintText: assetFlowFieldHint('الصنف')),
                items: _items.map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text(e['name'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                onChanged: (v) => refresh(() => itemId = v!),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: warehouseId,
                isExpanded: true,
                decoration: InputDecoration(labelText: 'المستودع', hintText: assetFlowFieldHint('المستودع')),
                items: _warehouses.map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text(e['name'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                onChanged: (v) => refresh(() => warehouseId = v!),
              ),
              if (!receipt) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String?>(
                  value: deviceId,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'ربط الصرف بجهاز (اختياري)', hintText: assetFlowFieldHint('ربط الصرف بجهاز (اختياري)')),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('صرف عام دون ربط بجهاز')),
                    ..._devices.map((e) => DropdownMenuItem<String?>(
                      value: e['id'].toString(),
                      child: Text('${e['asset_number'] ?? e['name'] ?? e['id']}', overflow: TextOverflow.ellipsis),
                    )),
                  ],
                  onChanged: (v) => refresh(() => deviceId = v),
                ),
              ],
              const SizedBox(height: 10),
              TextFormField(
                controller: quantity,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: 'الكمية', hintText: assetFlowFieldHint('الكمية')),
                validator: (v) {
                  final n = double.tryParse(v ?? '');
                  return n == null || !n.isFinite || n <= 0 ? 'أدخل كمية أكبر من صفر' : null;
                },
              ),
              const SizedBox(height: 10),
              TextField(controller: reason, decoration: InputDecoration(labelText: 'السبب', hintText: assetFlowFieldHint('السبب'))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () {
            if (!(formKey.currentState?.validate() ?? false)) return;
            Navigator.pop(ctx, {'item': itemId, 'warehouse': warehouseId, 'quantity': quantity.text, 'reason': reason.text, 'device': deviceId ?? ''});
          }, child: const Text('تنفيذ')),
        ],
      )),
    );
    quantity.dispose();
    reason.dispose();
    if (form == null) return;
    final amount = double.parse(form['quantity']!);
    await _run(() async {
      final central = widget.centralApi;
      if (central != null) {
        await central.createInventoryMovement(
          movementType: receipt ? 'receipt' : 'issue',
          itemId: form['item']!,
          quantity: amount,
          sourceWarehouseId: receipt ? null : form['warehouse']!,
          destinationWarehouseId: receipt ? form['warehouse']! : null,
          reason: form['reason']!,
          deviceId: form['device']!.isEmpty ? null : form['device'],
        );
      } else if (receipt) {
        await _service.receive(itemId: form['item']!, warehouseId: form['warehouse']!, quantity: amount, actorId: widget.user.id, actorUsername: widget.user.username, reason: form['reason']!);
      } else if (form['device']!.isNotEmpty) {
        await _service.issueForDevice(itemId: form['item']!, warehouseId: form['warehouse']!, deviceId: form['device']!, quantity: amount, actorId: widget.user.id, actorUsername: widget.user.username, reason: form['reason']!);
      } else {
        await _service.issue(itemId: form['item']!, warehouseId: form['warehouse']!, quantity: amount, actorId: widget.user.id, actorUsername: widget.user.username, reason: form['reason']!);
      }
    });
  }


  Future<void> _addCompatibility() async {
    if (_items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أضف الصنف أولاً.')));
      return;
    }
    String itemId = _items.first['id'].toString();
    final manufacturer = TextEditingController();
    final model = TextEditingController();
    final notes = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: const Text('ربط الصنف بموديل جهاز متوافق'),
        content: SizedBox(
          width: 440,
          child: Form(
            key: formKey,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                value: itemId,
                isExpanded: true,
                decoration: InputDecoration(labelText: 'المحبرة أو القطعة', hintText: assetFlowFieldHint('المحبرة أو القطعة')),
                items: _items.map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text(e['name'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                onChanged: (v) => refresh(() => itemId = v!),
              ),
              const SizedBox(height: 10),
              CatalogAutocompleteField(
                controller:manufacturer,catalogKey:'manufacturers',
                suggestions:AssetFlowFieldOptions.manufacturers,
                decoration:InputDecoration(labelText:'الشركة المصنعة للجهاز',hintText:assetFlowFieldHint('الشركة المصنعة للجهاز')),
                onChanged:(_)=>refresh((){}),
                validator:(v)=>v==null||v.trim().isEmpty?'مطلوب':null,
              ),
              const SizedBox(height: 10),
              CatalogAutocompleteField(
                controller:model,
                catalogKey:AssetFlowFieldOptions.catalogKeyForField('model',assetType:'طابعة',manufacturer:manufacturer.text),
                suggestions:AssetFlowFieldOptions.modelsForAssetType('طابعة',manufacturer:manufacturer.text),
                decoration:InputDecoration(labelText:'موديل الجهاز / الطابعة',hintText:assetFlowFieldHint('موديل الجهاز / الطابعة')),
                validator:(v)=>v==null||v.trim().isEmpty?'مطلوب':null,
              ),
              const SizedBox(height: 10),
              TextField(controller: notes, decoration: InputDecoration(labelText: 'ملاحظات أو مصدر التحقق', hintText: assetFlowFieldHint('ملاحظات أو مصدر التحقق'))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () {
            if (!(formKey.currentState?.validate() ?? false)) return;
            Navigator.pop(ctx, true);
          }, child: const Text('حفظ التوافق')),
        ],
      )),
    );
    final maker = manufacturer.text.trim();
    final modelName = model.text.trim();
    final note = notes.text.trim();
    manufacturer.dispose();
    model.dispose();
    notes.dispose();
    if (result != true) return;
    await _run(() async {
      await _service.saveCompatibility(
        itemId: itemId, manufacturer: maker, model: modelName,
        notes: note, source: 'إدخال واعتماد يدوي',
        actorId: widget.user.id, actorUsername: widget.user.username,
      );
      await _fieldCatalog.rememberAll({
        'manufacturers':maker,
        AssetFlowFieldOptions.catalogKeyForField('model',assetType:'طابعة',manufacturer:maker):modelName,
      });
    });
  }

  Widget _compatibilitiesView() => _compatibilities.isEmpty
      ? _empty('لم تُسجّل قواعد توافق بعد. أضف موديلات الطابعات التي تقبل كل محبرة أو قطعة.')
      : ListView(
          padding: const EdgeInsets.all(16),
          children: [for (final row in _compatibilities) Card(child: ListTile(
            leading: const Icon(Icons.verified_outlined),
            title: Text('${row['manufacturer'] ?? ''} ${row['model'] ?? ''}'.trim()),
            subtitle: Text('معرّف الصنف: ${row['item_id']} • نوع المطابقة: ${row['compatibility_kind']} • ${row['notes'] ?? ''}'),
          ))],
        );

  Future<void> _transfer() async {
    if (_items.isEmpty || _warehouses.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يلزم وجود صنف ومستودعين مختلفين على الأقل.')));
      return;
    }
    String itemId = _items.first['id'].toString();
    String fromId = _warehouses.first['id'].toString();
    String toId = _warehouses[1]['id'].toString();
    final quantity = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final form = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: const Text('تحويل بين المستودعات'),
        content: SizedBox(
          width: 440,
          child: Form(
            key: formKey,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                value: itemId, isExpanded: true, decoration: InputDecoration(labelText: 'الصنف', hintText: assetFlowFieldHint('الصنف')),
                items: _items.map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text(e['name'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                onChanged: (v) => refresh(() => itemId = v!),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: fromId, isExpanded: true, decoration: InputDecoration(labelText: 'من مستودع', hintText: assetFlowFieldHint('من مستودع')),
                items: _warehouses.map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text(e['name'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                onChanged: (v) => refresh(() => fromId = v!),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: toId, isExpanded: true, decoration: InputDecoration(labelText: 'إلى مستودع', hintText: assetFlowFieldHint('إلى مستودع')),
                items: _warehouses.map((e) => DropdownMenuItem(value: e['id'].toString(), child: Text(e['name'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                onChanged: (v) => refresh(() => toId = v!),
              ),
              const SizedBox(height: 10),
              TextFormField(controller: quantity, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: 'الكمية', hintText: assetFlowFieldHint('الكمية')),
                validator: (v) { final n = double.tryParse(v ?? ''); return n == null || !n.isFinite || n <= 0 ? 'أدخل كمية أكبر من صفر' : null; }),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () {
            if (fromId == toId || !(formKey.currentState?.validate() ?? false)) return;
            Navigator.pop(ctx, {'item': itemId, 'from': fromId, 'to': toId, 'quantity': quantity.text});
          }, child: const Text('تحويل')),
        ],
      )),
    );
    quantity.dispose();
    if (form == null) return;
    await _run(() async {
      final central = widget.centralApi;
      if (central != null) {
        await central.createInventoryMovement(
          movementType: 'transfer',
          itemId: form['item']!,
          quantity: double.parse(form['quantity']!),
          sourceWarehouseId: form['from']!,
          destinationWarehouseId: form['to']!,
          reason: 'تحويل بين المستودعات',
        );
      } else {
        await _service.transfer(
          itemId: form['item']!, fromWarehouseId: form['from']!,
          toWarehouseId: form['to']!, quantity: double.parse(form['quantity']!),
          actorId: widget.user.id, actorUsername: widget.user.username,
        );
      }
    });
  }

  Future<void> _serialMovement(String operation) async {
    final trackedItems = _items.where((row) => row['track_serial'] == 1).toList();
    if (trackedItems.isEmpty || _warehouses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أنشئ صنفاً مع تفعيل التتبع التسلسلي وأضف المستودعات أولاً.')),
      );
      return;
    }
    String itemId = trackedItems.first['id'].toString();
    String warehouseId = _warehouses.first['id'].toString();
    String toWarehouseId = _warehouses.length > 1 ? _warehouses[1]['id'].toString() : warehouseId;
    String? deviceId;
    String? employeeId;
    List<Map<String, Object?>> employees = [];
    if (operation == 'issue') {
      try {
        employees = await _service.employees(
          actorId: widget.user.id,
          actorUsername: widget.user.username,
        );
      } catch (error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحميل دليل الموظفين: $error')),
        );
        return;
      }
    }
    final serials = TextEditingController();
    final reason = TextEditingController(text: operation == 'receipt' ? 'استلام قطع جديدة' : operation == 'issue' ? 'صرف قطع' : 'تحويل بين المستودعات');
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: Text(operation == 'receipt' ? 'استلام قطع بأرقامها التسلسلية' : operation == 'issue' ? 'صرف قطع بأرقامها التسلسلية' : operation == 'return' ? 'إرجاع قطع بأرقامها التسلسلية' : 'تحويل قطع بأرقامها التسلسلية'),
        content: SizedBox(
          width: 480,
          child: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                DropdownButtonFormField<String>(
                  value: itemId,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'الصنف المتتبع تسلسلياً', hintText: assetFlowFieldHint('الصنف المتتبع تسلسلياً')),
                  items: trackedItems.map((row) => DropdownMenuItem(
                    value: row['id'].toString(),
                    child: Text(row['name'].toString(), overflow: TextOverflow.ellipsis),
                  )).toList(),
                  onChanged: (value) => refresh(() => itemId = value!),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: warehouseId,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: operation == 'issue' ? 'المستودع المصدر' : 'المستودع المستلم', hintText: assetFlowFieldHint(operation == 'issue' ? 'المستودع المصدر' : 'المستودع المستلم')),
                  items: _warehouses.map((row) => DropdownMenuItem(
                    value: row['id'].toString(),
                    child: Text(row['name'].toString(), overflow: TextOverflow.ellipsis),
                  )).toList(),
                  onChanged: (value) => refresh(() => warehouseId = value!),
                ),
                if (operation == 'transfer') ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: toWarehouseId,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: 'المستودع الوجهة', hintText: assetFlowFieldHint('المستودع الوجهة')),
                    items: _warehouses.map((row) => DropdownMenuItem(
                      value: row['id'].toString(),
                      child: Text(row['name'].toString(), overflow: TextOverflow.ellipsis),
                    )).toList(),
                    onChanged: (value) => refresh(() => toWarehouseId = value!),
                  ),
                ],
                const SizedBox(height: 10),
                TextFormField(
                  controller: serials,
                  minLines: 4,
                  maxLines: 7,
                  decoration: InputDecoration(
                    labelText: 'الأرقام التسلسلية',
                    hintText: 'أدخل رقماً واحداً في كل سطر',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) => (value ?? '').split(RegExp(r'[\r\n,;]+')).map((v) => v.trim()).where((v) => v.isNotEmpty).isEmpty
                      ? 'أدخل رقماً تسلسلياً واحداً على الأقل'
                      : null,
                ),
                if (operation == 'issue') ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String?>(
                    value: deviceId,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: 'ربط القطعة بجهاز (اختياري)', hintText: assetFlowFieldHint('ربط القطعة بجهاز (اختياري)')),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('صرف دون ربط بجهاز')),
                      ..._devices.map((row) => DropdownMenuItem<String?>(
                        value: row['id'].toString(),
                        child: Text('${row['asset_number'] ?? row['name'] ?? row['id']}', overflow: TextOverflow.ellipsis),
                      )),
                    ],
                    onChanged: (value) => refresh(() => deviceId = value),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String?>(
                    value: employeeId,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: 'الموظف المستلم (اختياري)', hintText: assetFlowFieldHint('الموظف المستلم (اختياري)')),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('صرف دون ربط بموظف'),
                      ),
                      ...employees.map((row) => DropdownMenuItem<String?>(
                        value: row['id'].toString(),
                        child: Text(
                          '${row['full_name']} — ${row['employee_number']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      )),
                    ],
                    onChanged: (value) => refresh(() => employeeId = value),
                  ),
                ],
                const SizedBox(height: 10),
                TextFormField(controller: reason, decoration: InputDecoration(labelText: 'سبب الحركة', hintText: assetFlowFieldHint('سبب الحركة')), validator: (v) => v == null || v.trim().isEmpty ? 'سبب الحركة مطلوب' : null),
              ]),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () {
            if (!(formKey.currentState?.validate() ?? false)) return;
            Navigator.pop(ctx, {
              'item': itemId,
              'warehouse': warehouseId,
              'toWarehouse': toWarehouseId,
              'serials': serials.text,
              'employeeId': employeeId ?? '',
              'device': deviceId ?? '',
              'reason': reason.text,
            });
          }, child: const Text('تنفيذ')),
        ],
      )),
    );
    final serialText = serials.text;
    final reasonText = reason.text.trim();
    serials.dispose();
    reason.dispose();
    if (result == null) return;
    final serialNumbers = serialText.split(RegExp(r'[\r\n,;]+')).map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
    await _run(() async {
      final central = widget.centralApi;
      if (central != null) {
        if (operation == 'transfer' && result['warehouse'] == result['toWarehouse']) {
          throw ArgumentError('يجب اختيار مستودعين مختلفين.');
        }
        final movementType = operation == 'return' ? 'return' : operation;
        await central.createInventoryMovement(
          movementType: movementType,
          itemId: result['item']!,
          quantity: serialNumbers.length,
          sourceWarehouseId: operation == 'issue' || operation == 'transfer' ? result['warehouse'] : null,
          destinationWarehouseId: operation == 'receipt' || operation == 'return'
              ? result['warehouse']
              : operation == 'transfer' ? result['toWarehouse'] : null,
          reason: reasonText,
          serialNumbers: serialNumbers,
          deviceId: result['device']!.isEmpty ? null : result['device'],
          employeeId: result['employeeId']!.isEmpty ? null : result['employeeId'],
        );
      } else if (operation == 'receipt') {
        await _service.receiveSerials(
          itemId: result['item']!, warehouseId: result['warehouse']!,
          serialNumbers: serialNumbers, actorId: widget.user.id,
          actorUsername: widget.user.username, reason: reasonText,
        );
      } else if (operation == 'issue') {
        await _service.issueSerials(
          itemId: result['item']!, warehouseId: result['warehouse']!,
          serialNumbers: serialNumbers, actorId: widget.user.id,
          actorUsername: widget.user.username,
          employeeId: result['employeeId']!.isEmpty ? null : result['employeeId'],
          deviceId: result['device']!.isEmpty ? null : result['device'],
          reason: reasonText,
        );
      } else if (operation == 'return') {
        await _service.returnSerials(
          itemId: result['item']!, warehouseId: result['warehouse']!,
          serialNumbers: serialNumbers, actorId: widget.user.id,
          actorUsername: widget.user.username, reason: reasonText,
        );
      } else {
        if (result['warehouse'] == result['toWarehouse']) {
          throw ArgumentError('يجب اختيار مستودعين مختلفين.');
        }
        await _service.transferSerials(
          itemId: result['item']!, fromWarehouseId: result['warehouse']!,
          toWarehouseId: result['toWarehouse']!, serialNumbers: serialNumbers,
          actorId: widget.user.id, actorUsername: widget.user.username, reason: reasonText,
        );
      }
    });
  }

  Widget _serialsView() => _serials.isEmpty
      ? _empty('لا توجد قطع مسجلة بأرقام تسلسلية. أضف صنفاً مع تفعيل التتبع ثم سجّل الاستلام.')
      : ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final row in _serials)
              Card(child: ListTile(
                leading: Icon(
                  row['status'] == 'available' ? Icons.inventory_2_outlined : row['status'] == 'installed' ? Icons.memory : Icons.assignment_turned_in_outlined,
                ),
                title: Text(row['serial_number'].toString()),
                subtitle: Text(
                  '${row['item_name']} • ${row['item_code']}\n'
                  'الحالة: ${row['status']} • المستودع: ${row['warehouse_name'] ?? 'خارج المستودع'}'
                  '${row['device_name'] == null ? '' : ' • الجهاز: ${row['device_name']}'}'
                  '${row['assigned_employee'] == null ? '' : ' • الموظف: ${row['assigned_employee']}'}',
                ),
                isThreeLine: true,
              )),
          ],
        );

  Widget _empty(String text) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(text)));

  Widget _warehousesView() => _warehouses.isEmpty ? _empty('لا توجد مستودعات بعد.') : ListView(
    padding: const EdgeInsets.all(16),
    children: [for (final row in _warehouses) Card(child: ListTile(
      leading: const Icon(Icons.warehouse_outlined),
      title: Text(row['name']?.toString() ?? ''),
      subtitle: Text('الرمز: ${row['code']} • النوع: ${row['warehouse_type']} • الموقع: ${row['location'] ?? '—'}'),
    ))],
  );

  Widget _itemsView() => _items.isEmpty ? _empty('لا توجد أصناف بعد.') : ListView(
    padding: const EdgeInsets.all(16),
    children: [for (final row in _items) Card(child: ListTile(
      leading: const Icon(Icons.inventory_2_outlined),
      title: Text(row['name']?.toString() ?? ''),
      subtitle: Text('الرمز: ${row['item_code']} • التصنيف: ${row['category']} • الموديل: ${row['model'] ?? '—'} • وحدة القياس: ${row['unit']}'),
    ))],
  );

  Widget _balancesView() => _balances.isEmpty ? _empty('لا توجد أرصدة. ابدأ بإضافة صنف ومستودع ثم سجّل الاستلام.') : ListView(
    padding: const EdgeInsets.all(16),
    children: [for (final row in _balances) Card(child: ListTile(
      leading: const Icon(Icons.stacked_bar_chart),
      title: Text('الصنف: ${row['item_id']}'),
      subtitle: Text('المستودع: ${row['warehouse_id']}'),
      trailing: Text('${row['quantity']}', style: Theme.of(context).textTheme.titleMedium),
    ))],
  );

  Widget _movementsView() => _movements.isEmpty ? _empty('لا توجد حركات مسجلة.') : ListView(
    padding: const EdgeInsets.all(16),
    children: [for (final row in _movements) Card(child: ListTile(
      leading: const Icon(Icons.swap_horiz),
      title: Text('${row['movement_number'] ?? row['type'] ?? 'حركة مخزون'}'),
      subtitle: Text('الصنف: ${row['item_id']} • الكمية: ${row['quantity']} • السبب: ${row['reason'] ?? '—'}'),
      trailing: Text(row['created_at']?.toString().split('T').first ?? ''),
    ))],
  );

  @override
  Widget build(BuildContext context) {
    final views = [_warehousesView(), _itemsView(), _balancesView(), _movementsView(), _compatibilitiesView(), _serialsView()];
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ChoiceChip(label: const Text('المستودعات'), selected: _section == 0, onSelected: (_) => setState(() => _section = 0)),
            ChoiceChip(label: const Text('الأصناف والقطع'), selected: _section == 1, onSelected: (_) => setState(() => _section = 1)),
            ChoiceChip(label: const Text('الأرصدة'), selected: _section == 2, onSelected: (_) => setState(() => _section = 2)),
            ChoiceChip(label: const Text('سجل الحركات'), selected: _section == 3, onSelected: (_) => setState(() => _section = 3)),
            ChoiceChip(label: const Text('توافق المحابر والقطع'), selected: _section == 4, onSelected: (_) => setState(() => _section = 4)),
            ChoiceChip(label: const Text('الأرقام التسلسلية'), selected: _section == 5, onSelected: (_) => setState(() => _section = 5)),
            if (_canWrite && _section == 0) FilledButton.icon(onPressed: _busy ? null : _addWarehouse, icon: const Icon(Icons.add), label: const Text('إضافة مستودع')),
            if (_canWrite && _section == 1) FilledButton.icon(onPressed: _busy ? null : _addItem, icon: const Icon(Icons.add), label: const Text('إضافة صنف')),
            if (_canWrite && _section == 4) FilledButton.icon(onPressed: _busy ? null : _addCompatibility, icon: const Icon(Icons.add_link), label: const Text('إضافة توافق موديل')),
            if (_canWrite && _section == 5) ...[
              FilledButton.icon(onPressed: _busy ? null : () => _serialMovement('receipt'), icon: const Icon(Icons.move_to_inbox), label: const Text('استلام أرقام')),
              OutlinedButton.icon(onPressed: _busy ? null : () => _serialMovement('issue'), icon: const Icon(Icons.outbox), label: const Text('صرف أرقام')),
              OutlinedButton.icon(onPressed: _busy ? null : () => _serialMovement('transfer'), icon: const Icon(Icons.swap_horiz), label: const Text('تحويل أرقام')),
              OutlinedButton.icon(onPressed: _busy ? null : () => _serialMovement('return'), icon: const Icon(Icons.assignment_return), label: const Text('إرجاع أرقام')),
            ],
            if (_canWrite && _section == 2) ...[
              FilledButton.icon(onPressed: _busy ? null : () => _movement(receipt: true), icon: const Icon(Icons.move_to_inbox), label: const Text('استلام')),
              OutlinedButton.icon(onPressed: _busy ? null : () => _movement(receipt: false), icon: const Icon(Icons.outbox), label: const Text('صرف')),
              OutlinedButton.icon(onPressed: _busy ? null : _transfer, icon: const Icon(Icons.swap_horiz), label: const Text('تحويل بين المستودعات')),
            ],
            IconButton(onPressed: _busy ? null : _load, tooltip: 'تحديث', icon: const Icon(Icons.refresh)),
          ]),
        ),
        if (_error != null) MaterialBanner(content: Text(_error!), actions: [TextButton(onPressed: _load, child: const Text('إعادة المحاولة'))]),
        if (_busy) const LinearProgressIndicator(),
        Expanded(child: views[_section]),
      ]),
    );
  }
}
