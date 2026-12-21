import 'dart:convert';

import 'package:flutter/material.dart';
import '../utils/field_hints.dart';
import '../utils/field_catalog_options.dart';
import '../services/local_field_catalog_service.dart';
import '../widgets/catalog_autocomplete_field.dart';
import 'package:uuid/uuid.dart';

import '../services/local_auth_service.dart';
import '../services/local_repository.dart';
import '../services/asset_flow_api_client.dart';
import '../services/asset_flow_sync_service.dart';

/// Complete local maintenance workflow. Technical details are stored in the
/// existing data_json column so the database schema and older records remain
/// compatible.
class LocalMaintenanceScreen extends StatefulWidget {
  const LocalMaintenanceScreen({super.key, required this.user, this.centralApi});
  final LocalUser user;
  final AssetFlowApiClient? centralApi;

  @override
  State<LocalMaintenanceScreen> createState() => _LocalMaintenanceScreenState();
}

class _LocalMaintenanceScreenState extends State<LocalMaintenanceScreen> {
  final _repo = LocalRepository();
  final _search = TextEditingController();
  List<Map<String, Object?>> _tickets = [];
  List<Map<String, Object?>> _devices = [];
  bool _loading = true;
  bool get _canOperate => widget.user.isAdministrator || widget.user.role == 'technician';

  static const _statuses = <String>[
    'مفتوح',
    'قيد العمل',
    'بانتظار قطع',
    'مكتمل',
    'مغلق',
  ];

  @override
  void initState() {
    super.initState();
    _search.addListener(_refresh);
    _load();
  }

