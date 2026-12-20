import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

/// Local approval queue. The request payload and the approved data mutation
/// are committed in the same SQLite transaction.
class LocalApprovalService {
  LocalApprovalService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();

  static const Map<String, Set<String>> _columns = {
    'employees': {'employee_number','full_name','department','department_id','job_title','phone','email','status','data_json'},
    'devices': {'asset_number','barcode','serial_number','name','category','status','location','assigned_employee','data_json'},
    'custody_cards': {'card_number','employee_name','status','data_json'},
    'maintenance_tickets': {'ticket_number','device_id','status','report_date','data_json'},
    'phone_directory': {'phone_number','employee_name','data_json'},
    'telecom_networks': {'name','type','data_json'},
    'network_switches': {'switch_number','name','ports_count','data_json'},
  };

  static const Map<String, Set<String>> _requiredColumns = {
    'employees': {'employee_number','full_name','status'},
    'devices': {'name'},
    'custody_cards': {'card_number','employee_name','status'},
    'maintenance_tickets': {'status','report_date'},
    'phone_directory': {'phone_number','employee_name'},
    'telecom_networks': {'name'},
    'network_switches': {'switch_number','name','ports_count'},
  };

  void _validateValues(String table, Map<String, Object?> values) {
    final allowed = _columns[table];
    if (allowed == null || values.isEmpty || values.keys.any((key) => !allowed.contains(key))) {
      throw ArgumentError('بيانات الطلب تحتوي حقولاً غير مسموح بها أو فارغة.');
    }
    for (final column in _requiredColumns[table] ?? const <String>{}) {
      final value = values[column];
      if (value == null || value.toString().trim().isEmpty) {
        throw ArgumentError('الحقل المطلوب غير موجود: $column');
      }
    }
    if (table == 'network_switches' &&
        (values['ports_count'] is! int || (values['ports_count'] as int) < 1 || (values['ports_count'] as int) > 4096)) {
      throw ArgumentError('عدد منافذ السويتش يجب أن يكون بين 1 و4096.');
    }
  }

