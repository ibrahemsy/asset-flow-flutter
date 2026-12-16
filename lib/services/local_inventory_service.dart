import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

/// Local-only warehouse ledger. Every balance change and its immutable
/// movement record are committed in the same SQLite transaction.
class LocalInventoryService {
  LocalInventoryService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();

  Future<List<Map<String, Object?>>> warehouses() async {
    final db = await _database.database;
    return db.query('warehouses', orderBy: 'name COLLATE NOCASE');
  }

  Future<List<Map<String, Object?>>> items() async {
    final db = await _database.database;
    return db.query('stock_items', orderBy: 'name COLLATE NOCASE');
  }

  Future<List<Map<String, Object?>>> balances({String? warehouseId}) async {
    final db = await _database.database;
    return db.query(
      'stock_balances',
      where: warehouseId == null ? null : 'warehouse_id = ?',
      whereArgs: warehouseId == null ? null : [warehouseId],
      orderBy: 'updated_at DESC',
    );
  }

  Future<List<Map<String, Object?>>> movements({String? itemId}) async {
    final db = await _database.database;
    return db.query(
      'stock_movements',
      where: itemId == null ? null : 'item_id = ?',
      whereArgs: itemId == null ? null : [itemId],
      orderBy: 'created_at DESC',
    );
  }

  Future<void> saveWarehouse({
    required String id,
    required String code,
    required String name,
    required String actorId,
    required String actorUsername,
    String type = 'general',
    String? location,
    String? managerName,
    Map<String, Object?> data = const {},
  }) async {
    final normalizedCode = code.trim();
    final normalizedName = name.trim();
    if (normalizedCode.isEmpty || normalizedName.isEmpty) {
      throw ArgumentError('رمز المستودع واسمه مطلوبان.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final existing = await txn.query('warehouses', where: 'id = ?', whereArgs: [id], limit: 1);
      final values = <String, Object?>{
        'code': normalizedCode,
        'name': normalizedName,
        'warehouse_type': type,
        'location': location,
        'manager_name': managerName,
        'data_json': jsonEncode(data),
        'updated_at': now,
      };
      if (existing.isEmpty) {
        await txn.insert('warehouses', {'id': id, ...values, 'is_active': 1, 'created_at': now});
      } else {
        await txn.update('warehouses', values, where: 'id = ?', whereArgs: [id]);
      }
      await _audit(txn, actorId, actorUsername, 'save_warehouse', 'warehouses', id, values);
    });
  }

  Future<void> saveItem({
    required String id,
    required String code,
    required String name,
    required String category,
    required String unit,
    required String actorId,
    required String actorUsername,
    String? manufacturer,
    String? model,
    bool trackSerial = false,
    double minimumQuantity = 0,
    List<String> compatibleModels = const [],
    Map<String, Object?> data = const {},
  }) async {
    if (code.trim().isEmpty || name.trim().isEmpty || category.trim().isEmpty || unit.trim().isEmpty) {
      throw ArgumentError('رمز المادة واسمها وتصنيفها ووحدة قياسها مطلوبة.');
    }
    if (!minimumQuantity.isFinite || minimumQuantity < 0) {
      throw ArgumentError('الحد الأدنى للمخزون يجب أن يكون صفراً أو أكثر.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final existing = await txn.query('stock_items', where: 'id = ?', whereArgs: [id], limit: 1);
      final values = <String, Object?>{
        'item_code': code.trim(),
        'name': name.trim(),
        'category': category.trim(),
        'unit': unit.trim(),
        'manufacturer': manufacturer,
        'model': model,
        'track_serial': trackSerial ? 1 : 0,
        'minimum_quantity': minimumQuantity,
        'compatibility_json': jsonEncode(compatibleModels),
        'data_json': jsonEncode(data),
        'updated_at': now,
      };
      if (existing.isEmpty) {
        await txn.insert('stock_items', {'id': id, ...values, 'is_active': 1, 'created_at': now});
      } else {
        await txn.update('stock_items', values, where: 'id = ?', whereArgs: [id]);
      }
      await _audit(txn, actorId, actorUsername, 'save_stock_item', 'stock_items', id, values);
    });
  }

  Future<String> receive({
    required String itemId,
    required String warehouseId,
    required double quantity,
    required String actorId,
    required String actorUsername,
    String? referenceNumber,
    String reason = 'استلام',
  }) => _change(
    type: 'receipt',
    itemId: itemId,
    destinationWarehouseId: warehouseId,
    quantity: quantity,
    actorId: actorId,
    actorUsername: actorUsername,
    referenceNumber: referenceNumber,
    reason: reason,
  );

  Future<String> issue({
    required String itemId,
    required String warehouseId,
    required double quantity,
    required String actorId,
    required String actorUsername,
    String? referenceNumber,
    required String reason,
  }) => _change(
    type: 'issue',
    itemId: itemId,
    sourceWarehouseId: warehouseId,
    quantity: quantity,
    actorId: actorId,
    actorUsername: actorUsername,
    referenceNumber: referenceNumber,
    reason: reason,
  );

  Future<String> transfer({
    required String itemId,
    required String fromWarehouseId,
    required String toWarehouseId,
    required double quantity,
    required String actorId,
    required String actorUsername,
    String? referenceNumber,
    String reason = 'تحويل بين المستودعات',
  }) async {
    if (fromWarehouseId == toWarehouseId) {
      throw ArgumentError('يجب اختيار مستودعين مختلفين للتحويل.');
    }
    return _change(
      type: 'transfer',
      itemId: itemId,
      sourceWarehouseId: fromWarehouseId,
      destinationWarehouseId: toWarehouseId,
      quantity: quantity,
      actorId: actorId,
      actorUsername: actorUsername,
      referenceNumber: referenceNumber,
      reason: reason,
    );
  }

