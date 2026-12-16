import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

/// Tracks detachable peripherals and accessories independently from their host
/// assets. All state changes and history rows are committed atomically.
class LocalAccessoryService {
  LocalAccessoryService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();

  Future<List<Map<String, Object?>>> accessories({
    String? deviceId,
    String? status,
    String? category,
    required String actorId,
    required String actorUsername,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final clauses = <String>[];
      final args = <Object?>[];
      if (deviceId != null) { clauses.add('device_id = ?'); args.add(deviceId); }
      if (status != null) { clauses.add('status = ?'); args.add(status); }
      if (category != null) { clauses.add('category = ?'); args.add(category); }
      return txn.query(
        'asset_accessories',
        where: clauses.isEmpty ? null : clauses.join(' AND '),
        whereArgs: args.isEmpty ? null : args,
        orderBy: 'name COLLATE NOCASE',
      );
    });
  }

  Future<List<Map<String, Object?>>> history(
    String accessoryId, {
    required String actorId,
    required String actorUsername,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      return txn.query(
        'accessory_movements',
        where: 'accessory_id = ?',
        whereArgs: [accessoryId],
        orderBy: 'created_at DESC',
      );
    });
  }

  Future<void> register({
    required String id,
    required String number,
    required String name,
    required String category,
    required String actorId,
    required String actorUsername,
    String? manufacturer,
    String? model,
    String? serialNumber,
    String? barcode,
    String condition = 'سليم',
    String? warehouseId,
    Map<String, Object?> details = const {},
    String reason = 'تسجيل ملحق جديد',
  }) async {
    if (number.trim().isEmpty || name.trim().isEmpty || category.trim().isEmpty) {
      throw ArgumentError('رقم الملحق واسمه وتصنيفه مطلوبة.');
    }
    if (!{'سليم', 'يحتاج فحص', 'متضرر', 'تالف'}.contains(condition)) {
      throw ArgumentError('حالة الملحق غير صالحة.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      if (warehouseId != null) await _requireWarehouse(txn, warehouseId);
      await txn.insert('asset_accessories', {
        'id': id,
        'accessory_number': number.trim(),
        'name': name.trim(),
        'category': category.trim(),
        'manufacturer': manufacturer?.trim(),
        'model': model?.trim(),
        'serial_number': serialNumber?.trim(),
        'barcode': barcode?.trim(),
        'condition': condition,
        'status': condition == 'تالف' ? 'damaged' : 'available',
        'device_id': null,
        'assigned_employee': null,
        'warehouse_id': warehouseId,
        'data_json': jsonEncode(details),
        'created_at': now,
        'updated_at': now,
      });
      await _movement(
        txn,
        accessoryId: id,
        type: 'register',
        actorId: actorId,
        actorUsername: actorUsername,
        reason: reason,
        condition: condition,
        warehouseId: warehouseId,
        now: now,
      );
    });
  }

  Future<String> attachToDevice({
    required String accessoryId,
    required String deviceId,
    required String actorId,
    required String actorUsername,
    required String reason,
    String? custodyDocumentId,
  }) async {
    if (reason.trim().isEmpty) throw ArgumentError('سبب الإلحاق مطلوب.');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final accessory = await _accessory(txn, accessoryId);
      final device = await _device(txn, deviceId);
      if (accessory['status'] != 'available' || accessory['device_id'] != null) {
        throw StateError('الملحق ليس متاحاً للإلحاق؛ افصله عن الجهاز الحالي أولاً.');
      }
      if (accessory['condition'] == 'تالف' || accessory['condition'] == 'متضرر') {
        throw StateError('لا يمكن إلحاق ملحق تالف أو متضرر.');
      }
      final employee = device['assigned_employee']?.toString();
      final employeeId = device['assigned_employee_id']?.toString();
      if ((employee?.trim().isNotEmpty ?? false) && employeeId == null) {
        throw StateError('يجب ربط هوية الموظف بالجهاز قبل إلحاق الملحق.');
      }
      await txn.update(
        'asset_accessories',
        {
          'device_id': deviceId,
          'assigned_employee': employee,
          'assigned_employee_id': employeeId,
          'warehouse_id': null,
          'status': 'attached',
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [accessoryId],
      );
      final number = _number();
      await _movement(
        txn,
        accessoryId: accessoryId,
        type: 'attach',
        actorId: actorId,
        actorUsername: actorUsername,
        reason: reason,
        toDeviceId: deviceId,
        toEmployee: employee,
        toEmployeeId: employeeId,
        custodyDocumentId: custodyDocumentId,
        movementNumber: number,
        now: now,
      );
      return number;
    });
  }

  Future<String> detachFromDevice({
    required String accessoryId,
    required String actorId,
    required String actorUsername,
    required String reason,
    String? warehouseId,
    String? custodyDocumentId,
    String condition = 'سليم',
  }) async {
    if (reason.trim().isEmpty) throw ArgumentError('سبب فصل الملحق مطلوب.');
    if (!{'سليم', 'يحتاج فحص', 'متضرر', 'تالف'}.contains(condition)) {
      throw ArgumentError('حالة الملحق غير صالحة.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final accessory = await _accessory(txn, accessoryId);
      if (accessory['status'] != 'attached' || accessory['device_id'] == null) {
        throw StateError('الملحق غير مرتبط بجهاز.');
      }
      if (warehouseId != null) await _requireWarehouse(txn, warehouseId);
      final oldDeviceId = accessory['device_id'].toString();
      final oldEmployee = accessory['assigned_employee']?.toString();
      final oldEmployeeId = accessory['assigned_employee_id']?.toString();
      final status = condition == 'تالف'
          ? 'damaged'
          : condition == 'متضرر'
              ? 'maintenance'
              : 'available';
      await txn.update(
        'asset_accessories',
        {
          'device_id': null,
          'assigned_employee': null,
          'assigned_employee_id': null,
          'warehouse_id': warehouseId,
          'condition': condition,
          'status': status,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [accessoryId],
      );
      final number = _number();
      await _movement(
        txn,
        accessoryId: accessoryId,
        type: 'detach',
        actorId: actorId,
        actorUsername: actorUsername,
        reason: reason,
        fromDeviceId: oldDeviceId,
        fromEmployee: oldEmployee,
        fromEmployeeId: oldEmployeeId,
        warehouseId: warehouseId,
        condition: condition,
        custodyDocumentId: custodyDocumentId,
        movementNumber: number,
        now: now,
      );
      return number;
    });
  }

  /// Atomic swap: old peripheral is detached and the new one attached, with
  /// two linked movement entries. A failure rolls the entire swap back.
  Future<String> replaceOnDevice({
    required String oldAccessoryId,
    required String newAccessoryId,
    required String deviceId,
    required String actorId,
    required String actorUsername,
    required String reason,
    String oldCondition = 'سليم',
    String? oldWarehouseId,
    String? custodyDocumentId,
  }) async {
    if (oldAccessoryId == newAccessoryId) {
      throw ArgumentError('اختر ملحقين مختلفين للاستبدال.');
    }
    if (reason.trim().isEmpty) throw ArgumentError('سبب الاستبدال مطلوب.');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final oldAccessory = await _accessory(txn, oldAccessoryId);
      final newAccessory = await _accessory(txn, newAccessoryId);
      final device = await _device(txn, deviceId);
      if (oldAccessory['status'] != 'attached' ||
          oldAccessory['device_id'] != deviceId) {
        throw StateError('الملحق القديم غير مرتبط بالجهاز المحدد.');
      }
      if (newAccessory['status'] != 'available' ||
          newAccessory['device_id'] != null) {
        throw StateError('الملحق البديل غير متاح.');
      }
      if (!{'سليم', 'يحتاج فحص', 'متضرر', 'تالف'}.contains(oldCondition)) {
        throw ArgumentError('حالة الملحق القديم غير صالحة.');
      }
      if (oldWarehouseId != null) await _requireWarehouse(txn, oldWarehouseId);
      final employee = device['assigned_employee']?.toString();
      final employeeId = device['assigned_employee_id']?.toString();
      if ((employee?.trim().isNotEmpty ?? false) && employeeId == null) {
        throw StateError('يجب ربط هوية الموظف بالجهاز قبل استبدال الملحق.');
      }
      final oldStatus = oldCondition == 'تالف'
          ? 'damaged'
          : oldCondition == 'متضرر'
              ? 'maintenance'
              : 'available';
      await txn.update('asset_accessories', {
        'device_id': null,
        'assigned_employee': null,
        'assigned_employee_id': null,
        'warehouse_id': oldWarehouseId,
        'condition': oldCondition,
        'status': oldStatus,
        'updated_at': now,
      }, where: 'id = ?', whereArgs: [oldAccessoryId]);
      await txn.update('asset_accessories', {
        'device_id': deviceId,
        'assigned_employee': employee,
        'assigned_employee_id': employeeId,
        'warehouse_id': null,
        'status': 'attached',
        'updated_at': now,
      }, where: 'id = ?', whereArgs: [newAccessoryId]);
      final number = _number();
      await _movement(
        txn,
        accessoryId: oldAccessoryId,
        type: 'replace',
        actorId: actorId,
        actorUsername: actorUsername,
        reason: reason,
        fromDeviceId: deviceId,
        fromEmployee: employee,
        fromEmployeeId: employeeId,
        warehouseId: oldWarehouseId,
        condition: oldCondition,
        custodyDocumentId: custodyDocumentId,
        movementNumber: number,
        now: now,
        extra: {'replaced_by': newAccessoryId},
      );
      await _movement(
        txn,
        accessoryId: newAccessoryId,
        type: 'replace',
        actorId: actorId,
        actorUsername: actorUsername,
        reason: reason,
        toDeviceId: deviceId,
        toEmployee: employee,
        toEmployeeId: employeeId,
        custodyDocumentId: custodyDocumentId,
        movementNumber: number,
        now: now,
        extra: {'replaces': oldAccessoryId},
      );
      return number;
    });
  }

  Future<Map<String, Object?>> _accessory(Transaction txn, String id) async {
    final rows = await txn.query(
      'asset_accessories',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('الملحق غير موجود.');
    return rows.first;
  }

  Future<Map<String, Object?>> _device(Transaction txn, String id) async {
    final rows = await txn.query(
      'devices',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('الجهاز أو الأصل غير موجود.');
    return rows.first;
  }

  Future<void> _requireWarehouse(Transaction txn, String id) async {
    final rows = await txn.query(
      'warehouses',
      columns: ['id'],
      where: 'id = ? AND is_active = 1',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('المستودع غير موجود أو غير نشط.');
  }

  Future<void> _requireOperator(
    Transaction txn,
    String actorId,
    String username,
  ) async {
    final rows = await txn.query(
      'app_users',
      columns: ['username', 'role'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, username],
      limit: 1,
    );
    if (rows.isEmpty ||
        !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('هذه العملية تتطلب حساب مدير أو فني نشط.');
    }
  }

  String _number() {
    final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    return 'ACC-$stamp';
  }

  Future<void> _movement(
    Transaction txn, {
    required String accessoryId,
    required String type,
    required String actorId,
    required String actorUsername,
    required String reason,
    required String now,
    String? fromDeviceId,
    String? toDeviceId,
    String? fromEmployee,
    String? fromEmployeeId,
    String? toEmployee,
    String? toEmployeeId,
    String? warehouseId,
    String? condition,
    String? custodyDocumentId,
    String? movementNumber,
    Map<String, Object?> extra = const {},
  }) async {
    await txn.insert('accessory_movements', {
      'id': _uuid.v4(),
      'movement_number': movementNumber ?? _number(),
      'accessory_id': accessoryId,
      'movement_type': type,
      'from_device_id': fromDeviceId,
      'to_device_id': toDeviceId,
      'from_employee': fromEmployee,
      'to_employee': toEmployee,
      'from_employee_id': fromEmployeeId,
      'to_employee_id': toEmployeeId,
      'warehouse_id': warehouseId,
      'condition': condition,
      'reason': reason.trim(),
      'actor_id': actorId,
      'actor_username': actorUsername,
      'custody_document_id': custodyDocumentId,
      'data_json': jsonEncode(extra),
      'created_at': now,
    });
    await txn.insert('audit_logs', {
      'id': _uuid.v4(),
      'user_id': actorId,
      'username': actorUsername,
      'action': 'accessory_$type',
      'entity_type': 'asset_accessories',
      'entity_id': accessoryId,
      'details_json': jsonEncode({
        'movement_number': movementNumber,
        'reason': reason,
        ...extra,
      }),
      'created_at': now,
    });
  }
}