  Future<String> submit({
    required String actorId,
    required String actorUsername,
    required String table,
    required String action,
    required String entityId,
    Map<String, Object?> values = const {},
    String details = '',
  }) async {
    final allowed = _columns[table];
    if (allowed == null) throw ArgumentError('نوع السجل غير مسموح لطلبات الموافقة.');
    if (action != 'upsert' && action != 'delete') {
      throw ArgumentError('نوع الطلب غير صالح.');
    }
    if (action == 'upsert') _validateValues(table, values);
    if (entityId.trim().isEmpty) throw ArgumentError('معرّف السجل مطلوب.');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final id = _uuid.v4();
    await db.transaction((txn) async {
      final users = await txn.query('app_users',
        columns: ['username','role'], where: 'id = ? AND is_active = 1',
        whereArgs: [actorId], limit: 1);
      if (users.isEmpty || users.first['username'] != actorUsername) {
        throw StateError('الحساب غير نشط أو لا يطابق المستخدم المسجل.');
      }
      await txn.insert('pending_requests', {
        'id': id,
        'request_type': action,
        'entity_type': table,
        'entity_id': entityId,
        'requested_by': actorId,
        'status': 'pending',
        'data_json': jsonEncode({'action': action, 'table': table, 'values': values, 'details': details}),
        'created_at': now,
      });
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'user_id': actorId, 'username': actorUsername,
        'action': 'submit_approval_request', 'entity_type': table,
        'entity_id': entityId, 'details_json': jsonEncode({'request_id': id, 'action': action, 'details': details}),
        'created_at': now,
      });
    });
    return id;
  }

  Future<void> review({
    required String requestId,
    required String administratorId,
    required String administratorUsername,
    required bool approve,
    String reason = '',
  }) async {
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final admins = await txn.query('app_users',
        columns: ['username'], where: "id = ? AND role = 'director' AND is_active = 1",
        whereArgs: [administratorId], limit: 1);
      if (admins.isEmpty || admins.first['username'] != administratorUsername) {
        throw StateError('اعتماد الطلبات يتطلب حساب مدير محلي نشط.');
      }
      final rows = await txn.query('pending_requests',
        where: "id = ? AND status = 'pending'", whereArgs: [requestId], limit: 1);
      if (rows.isEmpty) throw StateError('الطلب غير موجود أو تمت مراجعته مسبقاً.');
      final request = rows.first;
      final payload = jsonDecode(request['data_json']?.toString() ?? '{}');
      if (payload is! Map) throw StateError('بيانات الطلب تالفة.');
      final table = request['entity_type']?.toString() ?? '';
      if (payload['table'] != table) throw StateError('نوع السجل في حمولة الطلب لا يطابق سجل الموافقات.');
      final allowed = _columns[table];
      if (allowed == null) throw StateError('نوع السجل في الطلب غير مسموح.');
      final action = payload['action']?.toString();
      final entityId = request['entity_id']?.toString() ?? '';
      if ((action != 'upsert' && action != 'delete') ||
          request['request_type']?.toString() != action ||
          entityId.trim().isEmpty) {
        throw StateError('بيانات الإجراء أو معرّف السجل غير متطابقة.');
      }
      if (action == 'upsert') {
        final rawValues = payload['values'];
        if (rawValues is! Map) throw StateError('بيانات التعديل غير صالحة.');
        try {
          _validateValues(table, Map<String, Object?>.from(rawValues));
        } catch (error) {
          throw StateError('تعذر اعتماد البيانات: $error');
        }
      }
      if (approve) {
        if (action == 'delete') {
          if (table == 'network_switches') {
            final linkedPorts = await txn.query(
              'network_switch_ports',
              columns: ['id'],
              where: 'switch_id = ? AND device_id IS NOT NULL',
              whereArgs: [entityId],
              limit: 1,
            );
            if (linkedPorts.isNotEmpty) {
              throw StateError('لا يمكن اعتماد حذف السويتش قبل إلغاء ربط الأجهزة من منافذه.');
            }
          }
          if (table == 'employees') {
            final employee = await txn.query(
              'employees',
              columns: ['full_name'],
              where: 'id = ?',
              whereArgs: [entityId],
              limit: 1,
            );
            if (employee.isNotEmpty) {
              final assigned = await txn.query(
                'devices',
                columns: ['id'],
                where: 'trim(assigned_employee) = ?',
                whereArgs: [employee.first['full_name']],
                limit: 1,
              );
              if (assigned.isNotEmpty) {
                throw StateError('لا يمكن اعتماد حذف موظف ما زالت أجهزة مسجلة بعهدته.');
              }
            }
          }
          if (table == 'devices') {
            final devices = await txn.query('devices',
                columns: ['assigned_employee', 'status'],
                where: 'id = ?', whereArgs: [entityId], limit: 1);
            if (devices.isNotEmpty) {
              final assigned = devices.first['assigned_employee']?.toString().trim() ?? '';
              final status = devices.first['status']?.toString().trim() ?? '';
              // A blank assignee is not sufficient evidence of availability.
              // Require an explicit available state before an approved delete.
              if (assigned.isNotEmpty || status != 'متاح') {
                throw StateError('لا يمكن حذف جهاز إلا إذا كان متاحاً وغير مسلّم؛ أكمل الإرجاع أو التسوية أولاً.');
              }
            }
          }
          await txn.delete(table, where: 'id = ?', whereArgs: [entityId]);
        } else if (action == 'upsert') {
          final rawValues = payload['values'];
          if (rawValues is! Map || rawValues.keys.any((k) => !allowed.contains(k.toString()))) {
            throw StateError('حقول الطلب غير صالحة.');
          }
          final values = Map<String, Object?>.from(rawValues);
          final exists = await txn.query(
            table,
            columns: table == 'devices'
                ? ['id', 'assigned_employee', 'status']
                : table == 'network_switches'
                    ? ['id', 'ports_count']
                    : table == 'employees'
                        ? ['id', 'department']
                        : ['id'],
            where: 'id = ?',
            whereArgs: [entityId],
            limit: 1,
          );
          if (table == 'employees' && exists.isNotEmpty && values.containsKey('department') && values['department']?.toString().trim() != exists.first['department']?.toString().trim()) {
            throw StateError('تغيير قسم الموظف يجب أن يتم عبر عملية نقل القسم حتى يُسجّل في سجل التنقلات.');
          }
          if (table == 'network_switches') {
            final requestedCount = values.containsKey('ports_count')
                ? values['ports_count']
                : exists.isEmpty ? null : exists.first['ports_count'];
            if (requestedCount is! int || requestedCount < 1 || requestedCount > 4096) {
              throw StateError('عدد منافذ السويتش يجب أن يكون بين 1 و4096.');
            }
            if (exists.isNotEmpty) {
              final registeredPorts = await txn.query(
                'network_switch_ports',
                columns: ['port_number'],
                where: 'switch_id = ?',
                whereArgs: [entityId],
                orderBy: 'port_number DESC',
                limit: 1,
              );
              if (registeredPorts.isNotEmpty &&
                  (registeredPorts.first['port_number'] as num).toInt() > requestedCount) {
                throw StateError('لا يمكن تقليل عدد المنافذ إلى أقل من أعلى منفذ مسجل.');
              }
            }
          }
          if (table == 'devices') {
            final requestedEmployee = values.containsKey('assigned_employee')
                ? values['assigned_employee']?.toString().trim()
                : exists.isEmpty ? null : exists.first['assigned_employee']?.toString().trim();
            final requestedStatus = values.containsKey('status')
                ? values['status']?.toString().trim()
                : exists.isEmpty ? null : exists.first['status']?.toString().trim();
            if (exists.isEmpty) {
              if ((requestedEmployee?.isNotEmpty ?? false) || requestedStatus != 'متاح') {
                throw StateError('لا يمكن إنشاء جهاز بعهدة مسبقة أو بحالة غير متاح عبر طلب الموافقة.');
              }
            } else if ((values.containsKey('assigned_employee') &&
                    requestedEmployee != exists.first['assigned_employee']?.toString().trim()) ||
                (values.containsKey('status') &&
                    requestedStatus != exists.first['status']?.toString().trim())) {
              throw StateError('تغيير الحيازة أو حالة الأصل يتطلب محضر عهدة معتمداً.');
            }
          }
          final row = <String, Object?>{...values, 'id': entityId};
          if (table == 'devices' || table == 'custody_cards' || table == 'phone_directory' ||
              table == 'telecom_networks' || table == 'network_switches') {
            row['updated_at'] = now;
          }
          if (exists.isEmpty) {
            row['created_at'] = now;
            await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
          } else {
            row.remove('created_at');
            await txn.update(table, row, where: 'id = ?', whereArgs: [entityId]);
          }
        } else {
          throw StateError('إجراء الطلب غير معروف.');
        }
      }
      await txn.update('pending_requests', {
        'status': approve ? 'approved' : 'rejected',
        'reviewed_by': administratorId,
        'reviewed_at': now,
        'data_json': jsonEncode({...Map<String, dynamic>.from(payload), 'review_reason': reason.trim()}),
      }, where: 'id = ?', whereArgs: [requestId]);
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'user_id': administratorId, 'username': administratorUsername,
        'action': approve ? 'approve_request' : 'reject_request',
        'entity_type': table, 'entity_id': entityId,
        'details_json': jsonEncode({'request_id': requestId, 'reason': reason.trim()}),
        'created_at': now,
      });
    });
  }
}