  Future<String> adjust({
    required String itemId,
    required String warehouseId,
    required double quantity,
    required bool increase,
    required String actorId,
    required String actorUsername,
    required String reason,
  }) => _change(
    type: increase ? 'adjustment_in' : 'adjustment_out',
    itemId: itemId,
    sourceWarehouseId: increase ? null : warehouseId,
    destinationWarehouseId: increase ? warehouseId : null,
    quantity: quantity,
    actorId: actorId,
    actorUsername: actorUsername,
    reason: reason,
  );

  Future<String> _change({
    required String type,
    required String itemId,
    String? sourceWarehouseId,
    String? destinationWarehouseId,
    required double quantity,
    required String actorId,
    required String actorUsername,
    String? referenceNumber,
    required String reason,
  }) async {
    if (!quantity.isFinite || quantity <= 0) {
      throw ArgumentError('الكمية يجب أن تكون رقماً موجباً وصالحاً.');
    }
    if (reason.trim().isEmpty) throw ArgumentError('سبب الحركة مطلوب.');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final item = await txn.query(
        'stock_items',
        where: 'id = ? AND is_active = 1',
        whereArgs: [itemId],
        limit: 1,
      );
      if (item.isEmpty) throw StateError('المادة غير موجودة أو غير نشطة.');
      if (sourceWarehouseId != null) {
        await _requireWarehouse(txn, sourceWarehouseId);
        await _ensureBalance(txn, itemId, sourceWarehouseId, now);
        final balance = (await txn.query(
          'stock_balances',
          where: 'item_id = ? AND warehouse_id = ?',
          whereArgs: [itemId, sourceWarehouseId],
          limit: 1,
        )).single;
        final available = (balance['quantity'] as num).toDouble() -
            (balance['reserved_quantity'] as num).toDouble();
        if (available + 0.0000001 < quantity) {
          throw StateError('الرصيد المتاح غير كافٍ. المتاح: $available');
        }
      }
      if (destinationWarehouseId != null) {
        await _requireWarehouse(txn, destinationWarehouseId);
        await _ensureBalance(txn, itemId, destinationWarehouseId, now);
      }

      final number = referenceNumber?.trim().isNotEmpty == true
          ? referenceNumber!.trim()
          : await _nextMovementNumber(txn);
      if (sourceWarehouseId != null) {
        await txn.rawUpdate(
          'UPDATE stock_balances SET quantity = quantity - ?, updated_at = ? WHERE item_id = ? AND warehouse_id = ?',
          [quantity, now, itemId, sourceWarehouseId],
        );
      }
      if (destinationWarehouseId != null) {
        await txn.rawUpdate(
          'UPDATE stock_balances SET quantity = quantity + ?, updated_at = ? WHERE item_id = ? AND warehouse_id = ?',
          [quantity, now, itemId, destinationWarehouseId],
        );
      }
      final movementTypes = type == 'transfer'
          ? ['transfer_out', 'transfer_in']
          : [type];
      for (final movementType in movementTypes) {
        await txn.insert('stock_movements', {
          'id': _uuid.v4(),
          'movement_number': number,
          'movement_type': movementType,
          'item_id': itemId,
          'source_warehouse_id': sourceWarehouseId,
          'destination_warehouse_id': destinationWarehouseId,
          'quantity': quantity,
          'reference_number': referenceNumber,
          'reason': reason.trim(),
          'actor_id': actorId,
          'actor_username': actorUsername,
          'data_json': jsonEncode({'item_name': item.first['name']}),
          'created_at': now,
        });
      }
      await _audit(txn, actorId, actorUsername, type, 'stock_items', itemId, {
        'movement_number': number,
        'quantity': quantity,
        'source_warehouse_id': sourceWarehouseId,
        'destination_warehouse_id': destinationWarehouseId,
        'reason': reason.trim(),
      });
      return number;
    });
  }

  Future<void> _requireWarehouse(Transaction txn, String id) async {
    final rows = await txn.query(
      'warehouses',
      where: 'id = ? AND is_active = 1',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('المستودع غير موجود أو غير نشط.');
  }

  Future<void> _ensureBalance(Transaction txn, String itemId, String warehouseId, String now) async {
    final rows = await txn.query(
      'stock_balances',
      columns: ['id'],
      where: 'item_id = ? AND warehouse_id = ?',
      whereArgs: [itemId, warehouseId],
      limit: 1,
    );
    if (rows.isEmpty) {
      await txn.insert('stock_balances', {
        'id': _uuid.v4(),
        'warehouse_id': warehouseId,
        'item_id': itemId,
        'quantity': 0,
        'reserved_quantity': 0,
        'updated_at': now,
      });
    }
  }

  Future<String> _nextMovementNumber(Transaction txn) async {
    final date = DateTime.now().toUtc();
    final stamp = '${date.year}${date.month.toString().padLeft(2, '0')}${date.day.toString().padLeft(2, '0')}';
    final rows = await txn.rawQuery(
      'SELECT COUNT(*) AS total FROM stock_movements WHERE movement_number LIKE ?',
      ['STK-$stamp-%'],
    );
    final count = (rows.first['total'] as int? ?? 0) + 1;
    return 'STK-$stamp-${count.toString().padLeft(4, '0')}';
  }

  Future<void> _requireOperator(Transaction txn, String actorId, String username) async {
    final rows = await txn.query(
      'app_users',
      columns: ['username', 'role'],
      where: 'id = ? AND is_active = 1',
      whereArgs: [actorId],
      limit: 1,
    );
    if (rows.isEmpty || rows.first['username'] != username ||
        !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('تنفيذ حركات المستودعات يتطلب حساب مدير أو فني نشط.');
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
}
