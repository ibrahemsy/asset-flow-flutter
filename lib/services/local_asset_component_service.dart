import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

/// Internal, replaceable parts installed inside a registered asset.
class LocalAssetComponentService {
  LocalAssetComponentService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();

  static const componentTypes = <String>[
    'RAM', 'HDD', 'SSD', 'NVMe', 'CPU', 'GPU',
    'كرت صوت', 'كرت شبكة', 'كرت Wi-Fi', 'اللوحة الأم',
    'مروحة', 'مشتت حراري', 'مزود طاقة', 'بطارية لابتوب',
    'بطارية CMOS', 'شاحن', 'محول طاقة', 'قاعدة تبريد',
    'Docking Station', 'BIOS/UEFI', 'وحدة تخزين', 'أخرى',
  ];

  Future<List<Map<String, Object?>>> components({
    String? deviceId,
    String? status,
    String? componentType,
    required String actorId,
    required String actorUsername,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final where = <String>[];
      final args = <Object?>[];
      if (deviceId != null) { where.add('device_id = ?'); args.add(deviceId); }
      if (status != null) { where.add('status = ?'); args.add(status); }
      if (componentType != null) { where.add('component_type = ?'); args.add(componentType); }
      return txn.query('device_components',
        where: where.isEmpty ? null : where.join(' AND '),
        whereArgs: args.isEmpty ? null : args,
        orderBy: 'created_at DESC');
    });
  }

  Future<List<Map<String, Object?>>> history(
    String componentId, {
    required String actorId,
    required String actorUsername,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      return txn.query('device_component_movements',
        where: 'component_id = ?', whereArgs: [componentId],
        orderBy: 'created_at DESC');
    });
  }

  Future<void> register({
    required String id,
    required String number,
    required String deviceId,
    required String componentType,
    required String name,
    required String actorId,
    required String actorUsername,
    String? manufacturer,
    String? model,
    String? serialNumber,
    String? partNumber,
    Map<String, Object?> specifications = const {},
    String reason = 'تسجيل قطعة',
  }) async {
    _validateReason(reason);
    if (number.trim().isEmpty || name.trim().isEmpty || componentType.trim().isEmpty) {
      throw ArgumentError('رقم القطعة واسمها ونوعها مطلوبة.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      await _requireDevice(txn, deviceId);
      await txn.insert('device_components', {
        'id': id, 'component_number': number.trim(), 'device_id': deviceId,
        'component_type': componentType.trim(), 'name': name.trim(),
        'manufacturer': manufacturer?.trim(), 'model': model?.trim(),
        'serial_number': serialNumber?.trim(), 'part_number': partNumber?.trim(),
        'specifications_json': jsonEncode(specifications), 'condition': 'سليم',
        'status': 'in_stock', 'installed_at': null, 'removed_at': null,
        'created_at': now, 'updated_at': now,
      });
      await _movement(txn, id: id, number: number, deviceId: deviceId,
        type: 'register', fromStatus: null, toStatus: 'in_stock',
        actorId: actorId, actorUsername: actorUsername, reason: reason, now: now);
    });
  }

  Future<String> install({
    required String componentId,
    required String actorId,
    required String actorUsername,
    required String reason,
  }) => _changeStatus(componentId: componentId, actorId: actorId,
    actorUsername: actorUsername, reason: reason, expected: {'in_stock','removed'},
    next: 'installed', type: 'install');

  Future<String> remove({
    required String componentId,
    required String actorId,
    required String actorUsername,
    required String reason,
    String condition = 'سليم',
  }) async {
    if (!{'سليم','يحتاج فحص','متضرر','تالف'}.contains(condition)) {
      throw ArgumentError('حالة القطعة بعد الفك غير صحيحة.');
    }
    final status = condition == 'تالف' ? 'damaged' :
      condition == 'متضرر' || condition == 'يحتاج فحص' ? 'maintenance' : 'in_stock';
    return _changeStatus(componentId: componentId, actorId: actorId,
      actorUsername: actorUsername, reason: reason, expected: {'installed'},
      next: status, type: 'remove', condition: condition);
  }

  /// Removes the old part and installs the replacement as one SQLite transaction.
  Future<String> replace({
    required String oldComponentId,
    required String newComponentId,
    required String actorId,
    required String actorUsername,
    required String reason,
    String oldCondition = 'سليم',
  }) async {
    _validateReason(reason);
    if (oldComponentId == newComponentId) throw ArgumentError('اختر قطعتين مختلفتين.');
    if (!{'سليم','يحتاج فحص','متضرر','تالف'}.contains(oldCondition)) {
      throw ArgumentError('حالة القطعة القديمة غير صحيحة.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final old = await _component(txn, oldComponentId);
      final fresh = await _component(txn, newComponentId);
      if (old['status'] != 'installed') throw StateError('القطعة القديمة ليست مركبة.');
      if (fresh['status'] != 'in_stock' && fresh['status'] != 'removed') {
        throw StateError('القطعة البديلة ليست متاحة للتركيب.');
      }
      if (old['device_id'] != fresh['device_id']) {
        throw StateError('يجب أن تكون القطعتان مسجلتين على الأصل نفسه.');
      }
      final oldStatus = oldCondition == 'تالف' ? 'damaged' :
        oldCondition == 'متضرر' || oldCondition == 'يحتاج فحص' ? 'maintenance' : 'in_stock';
      await txn.update('device_components', {
        'status': oldStatus, 'condition': oldCondition, 'removed_at': now, 'updated_at': now,
      }, where: 'id = ?', whereArgs: [oldComponentId]);
      await txn.update('device_components', {
        'status': 'installed', 'condition': 'سليم', 'installed_at': now,
        'removed_at': null, 'updated_at': now,
      }, where: 'id = ?', whereArgs: [newComponentId]);
      final movementNumber = _number();
      await _movement(txn, id: oldComponentId, number: movementNumber,
        deviceId: old['device_id'].toString(), type: 'replace',
        fromStatus: 'installed', toStatus: oldStatus, actorId: actorId,
        actorUsername: actorUsername, reason: reason, now: now,
        relatedComponentId: newComponentId, extra: {'side':'removed','condition':oldCondition});
      await _movement(txn, id: newComponentId, number: movementNumber,
        deviceId: fresh['device_id'].toString(), type: 'replace',
        fromStatus: fresh['status'].toString(), toStatus: 'installed',
        actorId: actorId, actorUsername: actorUsername, reason: reason, now: now,
        relatedComponentId: oldComponentId, extra: {'side':'installed'});
      return movementNumber;
    });
  }

  Future<String> _changeStatus({
    required String componentId, required String actorId,
    required String actorUsername, required String reason,
    required Set<String> expected, required String next, required String type,
    String? condition,
  }) async {
    _validateReason(reason);
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final component = await _component(txn, componentId);
      final old = component['status'].toString();
      if (!expected.contains(old)) throw StateError('حالة القطعة الحالية لا تسمح بهذه العملية.');
      await txn.update('device_components', {
        'status': next, if (condition != null) 'condition': condition,
        'installed_at': type == 'install' ? now : component['installed_at'],
        'removed_at': type == 'remove' ? now : type == 'install' ? null : component['removed_at'],
        'updated_at': now,
      }, where: 'id = ?', whereArgs: [componentId]);
      final number = _number();
      await _movement(txn, id: componentId, number: number,
        deviceId: component['device_id'].toString(), type: type,
        fromStatus: old, toStatus: next, actorId: actorId,
        actorUsername: actorUsername, reason: reason, now: now,
        extra: condition == null ? const {} : {'condition':condition});
      return number;
    });
  }

  Future<Map<String,Object?>> _component(Transaction txn, String id) async {
    final rows = await txn.query('device_components', where:'id = ?', whereArgs:[id], limit:1);
    if (rows.isEmpty) throw StateError('القطعة غير موجودة.');
    return rows.first;
  }

  Future<void> _requireDevice(Transaction txn, String id) async {
    final rows = await txn.query('devices', columns:['id'], where:'id = ?', whereArgs:[id], limit:1);
    if (rows.isEmpty) throw StateError('الأصل غير موجود.');
  }

  Future<void> _requireOperator(Transaction txn, String id, String username) async {
    final rows = await txn.query('app_users', columns:['username','role'],
      where:'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs:[id,username], limit:1);
    if (rows.isEmpty || !{'director','technician'}.contains(rows.first['role'])) {
      throw StateError('إدارة المكونات تتطلب حساب مدير أو فني نشط.');
    }
  }

  Future<void> _movement(Transaction txn, {
    required String id, required String number, required String deviceId,
    required String type, required String? fromStatus, required String? toStatus,
    required String actorId, required String actorUsername,
    required String reason, required String now,
    String? relatedComponentId, Map<String,Object?> extra = const {},
  }) async {
    await txn.insert('device_component_movements', {
      'id':_uuid.v4(), 'movement_number':number, 'component_id':id,
      'device_id':deviceId, 'movement_type':type, 'from_status':fromStatus,
      'to_status':toStatus, 'reason':reason.trim(), 'actor_id':actorId,
      'actor_username':actorUsername, 'related_component_id':relatedComponentId,
      'data_json':jsonEncode(extra), 'created_at':now,
    });
    await txn.insert('audit_logs', {
      'id':_uuid.v4(), 'user_id':actorId, 'username':actorUsername,
      'action':'device_component_$type', 'entity_type':'device_components',
      'entity_id':id, 'details_json':jsonEncode({
        'movement_number':number,'reason':reason,'from_status':fromStatus,
        'to_status':toStatus,'related_component_id':relatedComponentId,...extra,
      }), 'created_at':now,
    });
  }

  void _validateReason(String reason) {
    if (reason.trim().isEmpty) throw ArgumentError('سبب العملية مطلوب.');
  }

  String _number() => 'CMP-${DateTime.now().toUtc().microsecondsSinceEpoch}';
}

