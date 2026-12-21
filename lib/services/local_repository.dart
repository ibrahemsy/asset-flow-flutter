import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

/// Typed-table boundary for local-only feature services.
/// All dynamic table names are allow-listed to prevent SQL identifier injection.
class LocalRepository {
  LocalRepository({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();

  static const Map<String, Set<String>> _allowedColumns = {
    'employees': {'employee_number','full_name','national_id','department','department_id','job_title','mobile_phone','office_phone','phone','email','status','data_json'},
    'devices': {
      'asset_number','barcode','serial_number','name','category','status',
      'location','assigned_employee','data_json',
    },
    'custody_cards': {'card_number','employee_name','status','data_json'},
    'movements': {'reference_number','type','device_id','date','data_json'},
    'maintenance_tickets': {
      'ticket_number','device_id','status','report_date','data_json',
    },
    'phone_directory': {'phone_number','employee_name','data_json'},
    'telecom_networks': {'name','type','data_json'},
    'network_switches': {'switch_number','name','ports_count','data_json'},
    'pending_requests': {
      'request_type','entity_type','entity_id','requested_by','status',
      'reviewed_by','reviewed_at','data_json',
    },
  };

  Future<List<Map<String, Object?>>> all(
    String table, {
    required String actorId,
    required String actorUsername,
  }) async {
    _checkTable(table);
    final db = await _database.database;
    return db.transaction((txn) async {
      if (table == 'pending_requests') {
        await _requireDirector(txn, actorId: actorId, actorUsername: actorUsername);
      } else {
        await _requireActiveUser(txn, actorId: actorId, actorUsername: actorUsername);
      }
      return txn.query(table, orderBy: 'rowid DESC');
    });
  }

  Future<List<Map<String, Object?>>> auditLogs({
    int limit = 500,
    String? actorId,
    String? actorUsername,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireDirector(
        txn,
        actorId: actorId,
        actorUsername: actorUsername,
      );
      return txn.query(
        'audit_logs',
        orderBy: 'created_at DESC',
        limit: limit.clamp(1, 2000).toInt(),
      );
    });
  }

  Future<Map<String, Object?>?> byId(
    String table,
    String id, {
    required String actorId,
    required String actorUsername,
  }) async {
    _checkTable(table);
    final db = await _database.database;
    return db.transaction((txn) async {
      if (table == 'pending_requests') {
        await _requireDirector(txn, actorId: actorId, actorUsername: actorUsername);
      } else {
        await _requireActiveUser(txn, actorId: actorId, actorUsername: actorUsername);
      }
      final rows = await txn.query(
        table,
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      return rows.isEmpty ? null : rows.first;
    });
  }

  Future<void> _requireActiveUser(
    DatabaseExecutor executor, {
    required String actorId,
    required String actorUsername,
  }) async {
    final rows = await executor.query(
      'app_users',
      columns: ['id'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('الحساب غير نشط أو لا يطابق المستخدم المسجل.');
    }
  }

  Future<void> _requireDirector(
    DatabaseExecutor executor, {
    String? actorId,
    String? actorUsername,
  }) async {
    if (actorId == null || actorUsername == null) {
      throw StateError('قراءة سجل التدقيق وطلبات الموافقة تتطلب حساب مدير نشط.');
    }
    final rows = await executor.query(
      'app_users',
      columns: ['id'],
      where: "id = ? AND username = ? COLLATE NOCASE AND role = 'director' AND is_active = 1",
      whereArgs: [actorId, actorUsername],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('قراءة سجل التدقيق وطلبات الموافقة تتطلب حساب مدير نشط.');
    }
  }

  Future<void> save(
    String table, {
    required String id,
    required Map<String, Object?> values,
    required String actorId,
    required String actorUsername,
  }) async {
    final columns = _checkTable(table);
    if (table == 'movements') throw StateError('سجل الحركات لا يقبل الكتابة العامة؛ تُنشأ الحركات حصراً من خدمة العهدة.');
    if (values.keys.any((key) => !columns.contains(key))) {
      throw ArgumentError('تحتوي البيانات على حقول غير مسموح بها.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, actorUsername: actorUsername, table: table);
      final existing = await txn.query(
        table,
        columns: table == 'devices'
            ? ['id', 'assigned_employee', 'status']
            : table == 'network_switches'
                ? ['id', 'ports_count']
                : table == 'employees'
                    ? ['id', 'department', 'department_id']
                    : ['id'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (table == 'employees') {
        if (existing.isNotEmpty) {
          final currentDepartment = existing.first['department']?.toString().trim() ?? '';
          final currentDepartmentId = existing.first['department_id']?.toString();
          final requestedDepartment = values.containsKey('department')
              ? values['department']?.toString().trim() ?? ''
              : currentDepartment;
          final requestedDepartmentId = values.containsKey('department_id')
              ? values['department_id']?.toString()
              : currentDepartmentId;
          if (requestedDepartment != currentDepartment ||
              requestedDepartmentId != currentDepartmentId) {
            throw StateError('تغيير قسم الموظف يجب أن يتم عبر عملية نقل القسم حتى يُسجّل في سجل التنقلات.');
          }
        } else {
          final rawDepartmentId = values['department_id']?.toString().trim();
          final providedName = values['department']?.toString().trim() ?? '';
          if (rawDepartmentId == null || rawDepartmentId.isEmpty) {
            if (providedName.isNotEmpty) {
              throw StateError('اختر القسم من القائمة المعتمدة حتى يُحفظ معرّف القسم الصحيح.');
            }
          } else {
            final departments = await txn.query(
              'departments',
              columns: ['name'],
              where: 'id = ? AND is_active = 1',
              whereArgs: [rawDepartmentId],
              limit: 1,
            );
            if (departments.isEmpty) {
              throw StateError('القسم المحدد غير موجود أو غير نشط.');
            }
            final departmentName = departments.single['name']?.toString().trim() ?? '';
            if (providedName.toLowerCase() != departmentName.toLowerCase()) {
              throw StateError('اسم القسم لا يطابق القسم المحدد.');
            }
          }
        }
      }
      if (table == 'network_switches') {
        final rawCount = values.containsKey('ports_count') ? values['ports_count'] : (existing.isEmpty ? null : existing.first['ports_count']);
        if (rawCount is! int || rawCount < 1 || rawCount > 4096) {
          throw ArgumentError('عدد منافذ السويتش يجب أن يكون بين 1 و4096.');
        }
        if (existing.isNotEmpty) {
          final registeredPorts = await txn.query(
            'network_switch_ports',
            columns: ['port_number'],
            where: 'switch_id = ?',
            whereArgs: [id],
            orderBy: 'port_number DESC',
            limit: 1,
          );
          if (registeredPorts.isNotEmpty &&
              (registeredPorts.first['port_number'] as num).toInt() > rawCount) {
            throw StateError('لا يمكن تقليل عدد المنافذ إلى أقل من أعلى منفذ مسجل؛ احذف سجل المنافذ الفارغة أولاً.');
          }
        }
      }
      if (table == 'devices') {
        final requestedEmployee = values.containsKey('assigned_employee')
            ? values['assigned_employee']?.toString().trim()
            : existing.isEmpty ? null : existing.first['assigned_employee']?.toString().trim();
        final requestedStatus = values.containsKey('status')
            ? values['status']?.toString().trim()
            : existing.isEmpty ? null : existing.first['status']?.toString().trim();
        if (existing.isEmpty) {
          if ((requestedEmployee?.isNotEmpty ?? false) || requestedStatus != 'متاح') {
            throw StateError('يجب إنشاء الأصل بحالة متاح ودون مستلم؛ استخدم محضر العهدة لتغيير الحيازة.');
          }
        } else if ((values.containsKey('assigned_employee') &&
                requestedEmployee != existing.first['assigned_employee']?.toString().trim()) ||
            (values.containsKey('status') &&
                requestedStatus != existing.first['status']?.toString().trim())) {
          throw StateError('لا يمكن تعديل المستلم أو حالة الحيازة من شاشة بيانات الأصل؛ استخدم عمليات العهدة والصيانة المخصصة.');
        }
      }
      final row = <String, Object?>{...values, 'id': id};
      if (table == 'employees' || table == 'devices' ||
          table == 'custody_cards' || table == 'phone_directory' ||
          table == 'telecom_networks' || table == 'network_switches') {
        row['updated_at'] = now;
      }
      if (existing.isEmpty) {
        row['created_at'] = now;
        await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
      } else {
        row.remove('created_at');
        await txn.update(table, row, where: 'id = ?', whereArgs: [id]);
      }
      await _audit(txn, actorId, actorUsername, 'save', table, id, values);
    });
  }

  Future<void> delete(
    String table, {
    required String id,
    required String actorId,
    required String actorUsername,
  }) async {
    _checkTable(table);
    if (table == 'movements') throw StateError('سجل الحركات محفوظ للتدقيق ولا يمكن حذفه من المستودع العام.');
    if (table == 'network_switches') throw StateError('حذف السويتشات يجب أن يمر عبر خدمة الشبكة للتحقق من المنافذ المرتبطة.');
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, actorUsername: actorUsername, table: table);
      if (table == 'employees') {
        final employee = await txn.query(
          'employees',
          columns: ['id', 'full_name'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (employee.isNotEmpty) {
          final employeeName = employee.first['full_name']?.toString().trim() ?? '';
          final assignedDevices = await txn.query(
            'devices',
            columns: ['id'],
            where: 'assigned_employee_id = ? OR '
                '(assigned_employee_id IS NULL AND trim(assigned_employee) = ?)',
            whereArgs: [id, employeeName],
            limit: 1,
          );
          final assignedAccessories = await txn.query(
            'asset_accessories',
            columns: ['id'],
            where: 'assigned_employee_id = ? OR '
                '(assigned_employee_id IS NULL AND trim(assigned_employee) = ?)',
            whereArgs: [id, employeeName],
            limit: 1,
          );
          final assignedSerialStock = await txn.query(
            'stock_item_serials',
            columns: ['id'],
            where: 'assigned_employee_id = ? OR '
                '(assigned_employee_id IS NULL AND trim(assigned_employee) = ?)',
            whereArgs: [id, employeeName],
            limit: 1,
          );
          if (assignedDevices.isNotEmpty ||
              assignedAccessories.isNotEmpty ||
              assignedSerialStock.isNotEmpty) {
            throw StateError('لا يمكن حذف موظف ما زالت أجهزة أو ملحقات أو قطع تسلسلية مسجلة بعهدته.');
          }
        }
      }
      if (table == 'devices') {
        final rows = await txn.query('devices',
            columns: ['assigned_employee', 'status'],
            where: 'id = ?', whereArgs: [id], limit: 1);
        if (rows.isNotEmpty) {
          final assigned = rows.first['assigned_employee']?.toString().trim() ?? '';
          final status = rows.first['status']?.toString().trim() ?? '';
          // Fail closed: an empty assignee alone is not proof that the asset
          // is available. Legacy or inconsistent custody states must not be
          // deleted through the generic inventory screen.
          if (assigned.isNotEmpty || status != 'متاح') {
            throw StateError('لا يمكن حذف جهاز إلا إذا كان متاحاً وغير مسلّم؛ أكمل الإرجاع أو التسوية أولاً.');
          }
        }
      }
      final count = await txn.delete(table, where: 'id = ?', whereArgs: [id]);
      if (count > 0) await _audit(txn, actorId, actorUsername, 'delete', table, id, {});
    });
  }

  Future<void> _requireOperator(
    Transaction txn, {
    required String actorId,
    required String actorUsername,
    required String table,
  }) async {
    final rows = await txn.query(
      'app_users',
      columns: ['username', 'role'],
      where: 'id = ? AND is_active = 1',
      whereArgs: [actorId],
      limit: 1,
    );
    if (rows.isEmpty || rows.first['username'] != actorUsername) {
      throw StateError('الحساب غير نشط أو لا يطابق المستخدم المسجل.');
    }
    final role = rows.first['role']?.toString();
    if (role != 'director' && role != 'technician') {
      throw StateError('ليس لديك صلاحية تنفيذ عمليات التعديل.');
    }
    if (table == 'pending_requests' && role != 'director') {
      throw StateError('اعتماد الطلبات متاح لمدير النظام فقط.');
    }
  }

  Future<void> _audit(
    Transaction txn,
    String actorId,
    String username,
    String action,
    String entity,
    String entityId,
    Map<String, Object?> details,
  ) async {
    await txn.insert('audit_logs', {
      'id': _uuid.v4(),
      'user_id': actorId,
      'username': username,
      'action': action,
      'entity_type': entity,
      'entity_id': entityId,
      'details_json': jsonEncode(details),
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Set<String> _checkTable(String table) {
    final columns = _allowedColumns[table];
    if (columns == null) throw ArgumentError('الجدول غير مسموح: $table');
    return columns;
  }
}
