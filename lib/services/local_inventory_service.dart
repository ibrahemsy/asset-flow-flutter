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

  Future<List<Map<String, Object?>>> assetTypeDefinitions() async {
    final db = await _database.database;
    return db.query('asset_type_definitions', where: 'is_active = 1', orderBy: 'display_name COLLATE NOCASE');
  }

  /// Lets administrators add institution-specific equipment types and fields
  /// without changing the application or the SQLite schema.
  Future<void> saveAssetTypeDefinition({
    required String id,
    required String code,
    required String name,
    required String actorId,
    required String actorUsername,
    String? description,
    List<Map<String, Object?>> fields = const [],
  }) async {
    final normalizedCode = code.trim().toLowerCase();
    final normalizedName = name.trim();
    if (normalizedCode.isEmpty || normalizedName.isEmpty) {
      throw ArgumentError('رمز نوع الأصل واسمه مطلوبان.');
    }
    final fieldNames = <String>{};
    for (final field in fields) {
      final key = field['key']?.toString().trim() ?? '';
      final label = field['label']?.toString().trim() ?? '';
      if (key.isEmpty || label.isEmpty || !RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*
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

  /// Register an explicitly approved compatibility rule for a cartridge,
  /// toner, ink bottle, printhead, switch module, or other spare part.
  Future<String> saveCompatibility({
    required String itemId,
    required String actorId,
    required String actorUsername,
    String? manufacturer,
    String? model,
    String? deviceId,
    String kind = 'exact_model',
    String? notes,
    String? source,
  }) async {
    if (!{'exact_model', 'model_series', 'device_instance'}.contains(kind)) {
      throw ArgumentError('نوع قاعدة التوافق غير صالح.');
    }
    if (kind == 'device_instance' && (deviceId == null || deviceId.trim().isEmpty)) {
      throw ArgumentError('يجب تحديد الجهاز لهذه القاعدة.');
    }
    if (kind != 'device_instance' &&
        (manufacturer?.trim().isEmpty ?? true || model?.trim().isEmpty ?? true)) {
      throw ArgumentError('الشركة وموديل الجهاز مطلوبان لقاعدة التوافق.');
    }
    final db = await _database.database;
    final id = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final item = await txn.query('stock_items', columns: ['id'], where: 'id = ? AND is_active = 1', whereArgs: [itemId], limit: 1);
      if (item.isEmpty) throw StateError('المادة غير موجودة أو غير نشطة.');
      if (deviceId != null) {
        final device = await txn.query('devices', columns: ['id'], where: 'id = ?', whereArgs: [deviceId], limit: 1);
        if (device.isEmpty) throw StateError('الجهاز المحدد غير موجود.');
      }
      await txn.insert('stock_item_compatibility', {
        'id': id,
        'item_id': itemId,
        'device_id': deviceId,
        'manufacturer': manufacturer?.trim(),
        'model': model?.trim(),
        'compatibility_kind': kind,
        'notes': notes?.trim(),
        'source': source?.trim(),
        'approved_by': actorUsername,
        'created_at': now,
      });
      await _audit(txn, actorId, actorUsername, 'add_stock_compatibility', 'stock_items', itemId, {
        'compatibility_id': id, 'manufacturer': manufacturer, 'model': model,
        'device_id': deviceId, 'kind': kind, 'source': source,
      });
    });
    return id;
  }

  Future<List<Map<String, Object?>>> compatibilities({String? itemId}) async {
    final db = await _database.database;
    return db.query(
      'stock_item_compatibility',
      where: itemId == null ? null : 'item_id = ?',
      whereArgs: itemId == null ? null : [itemId],
      orderBy: 'created_at DESC',
    );
  }

  /// Returns only stock items whose approved compatibility rule matches
  /// the selected printer/device model or its exact registered instance.
  Future<List<Map<String, Object?>>> compatibleItemsForDevice(String deviceId) async {
    final db = await _database.database;
    final devices = await db.query('devices', where: 'id = ?', whereArgs: [deviceId], limit: 1);
    if (devices.isEmpty) throw StateError('الجهاز المحدد غير موجود.');
    final device = devices.first;
    Map<String, dynamic> details = {};
    try {
      details = jsonDecode(device['data_json']?.toString() ?? '{}') as Map<String, dynamic>;
    } catch (_) {
      details = {};
    }
    final manufacturer = _normalize(details['manufacturer'] ?? details['brand']);
    final model = _normalize(details['model'] ?? details['model_number']);
    final rules = await db.query('stock_item_compatibility');
    final itemIds = <String>{};
    for (final rule in rules) {
      final kind = rule['compatibility_kind']?.toString();
      if (kind == 'device_instance' && rule['device_id'] == deviceId) {
        itemIds.add(rule['item_id'].toString());
      } else if (kind == 'exact_model' &&
          _normalize(rule['manufacturer']) == manufacturer &&
          _normalize(rule['model']) == model && model.isNotEmpty) {
        itemIds.add(rule['item_id'].toString());
      } else if (kind == 'model_series' &&
          _normalize(rule['manufacturer']) == manufacturer &&
          model.isNotEmpty &&
          (model == _normalize(rule['model']) ||
           model.startsWith('${_normalize(rule['model'])} '))) {
        itemIds.add(rule['item_id'].toString());
      }
    }
    if (itemIds.isEmpty) return [];
    final placeholders = List.filled(itemIds.length, '?').join(',');
    return db.rawQuery(
      'SELECT * FROM stock_items WHERE is_active = 1 AND id IN ($placeholders) ORDER BY name COLLATE NOCASE',
      itemIds.toList(),
    );
  }

  String _normalize(Object? value) => (value?.toString() ?? '')
      .trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  Future<String> issueForDevice({
    required String itemId,
    required String warehouseId,
    required String deviceId,
    required double quantity,
    required String actorId,
    required String actorUsername,
    required String reason,
    String? referenceNumber,
  }) => _change(
    type: 'issue',
    itemId: itemId,
    sourceWarehouseId: warehouseId,
    quantity: quantity,
    actorId: actorId,
    actorUsername: actorUsername,
    referenceNumber: referenceNumber,
    reason: reason,
    requiredDeviceId: deviceId,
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
    String? requiredDeviceId,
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
      if (requiredDeviceId != null) {
        final deviceRows = await txn.query('devices', where: 'id = ?', whereArgs: [requiredDeviceId], limit: 1);
        if (deviceRows.isEmpty) throw StateError('الجهاز المحدد غير موجود.');
        final device = deviceRows.first;
        Map<String, dynamic> details = {};
        try {
          details = jsonDecode(device['data_json']?.toString() ?? '{}') as Map<String, dynamic>;
        } catch (_) {
          details = {};
        }
        final manufacturer = _normalize(details['manufacturer'] ?? details['brand']);
        final model = _normalize(details['model'] ?? details['model_number']);
        final rules = await txn.query('stock_item_compatibility', where: 'item_id = ?', whereArgs: [itemId]);
        final compatible = rules.any((rule) {
          final kind = rule['compatibility_kind']?.toString();
          if (kind == 'device_instance') return rule['device_id'] == requiredDeviceId;
          final sameBrand = _normalize(rule['manufacturer']) == manufacturer && manufacturer.isNotEmpty;
          final ruleModel = _normalize(rule['model']);
          if (!sameBrand || model.isEmpty || ruleModel.isEmpty) return false;
          if (kind == 'exact_model') return model == ruleModel;
          return kind == 'model_series' && (model == ruleModel || model.startsWith(ruleModel));
        });
        if (!compatible) {
          throw StateError('لم يتم اعتماد توافق هذه المادة مع موديل الجهاز؛ راجع سجل التوافق قبل الصرف.');
        }
      }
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
).hasMatch(key)) {
        throw ArgumentError('كل حقل مخصص يحتاج رمزاً إنجليزياً صالحاً واسماً ظاهراً.');
      }
      if (!fieldNames.add(key)) throw ArgumentError('رمز الحقل المخصص مكرر: $key');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final existing = await txn.query('asset_type_definitions', columns: ['id'], where: 'id = ?', whereArgs: [id], limit: 1);
      final values = <String, Object?>{
        'type_code': normalizedCode,
        'display_name': normalizedName,
        'description': description?.trim(),
        'field_schema_json': jsonEncode(fields),
        'updated_at': now,
      };
      if (existing.isEmpty) {
        await txn.insert('asset_type_definitions', {
          'id': id, ...values, 'is_active': 1, 'created_at': now,
        });
      } else {
        await txn.update('asset_type_definitions', values, where: 'id = ?', whereArgs: [id]);
      }
      await _audit(txn, actorId, actorUsername, 'save_asset_type', 'asset_type_definitions', id, values);
    });
  }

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

  /// Register an explicitly approved compatibility rule for a cartridge,
  /// toner, ink bottle, printhead, switch module, or other spare part.
  Future<String> saveCompatibility({
    required String itemId,
    required String actorId,
    required String actorUsername,
    String? manufacturer,
    String? model,
    String? deviceId,
    String kind = 'exact_model',
    String? notes,
    String? source,
  }) async {
    if (!{'exact_model', 'model_series', 'device_instance'}.contains(kind)) {
      throw ArgumentError('نوع قاعدة التوافق غير صالح.');
    }
    if (kind == 'device_instance' && (deviceId == null || deviceId.trim().isEmpty)) {
      throw ArgumentError('يجب تحديد الجهاز لهذه القاعدة.');
    }
    if (kind != 'device_instance' &&
        (manufacturer?.trim().isEmpty ?? true || model?.trim().isEmpty ?? true)) {
      throw ArgumentError('الشركة وموديل الجهاز مطلوبان لقاعدة التوافق.');
    }
    final db = await _database.database;
    final id = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId, actorUsername);
      final item = await txn.query('stock_items', columns: ['id'], where: 'id = ? AND is_active = 1', whereArgs: [itemId], limit: 1);
      if (item.isEmpty) throw StateError('المادة غير موجودة أو غير نشطة.');
      if (deviceId != null) {
        final device = await txn.query('devices', columns: ['id'], where: 'id = ?', whereArgs: [deviceId], limit: 1);
        if (device.isEmpty) throw StateError('الجهاز المحدد غير موجود.');
      }
      await txn.insert('stock_item_compatibility', {
        'id': id,
        'item_id': itemId,
        'device_id': deviceId,
        'manufacturer': manufacturer?.trim(),
        'model': model?.trim(),
        'compatibility_kind': kind,
        'notes': notes?.trim(),
        'source': source?.trim(),
        'approved_by': actorUsername,
        'created_at': now,
      });
      await _audit(txn, actorId, actorUsername, 'add_stock_compatibility', 'stock_items', itemId, {
        'compatibility_id': id, 'manufacturer': manufacturer, 'model': model,
        'device_id': deviceId, 'kind': kind, 'source': source,
      });
    });
    return id;
  }

  Future<List<Map<String, Object?>>> compatibilities({String? itemId}) async {
    final db = await _database.database;
    return db.query(
      'stock_item_compatibility',
      where: itemId == null ? null : 'item_id = ?',
      whereArgs: itemId == null ? null : [itemId],
      orderBy: 'created_at DESC',
    );
  }

  /// Returns only stock items whose approved compatibility rule matches
  /// the selected printer/device model or its exact registered instance.
  Future<List<Map<String, Object?>>> compatibleItemsForDevice(String deviceId) async {
    final db = await _database.database;
    final devices = await db.query('devices', where: 'id = ?', whereArgs: [deviceId], limit: 1);
    if (devices.isEmpty) throw StateError('الجهاز المحدد غير موجود.');
    final device = devices.first;
    Map<String, dynamic> details = {};
    try {
      details = jsonDecode(device['data_json']?.toString() ?? '{}') as Map<String, dynamic>;
    } catch (_) {
      details = {};
    }
    final manufacturer = _normalize(details['manufacturer'] ?? details['brand']);
    final model = _normalize(details['model'] ?? details['model_number']);
    final rules = await db.query('stock_item_compatibility');
    final itemIds = <String>{};
    for (final rule in rules) {
      final kind = rule['compatibility_kind']?.toString();
      if (kind == 'device_instance' && rule['device_id'] == deviceId) {
        itemIds.add(rule['item_id'].toString());
      } else if (kind == 'exact_model' &&
          _normalize(rule['manufacturer']) == manufacturer &&
          _normalize(rule['model']) == model && model.isNotEmpty) {
        itemIds.add(rule['item_id'].toString());
      } else if (kind == 'model_series' &&
          _normalize(rule['manufacturer']) == manufacturer &&
          model.isNotEmpty &&
          (model == _normalize(rule['model']) ||
           model.startsWith('${_normalize(rule['model'])} '))) {
        itemIds.add(rule['item_id'].toString());
      }
    }
    if (itemIds.isEmpty) return [];
    final placeholders = List.filled(itemIds.length, '?').join(',');
    return db.rawQuery(
      'SELECT * FROM stock_items WHERE is_active = 1 AND id IN ($placeholders) ORDER BY name COLLATE NOCASE',
      itemIds.toList(),
    );
  }

  String _normalize(Object? value) => (value?.toString() ?? '')
      .trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  Future<String> issueForDevice({
    required String itemId,
    required String warehouseId,
    required String deviceId,
    required double quantity,
    required String actorId,
    required String actorUsername,
    required String reason,
    String? referenceNumber,
  }) => _change(
    type: 'issue',
    itemId: itemId,
    sourceWarehouseId: warehouseId,
    quantity: quantity,
    actorId: actorId,
    actorUsername: actorUsername,
    referenceNumber: referenceNumber,
    reason: reason,
    requiredDeviceId: deviceId,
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
    String? requiredDeviceId,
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
      if (requiredDeviceId != null) {
        final deviceRows = await txn.query('devices', where: 'id = ?', whereArgs: [requiredDeviceId], limit: 1);
        if (deviceRows.isEmpty) throw StateError('الجهاز المحدد غير موجود.');
        final device = deviceRows.first;
        Map<String, dynamic> details = {};
        try {
          details = jsonDecode(device['data_json']?.toString() ?? '{}') as Map<String, dynamic>;
        } catch (_) {
          details = {};
        }
        final manufacturer = _normalize(details['manufacturer'] ?? details['brand']);
        final model = _normalize(details['model'] ?? details['model_number']);
        final rules = await txn.query('stock_item_compatibility', where: 'item_id = ?', whereArgs: [itemId]);
        final compatible = rules.any((rule) {
          final kind = rule['compatibility_kind']?.toString();
          if (kind == 'device_instance') return rule['device_id'] == requiredDeviceId;
          final sameBrand = _normalize(rule['manufacturer']) == manufacturer && manufacturer.isNotEmpty;
          final ruleModel = _normalize(rule['model']);
          if (!sameBrand || model.isEmpty || ruleModel.isEmpty) return false;
          if (kind == 'exact_model') return model == ruleModel;
          return kind == 'model_series' && (model == ruleModel || model.startsWith(ruleModel));
        });
        if (!compatible) {
          throw StateError('لم يتم اعتماد توافق هذه المادة مع موديل الجهاز؛ راجع سجل التوافق قبل الصرف.');
        }
      }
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