/// Maintains departments and an append-only history of employee transfers.
class LocalDepartmentService {
  LocalDepartmentService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();

  Future<List<Map<String,Object?>>> departments({
    bool activeOnly = true,
    required String actorId,
    required String actorUsername,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireActiveDepartmentReader(txn, actorId, actorUsername);
      return txn.query(
        'departments',
        where: activeOnly ? 'is_active = 1' : null,
        orderBy: 'name COLLATE NOCASE',
      );
    });
  }

  Future<List<Map<String,Object?>>> employeeHistory(
    String employeeId, {
    required String actorId,
    required String actorUsername,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireActiveDepartmentReader(txn, actorId, actorUsername);
      return txn.query(
        'employee_department_movements',
        where: 'employee_id = ?',
        whereArgs: [employeeId],
        orderBy: 'effective_date DESC, created_at DESC',
      );
    });
  }

  Future<void> _requireActiveDepartmentReader(
    Transaction txn,
    String actorId,
    String actorUsername,
  ) async {
    final rows = await txn.query(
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

  Future<void> createDepartment({
    required String id,
    required String code,
    required String name,
    required String actorId,
    required String actorUsername,
  }) async {
    if (code.trim().isEmpty || name.trim().isEmpty) {
      throw ArgumentError('رمز القسم واسمه مطلوبان.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final actor = await txn.query(
        'app_users',
        columns: ['id'],
        where: "id = ? AND username = ? COLLATE NOCASE AND role = 'director' AND is_active = 1",
        whereArgs: [actorId, actorUsername],
        limit: 1,
      );
      if (actor.isEmpty) {
        throw StateError('إنشاء الأقسام يتطلب حساب مدير نظام نشط.');
      }
      await txn.insert('departments', {
        'id': id,
        'code': code.trim(),
        'name': name.trim(),
        'created_at': now,
        'updated_at': now,
      });
      await txn.insert('audit_logs', {
        'id': _uuid.v4(),
        'user_id': actorId,
        'username': actorUsername,
        'action': 'create_department',
        'entity_type': 'departments',
        'entity_id': id,
        'details_json': jsonEncode({'code': code.trim(), 'name': name.trim()}),
        'created_at': now,
      });
    });
  }

  Future<String> transferEmployee({
    required String employeeId,
    required String destinationDepartmentId,
    required String actorId,
    required String actorUsername,
    required String reason,
    DateTime? effectiveDate,
  }) async {
    if(reason.trim().isEmpty) throw ArgumentError('سبب نقل الموظف مطلوب.');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final actor = await txn.query('app_users', columns:['username','role'],
        where:'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
        whereArgs:[actorId,actorUsername], limit:1);
      if(actor.isEmpty || !{'director','technician'}.contains(actor.first['role'])) {
        throw StateError('نقل الموظفين يتطلب حساب مدير أو فني نشط.');
      }
      final employees = await txn.query('employees', where:'id = ?', whereArgs:[employeeId], limit:1);
      if(employees.isEmpty) throw StateError('الموظف غير موجود.');
      final destination = await txn.query('departments', where:'id = ? AND is_active = 1',
        whereArgs:[destinationDepartmentId], limit:1);
      if(destination.isEmpty) throw StateError('القسم الجديد غير موجود أو غير نشط.');
      final employee = employees.first;
      if(employee['department_id'] == destinationDepartmentId) {
        throw StateError('الموظف يتبع هذا القسم حالياً.');
      }
      final oldName = employee['department']?.toString();
      final newName = destination.first['name'].toString();
      final date = (effectiveDate ?? DateTime.now()).toUtc().toIso8601String();
      final id = _uuid.v4();
      await txn.insert('employee_department_movements', {
        'id':id,'employee_id':employeeId,'from_department':oldName,
        'to_department':newName,'effective_date':date,'reason':reason.trim(),
        'actor_id':actorId,'actor_username':actorUsername,'created_at':now,
      });
      await txn.update('employees', {
        'department':newName,'department_id':destinationDepartmentId,'updated_at':now,
      }, where:'id = ?', whereArgs:[employeeId]);
      await txn.insert('audit_logs', {
        'id':_uuid.v4(),'user_id':actorId,'username':actorUsername,
        'action':'employee_department_transfer','entity_type':'employees',
        'entity_id':employeeId,'details_json':jsonEncode({
          'from_department':oldName,'to_department':newName,
          'effective_date':date,'reason':reason.trim(),
        }),'created_at':now,
      });
      return id;
    });
  }
}