  @override
  void dispose() {
    _search.removeListener(_refresh);
    _search.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
    }
  }

  Map<String, dynamic> _metadata(Map<String, Object?> row) {
    try {
      final decoded = jsonDecode(row['data_json']?.toString() ?? '{}');
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Keep malformed legacy metadata untouched unless the record is edited.
    }
    return <String, dynamic>{};
  }

  String _value(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? '—' : text;
  }

  String _deviceName(Object? id) {
    for (final device in _devices) {
      if (device['id']?.toString() == id?.toString()) {
        final number = device['asset_number']?.toString().trim() ?? '';
        return number.isEmpty
            ? _value(device['name'])
            : '${_value(device['name'])} — $number';
      }
    }
    return 'جهاز غير محدد';
  }

  List<Map<String, Object?>> get _visibleTickets {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return _tickets;
    return _tickets.where((ticket) {
      final meta = _metadata(ticket);
      final fields = <Object?>[
        ticket['ticket_number'],
        ticket['status'],
        ticket['report_date'],
        _deviceName(ticket['device_id']),
        meta['technician'],
        meta['diagnosis'],
        meta['work_done'],
        meta['service_provider'],
        meta['invoice_reference'],
        meta['failure_category'],
        meta['parts_used'],

      ];
      return fields.any((value) =>
          value?.toString().toLowerCase().contains(query) ?? false);
    }).toList();
  }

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
          _message('تم تحميل الصيانة محلياً، مع تنبيهات مزامنة: $details');
        }
      }
      final values = await Future.wait([
        _repo.all('maintenance_tickets', actorId: widget.user.id, actorUsername: widget.user.username),
        _repo.all('devices', actorId: widget.user.id, actorUsername: widget.user.username),
      ]);
      if (mounted) {
        setState(() {
          _tickets = values[0];
          _devices = values[1];
        });
      }
    } catch (error) {
      _message('تعذر تحميل سجلات الصيانة: $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit([Map<String, Object?>? row]) async {
    if (!_canOperate) {
      _message('إنشاء وتحديث طلبات الصيانة متاح للمدير والفني فقط.');
      return;
    }
    if (_devices.isEmpty) {
      _message('أضف جهازاً إلى سجل الأصول قبل فتح طلب صيانة.');
      return;
    }

    final oldMeta = row == null ? <String, dynamic>{} : _metadata(row);
    final controllers = <String, TextEditingController>{
      'ticket_number': TextEditingController(
        text: row?['ticket_number']?.toString() ??
            'MT-${DateTime.now().millisecondsSinceEpoch}',
      ),
      'report_date': TextEditingController(
        text: row?['report_date']?.toString() ??
            DateTime.now().toIso8601String().substring(0, 10),
      ),
      'technician': TextEditingController(text: oldMeta['technician']?.toString() ?? ''),
      'diagnosis': TextEditingController(text: oldMeta['diagnosis']?.toString() ?? ''),
      'work_done': TextEditingController(text: oldMeta['work_done']?.toString() ?? ''),
      'parts_used': TextEditingController(text: oldMeta['parts_used']?.toString() ?? ''),
      'completion_date': TextEditingController(text: oldMeta['completion_date']?.toString() ?? ''),
      'service_provider': TextEditingController(text: oldMeta['service_provider']?.toString() ?? ''),
      'invoice_reference': TextEditingController(text: oldMeta['invoice_reference']?.toString() ?? ''),
      'failure_category': TextEditingController(text: oldMeta['failure_category']?.toString() ?? ''),
      'labor_cost': TextEditingController(text: oldMeta['labor_cost']?.toString() ?? ''),
      'parts_cost': TextEditingController(text: oldMeta['parts_cost']?.toString() ?? ''),
      'currency': TextEditingController(text: oldMeta['currency']?.toString() ?? ''),
      'downtime_hours': TextEditingController(text: oldMeta['downtime_hours']?.toString() ?? ''),
      'warranty_action': TextEditingController(text: oldMeta['warranty_action']?.toString() ?? ''),
      'next_maintenance_date': TextEditingController(text: oldMeta['next_maintenance_date']?.toString() ?? ''),
      'notes': TextEditingController(text: oldMeta['notes']?.toString() ?? ''),
    };
    final formKey = GlobalKey<FormState>();
    final existingDeviceId = row == null ? null : row['device_id']?.toString();
    final hasExistingDevice = existingDeviceId != null &&
        _devices.any((device) => device['id']?.toString() == existingDeviceId);
    String? deviceId;
    if (hasExistingDevice) {
      deviceId = existingDeviceId;
    }
    final existingStatus = row?['status']?.toString();
    String status = _statuses.contains(existingStatus)
        ? existingStatus!
        : _statuses.first;

    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(row == null ? 'فتح طلب صيانة جديد' : 'تحديث طلب الصيانة'),
          content: SizedBox(
            width: 620,
            height: 620,
            child: Form(
              key: formKey,
              child: ListView(
                children: [
                  TextFormField(
                    controller: controllers['ticket_number'],
                    decoration: InputDecoration(
                      labelText: 'رقم طلب الصيانة', hintText: assetFlowFieldHint('رقم طلب الصيانة'),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) =>
                        (value?.trim().isEmpty ?? true) ? 'رقم الطلب مطلوب' : null,
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: deviceId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'الجهاز / الأصل', hintText: assetFlowFieldHint('الجهاز / الأصل'),
                      border: OutlineInputBorder(),
                    ),
                    items: _devices.map((device) {
                      final id = device['id'].toString();
                      return DropdownMenuItem<String>(
                        value: id,
                        child: Text(
                          '${_value(device['name'])} • ${_value(device['asset_number'])}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    }).toList(),
                    onChanged: (value) => setDialogState(() => deviceId = value),
                    validator: (value) => value == null ? 'اختر الجهاز' : null,
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: status,
                    decoration: InputDecoration(
                      labelText: 'حالة الطلب', hintText: assetFlowFieldHint('حالة الطلب'),
                      border: OutlineInputBorder(),
                    ),
                    items: _statuses
                        .map((value) => DropdownMenuItem(value: value, child: Text(value)))
                        .toList(),
                    onChanged: (value) => setDialogState(() => status = value ?? _statuses.first),
                  ),
                  const SizedBox(height: 10),
                  _field(controllers['report_date']!, 'تاريخ البلاغ YYYY-MM-DD'),
                  _field(controllers['technician']!, 'الفني المسؤول'),
                  _field(controllers['diagnosis']!, 'التشخيص / العطل', maxLines: 3),
                  _field(controllers['work_done']!, 'الإجراء المنفذ / الإصلاح', maxLines: 3),
                  _field(controllers['parts_used']!, 'قطع التبديل والملحقات', maxLines: 2),
                  _field(controllers['service_provider']!, 'الجهة / مركز الصيانة'),
                  _field(controllers['invoice_reference']!, 'رقم الفاتورة أو أمر العمل'),
                  _field(controllers['failure_category']!, 'تصنيف العطل'),
                  _field(controllers['labor_cost']!, 'تكلفة أجور الصيانة', keyboardType: const TextInputType.numberWithOptions(decimal: true), validator: _nonNegativeNumber),
                  _field(controllers['parts_cost']!, 'تكلفة قطع التبديل', keyboardType: const TextInputType.numberWithOptions(decimal: true), validator: _nonNegativeNumber),
                  _field(controllers['currency']!, 'رمز العملة'),
                  _field(controllers['downtime_hours']!, 'مدة توقف الجهاز بالساعات', keyboardType: const TextInputType.numberWithOptions(decimal: true), validator: _nonNegativeNumber),
                  _field(controllers['warranty_action']!, 'إجراء الضمان / التغطية'),
                  _field(controllers['next_maintenance_date']!, 'موعد الصيانة القادمة YYYY-MM-DD'),
                  _field(controllers['completion_date']!, 'تاريخ الإنجاز YYYY-MM-DD'),
                  _field(controllers['notes']!, 'ملاحظات إضافية', maxLines: 3),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء'),
            ),
            FilledButton.icon(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(dialogContext, true);
                }
              },
              icon: const Icon(Icons.save_outlined),
              label: const Text('حفظ طلب الصيانة'),
            ),
          ],
        ),
      ),
    );

    if (accepted == true) {
      try {
        final meta = <String, dynamic>{
          ...oldMeta,
          'technician': controllers['technician']!.text.trim(),
          'diagnosis': controllers['diagnosis']!.text.trim(),
          'work_done': controllers['work_done']!.text.trim(),
          'parts_used': controllers['parts_used']!.text.trim(),
          'completion_date': controllers['completion_date']!.text.trim(),
          'service_provider': controllers['service_provider']!.text.trim(),
          'invoice_reference': controllers['invoice_reference']!.text.trim(),
          'failure_category': controllers['failure_category']!.text.trim(),
          'labor_cost': controllers['labor_cost']!.text.trim(),
          'parts_cost': controllers['parts_cost']!.text.trim(),
          'currency': controllers['currency']!.text.trim(),
          'downtime_hours': controllers['downtime_hours']!.text.trim(),
          'warranty_action': controllers['warranty_action']!.text.trim(),
          'next_maintenance_date': controllers['next_maintenance_date']!.text.trim(),
          'notes': controllers['notes']!.text.trim(),
          'origin': 'local_maintenance_workflow',
        };
        await _repo.save(
          'maintenance_tickets',
          id: row?['id']?.toString() ?? const Uuid().v4(),
          actorId: widget.user.id,
          actorUsername: widget.user.username,
          values: {
            'ticket_number': controllers['ticket_number']!.text.trim(),
            'device_id': deviceId,
            'status': status,
            'report_date': controllers['report_date']!.text.trim(),
            'data_json': jsonEncode(meta),
          },
        );
        await LocalFieldCatalogService().rememberAll({
          'values.failure_category':controllers['failure_category']!.text,
          'values.currency':controllers['currency']!.text,
        });
        if (widget.centralApi != null) {
          final sync = await AssetFlowSyncService().synchronize(widget.centralApi!);
          if (sync.hasAlerts) {
            final details = [
              ...sync.warnings.take(2),
              ...sync.failures.take(2),
            ].join(' | ');
            _message('حُفظ طلب الصيانة محلياً، مع تنبيهات مزامنة: $details');
          } else {
            _message('تم حفظ طلب الصيانة ومزامنته مع الخادم المركزي.');
          }
        } else {
          _message('تم حفظ طلب الصيانة محلياً.');
        }
        await _load();
      } catch (error) {
        _message('تعذر حفظ طلب الصيانة: $error');
      }
    }
    for (final controller in controllers.values) {
      controller.dispose();
    }
  }

  String? _nonNegativeNumber(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    final number = double.tryParse(text);
    if (number == null || !number.isFinite || number < 0) {
      return 'أدخل رقماً صحيحاً صفرياً أو موجباً.';
    }
    return null;
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int maxLines = 1,
    TextInputType keyboardType = TextInputType.text,
    String? Function(String?)? validator,
  }) {
    final catalogFieldKey=switch(label){
      'تصنيف العطل'=>'failure_category',
      'رمز العملة'=>'currency',
      _=>'',
    };
    final suggestions=catalogFieldKey.isEmpty
        ? const <String>[]
        : AssetFlowFieldOptions.suggestionsForField(catalogFieldKey);
    final decoration=InputDecoration(labelText:label,hintText:assetFlowFieldHint(label),border:const OutlineInputBorder());
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: suggestions.isNotEmpty
          ? CatalogAutocompleteField(
              controller:controller,
              catalogKey:AssetFlowFieldOptions.catalogKeyForField(catalogFieldKey),
              suggestions:suggestions,
              decoration:decoration,
              keyboardType:keyboardType,
              maxLines:maxLines,
              textInputAction:maxLines==1?TextInputAction.next:TextInputAction.newline,
              validator:validator,
            )
          : TextFormField(
              controller: controller,
              maxLines: maxLines,
              keyboardType: keyboardType,
              textInputAction: maxLines == 1 ? TextInputAction.next : TextInputAction.newline,
              decoration: decoration,
              validator: validator,
            ),
    );
  }

  Color _statusColor(String status) {
    if (status == 'مكتمل' || status == 'مغلق') return Colors.green;
    if (status == 'بانتظار قطع') return Colors.orange;
    if (status == 'قيد العمل') return Colors.blue;
    return Colors.blueGrey;
  }

  Widget _ticketCard(Map<String, Object?> ticket) {
    final meta = _metadata(ticket);
    final status = ticket['status']?.toString() ?? 'مفتوح';
    final details = <String>[
      'الجهاز: ${_deviceName(ticket['device_id'])}',
      'تاريخ البلاغ: ${_value(ticket['report_date'])}',
      'الفني: ${_value(meta['technician'])}',
      if ((meta['diagnosis']?.toString().trim().isNotEmpty ?? false))
        'التشخيص: ${meta['diagnosis']}',
      if ((meta['work_done']?.toString().trim().isNotEmpty ?? false))
        'الإجراء: ${meta['work_done']}',
      if ((meta['parts_used']?.toString().trim().isNotEmpty ?? false))
        'قطع التبديل: ${meta['parts_used']}',
      if ((meta['completion_date']?.toString().trim().isNotEmpty ?? false))
        'تاريخ الإنجاز: ${meta['completion_date']}',
      if ((meta['service_provider']?.toString().trim().isNotEmpty ?? false))
        'مركز الصيانة: ${meta['service_provider']}',
      if ((meta['invoice_reference']?.toString().trim().isNotEmpty ?? false))
        'الفاتورة / أمر العمل: ${meta['invoice_reference']}',
      if ((meta['failure_category']?.toString().trim().isNotEmpty ?? false))
        'تصنيف العطل: ${meta['failure_category']}',
      if ((meta['labor_cost']?.toString().trim().isNotEmpty ?? false))
        'أجور الصيانة: ${meta['labor_cost']} ${_value(meta['currency'])}',
      if ((meta['parts_cost']?.toString().trim().isNotEmpty ?? false))
        'تكلفة القطع: ${meta['parts_cost']} ${_value(meta['currency'])}',
      if ((meta['downtime_hours']?.toString().trim().isNotEmpty ?? false))
        'مدة التوقف بالساعات: ${meta['downtime_hours']}',
      if ((meta['warranty_action']?.toString().trim().isNotEmpty ?? false))
        'إجراء الضمان: ${meta['warranty_action']}',
      if ((meta['next_maintenance_date']?.toString().trim().isNotEmpty ?? false))
        'الصيانة القادمة: ${meta['next_maintenance_date']}',
      if ((meta['notes']?.toString().trim().isNotEmpty ?? false))
        'ملاحظات: ${meta['notes']}',
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        leading: CircleAvatar(
          backgroundColor: _statusColor(status).withOpacity(.12),
          child: Icon(Icons.build_circle_outlined, color: _statusColor(status)),
        ),
        title: Text(
          '${_value(ticket['ticket_number'])} — ${_deviceName(ticket['device_id'])}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Chip(
                label: Text(status),
                visualDensity: VisualDensity.compact,
                backgroundColor: _statusColor(status).withOpacity(.12),
              ),
              Text('بلاغ: ${_value(ticket['report_date'])}'),
            ],
          ),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final detail in details)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: SelectableText(detail),
                  ),
                if (_canOperate)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: OutlinedButton.icon(
                      onPressed: () => _edit(ticket),
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('تحديث الطلب'),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final openCount = _tickets.where((t) => t['status'] == 'مفتوح').length;
    final workingCount = _tickets.where((t) => t['status'] == 'قيد العمل').length;
    final waitingCount = _tickets.where((t) => t['status'] == 'بانتظار قطع').length;
    final completedCount = _tickets.where((t) =>
        t['status'] == 'مكتمل' || t['status'] == 'مغلق').length;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'إدارة الصيانة',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                IconButton(
                  tooltip: 'تحديث السجلات',
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                ),
                if (_canOperate)
                  FilledButton.icon(
                    onPressed: () => _edit(),
                    icon: const Icon(Icons.add),
                    label: const Text('فتح طلب صيانة'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _counter('البلاغات المفتوحة', openCount, Icons.mark_email_unread_outlined),
                _counter('قيد الإصلاح', workingCount, Icons.handyman_outlined),
                _counter('بانتظار قطع', waitingCount, Icons.inventory_outlined),
                _counter('مكتملة / مغلقة', completedCount, Icons.task_alt),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _search,
              decoration: InputDecoration(
                labelText: 'بحث برقم الطلب أو الجهاز أو الفني أو وصف العطل', hintText: assetFlowFieldHint('بحث برقم الطلب أو الجهاز أو الفني أو وصف العطل'),
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _visibleTickets.isEmpty
                      ? const Center(child: Text('لا توجد طلبات صيانة مطابقة.'))
                      : ListView.builder(
                          itemCount: _visibleTickets.length,
                          itemBuilder: (context, index) => _ticketCard(_visibleTickets[index]),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _counter(String label, int value, IconData icon) {
    return SizedBox(
      width: 190,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(icon, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value.toString(),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    Text(label),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
