import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

/// Offline inventory of buildings, rooms, network outlets, jacks and physical
/// cable links. Hubs and computers remain ordinary assets in the devices table.
class LocalNetworkInfrastructureService {
  LocalNetworkInfrastructureService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();

  static const connectionTypes = <String>{
    'computer_to_outlet',
    'outlet_to_switch',
    'switch_to_switch',
    'switch_to_hub',
    'hub_to_switch',
    'hub_to_hub',
    'device_to_device',
    'other',
  };
  static const endpointTypes = <String>{'device', 'outlet_jack', 'outlet_back', 'switch_port'};
  static const usageTypes = <String>{
    'lan', 'internet', 'shared', 'ip_phone', 'cctv', 'private', 'spare',
    'wifi', 'server', 'guest', 'management', 'voice', 'access_control',
    'iot', 'backup', 'other',
  };
  static const cableStatuses = <String>{
    'installed', 'spare', 'faulty', 'disconnected', 'removed',
  };

  Future<void> _requireOperator(
    Transaction txn, {
    required String actorId,
    required String username,
  }) async {
    final rows = await txn.query(
      'app_users',
      columns: ['username', 'role'],
      where: 'id = ? AND is_active = 1',
      whereArgs: [actorId],
      limit: 1,
    );
    if (rows.isEmpty || rows.first['username'] != username ||
        !{'director', 'technician'}.contains(rows.first['role'])) {
      throw StateError('هذه العملية تتطلب حساب مدير أو فني نشط.');
    }
  }

  Future<void> _requireReader(
    Transaction txn, {
    required String actorId,
    required String username,
  }) async {
    final rows = await txn.query(
      'app_users',
      columns: ['username'],
      where: 'id = ? AND username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [actorId, username],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('الحساب غير نشط أو لا يطابق المستخدم المسجل.');
  }

  Future<void> _audit(
    Transaction txn, {
    required String actorId,
    required String username,
    required String action,
    required String entityType,
    required String entityId,
    Map<String, Object?> details = const {},
  }) async {
    await txn.insert('audit_logs', {
      'id': _uuid.v4(),
      'user_id': actorId,
      'username': username,
      'action': action,
      'entity_type': entityType,
      'entity_id': entityId,
      'details_json': jsonEncode(details),
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  String _requiredText(String value, String label) {
    final result = value.trim();
    if (result.isEmpty) throw ArgumentError('$label حقل إلزامي.');
    return result;
  }

  Future<String> createRack({
    required String code, required String name, String? buildingId, String? roomId,
    int rackUnits = 42, required String actorId, required String username,
  }) async {
    if (rackUnits < 1 || rackUnits > 100) throw ArgumentError('سعة الراك يجب أن تكون بين 1 و100 وحدة U.');
    final id = _uuid.v4(), now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      if (roomId != null && (await txn.query('network_rooms', columns: ['id'], where: 'id = ?', whereArgs: [roomId])).isEmpty) {
        throw StateError('الغرفة المحددة للراك غير موجودة.');
      }
      await txn.insert('network_racks', {'id': id, 'rack_code': _requiredText(code, 'رمز الراك'),
        'name': _requiredText(name, 'اسم الراك'), 'building_id': buildingId, 'room_id': roomId,
        'rack_units': rackUnits, 'data_json': '{}', 'created_at': now, 'updated_at': now});
      await _audit(txn, actorId: actorId, username: username, action: 'create_network_rack',
        entityType: 'network_racks', entityId: id, details: {'rack_code': code, 'rack_units': rackUnits});
    });
    return id;
  }

  Future<String> createPatchPanel({
    required String code, required String name, String? rackId, int? rackUnit,
    required int portsCount, required String actorId, required String username,
  }) async {
    if (portsCount < 1 || portsCount > 256) throw ArgumentError('عدد منافذ Patch Panel غير صالح.');
    final id = _uuid.v4(), now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      if (rackId != null) {
        final racks = await txn.query('network_racks', where: 'id = ?', whereArgs: [rackId], limit: 1);
        if (racks.isEmpty) throw StateError('الراك المحدد غير موجود.');
        if (rackUnit != null && rackUnit > (racks.first['rack_units'] as int)) throw ArgumentError('موضع U يتجاوز سعة الراك.');
      }
      await txn.insert('network_patch_panels', {'id': id, 'panel_code': _requiredText(code, 'رمز Patch Panel'),
        'name': _requiredText(name, 'اسم Patch Panel'), 'rack_id': rackId, 'rack_unit': rackUnit,
        'ports_count': portsCount, 'data_json': '{}', 'created_at': now, 'updated_at': now});
      for (var n = 1; n <= portsCount; n++) {
        await txn.insert('network_patch_panel_ports', {'id': _uuid.v4(), 'panel_id': id,
          'port_number': n, 'label': 'Port $n', 'status': 'active',
          'data_json': '{}', 'created_at': now, 'updated_at': now});
      }
      await _audit(txn, actorId: actorId, username: username, action: 'create_network_patch_panel',
        entityType: 'network_patch_panels', entityId: id, details: {'panel_code': code, 'ports_count': portsCount});
    });
    return id;
  }

  Future<List<Map<String, Object?>>> racks({required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.rawQuery('''SELECT r.*, b.name AS building_name, rm.room_number FROM network_racks r
        LEFT JOIN network_buildings b ON b.id=r.building_id LEFT JOIN network_rooms rm ON rm.id=r.room_id
        ORDER BY r.rack_code COLLATE NOCASE''');
    });
  }

  Future<List<Map<String, Object?>>> patchPanels({required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.rawQuery('''SELECT p.*, r.rack_code, r.name AS rack_name
        FROM network_patch_panels p LEFT JOIN network_racks r ON r.id=p.rack_id
        ORDER BY p.panel_code COLLATE NOCASE''');
    });
  }

  Future<List<Map<String, Object?>>> patchPanelPorts({required String panelId, required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.query('network_patch_panel_ports', where: 'panel_id = ?', whereArgs: [panelId], orderBy: 'port_number');
    });
  }

  Future<List<Map<String, Object?>>> allPatchPanelPorts({required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.rawQuery('''SELECT pp.id, pp.port_number, pp.status, p.panel_code, p.name AS panel_name,
        r.rack_code FROM network_patch_panel_ports pp
        JOIN network_patch_panels p ON p.id=pp.panel_id
        LEFT JOIN network_racks r ON r.id=p.rack_id
        ORDER BY p.panel_code, pp.port_number''');
    });
  }

  Future<String> createCableRoute({
    required String code, required String name, String? description, String usageType = 'lan',
    required String actorId, required String username,
  }) async {
    if (!usageTypes.contains(usageType)) throw ArgumentError('نوع استخدام المسار غير معروف.');
    final id = _uuid.v4(), now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      await txn.insert('network_cable_routes', {'id': id, 'route_code': _requiredText(code, 'رقم المسار'),
        'name': _requiredText(name, 'اسم المسار'), 'description': description?.trim(),
        'usage_type': usageType, 'status': 'planned', 'data_json': '{}', 'created_at': now, 'updated_at': now});
      await _audit(txn, actorId: actorId, username: username, action: 'create_network_cable_route',
        entityType: 'network_cable_routes', entityId: id, details: {'route_code': code});
    });
    return id;
  }

  Future<String> addCableRouteSegment({
    required String routeId, required int sequenceNumber, required String cableNumber,
    required String fromType, required String fromId, String? fromPort,
    required String toType, required String toId, String? toPort,
    required String cableType, required double lengthMeters, required String lengthKind,
    String status = 'installed', String? stockItemId, String? stockWarehouseId,
    required String actorId, required String username,
  }) async {
    const endpointTypes = {'device','outlet_jack','outlet_back','switch_port','patch_panel_port'};
    if (!endpointTypes.contains(fromType) || !endpointTypes.contains(toType)) throw ArgumentError('نوع أحد طرفي المقطع غير مدعوم.');
    if (fromType == toType && fromId == toId && (fromPort ?? '') == (toPort ?? '')) throw ArgumentError('طرفا المقطع لا يمكن أن يكونا المنفذ الفيزيائي نفسه.');
    if (sequenceNumber < 1 || lengthMeters <= 0 || !lengthMeters.isFinite || !{'actual','estimated'}.contains(lengthKind) || !cableStatuses.contains(status)) {
      throw ArgumentError('ترتيب المقطع أو طوله أو حالته غير صالح.');
    }
    if ((stockItemId == null) != (stockWarehouseId == null)) throw ArgumentError('حدد صنف الكابل والمستودع معاً عند الصرف.');
    if (stockItemId != null && lengthKind != 'actual') throw ArgumentError('لا يمكن صرف طول تقديري من المستودع؛ أدخل الطول الفعلي أولاً.');
    final id = _uuid.v4(), now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      if ((await txn.query('network_cable_routes', columns: ['id'], where: 'id = ?', whereArgs: [routeId])).isEmpty) throw StateError('مسار الكابل غير موجود.');
      Future<bool> endpointExists(String type, String endpointId) async {
        final table = switch (type) {
          'device' => 'devices', 'outlet_jack' || 'outlet_back' => 'network_outlet_jacks',
          'switch_port' => 'network_switch_ports', 'patch_panel_port' => 'network_patch_panel_ports',
          _ => throw ArgumentError('نوع طرف غير معروف.'),
        };
        return (await txn.query(table, columns: ['id'], where: 'id = ?', whereArgs: [endpointId], limit: 1)).isNotEmpty;
      }
      if (!await endpointExists(fromType, fromId) || !await endpointExists(toType, toId)) throw StateError('أحد طرفي المقطع غير موجود.');
      await _ensureEndpointAvailable(txn, fromType, fromId, fromPort);
      await _ensureEndpointAvailable(txn, toType, toId, toPort);
      final duplicateNumber = await txn.rawQuery('''SELECT id FROM network_cables WHERE lower(cable_number)=lower(?)
        UNION ALL SELECT id FROM network_cable_route_segments WHERE lower(cable_number)=lower(?) LIMIT 1''', [cableNumber.trim(), cableNumber.trim()]);
      if (duplicateNumber.isNotEmpty) throw StateError('رقم الكابل مستخدم مسبقاً في سجل الكابلات أو المسارات.');
      final occupied = await txn.rawQuery('''SELECT id FROM network_cable_route_segments
        WHERE status IN ('installed','faulty') AND (
          (from_type=? AND from_id=? AND COALESCE(from_port,'')=COALESCE(?,''))
          OR (to_type=? AND to_id=? AND COALESCE(to_port,'')=COALESCE(?,''))
          OR (from_type=? AND from_id=? AND COALESCE(from_port,'')=COALESCE(?,''))
          OR (to_type=? AND to_id=? AND COALESCE(to_port,'')=COALESCE(?,''))
        )''', [fromType,fromId,fromPort,toType,toId,toPort,toType,toId,toPort,fromType,fromId,fromPort]);
      if (occupied.isNotEmpty) throw StateError('أحد منافذ المقطع مرتبط بكابل آخر ضمن المسارات.');
      String? stockMovementNumber;
      if (stockItemId != null && stockWarehouseId != null) {
        final stockRows = await txn.query('stock_items', columns: ['id','name','unit','track_serial'],
          where: 'id = ? AND is_active = 1', whereArgs: [stockItemId], limit: 1);
        if (stockRows.isEmpty) throw StateError('صنف الكابل غير موجود أو غير نشط.');
        final stockItem = stockRows.single;
        final unit = stockItem['unit']?.toString().trim().toLowerCase() ?? '';
        if (!{'متر','m','meter','meters'}.contains(unit)) throw StateError('يجب أن تكون وحدة صنف الكابل متر.');
        if ((stockItem['track_serial'] as int? ?? 0) == 1) throw StateError('لا يمكن صرف كابل من صنف يتطلب تتبعاً تسلسلياً.');
        final warehouseRows = await txn.query('warehouses', columns: ['id'],
          where: 'id = ? AND is_active = 1', whereArgs: [stockWarehouseId], limit: 1);
        if (warehouseRows.isEmpty) throw StateError('المستودع المحدد غير موجود أو غير نشط.');
        var balances = await txn.query('stock_balances', where: 'item_id = ? AND warehouse_id = ?',
          whereArgs: [stockItemId, stockWarehouseId], limit: 1);
        if (balances.isEmpty) {
          await txn.insert('stock_balances', {'id': _uuid.v4(), 'item_id': stockItemId,
            'warehouse_id': stockWarehouseId, 'quantity': 0, 'reserved_quantity': 0, 'updated_at': now});
          balances = await txn.query('stock_balances', where: 'item_id = ? AND warehouse_id = ?',
            whereArgs: [stockItemId, stockWarehouseId], limit: 1);
        }
        final balance = balances.single;
        final available = (balance['quantity'] as num).toDouble() - (balance['reserved_quantity'] as num).toDouble();
        if (available + 0.0000001 < lengthMeters) throw StateError('رصيد الكابل غير كافٍ. المتاح: $available متر، والمطلوب: $lengthMeters متر.');
        stockMovementNumber = await _nextStockMovementNumber(txn);
        await txn.rawUpdate('UPDATE stock_balances SET quantity = quantity - ?, updated_at = ? WHERE id = ?',
          [lengthMeters, now, balance['id']]);
        await txn.insert('stock_movements', {'id': _uuid.v4(), 'movement_number': stockMovementNumber,
          'movement_type': 'issue', 'item_id': stockItemId, 'source_warehouse_id': stockWarehouseId,
          'destination_warehouse_id': null, 'quantity': lengthMeters, 'reference_number': cableNumber.trim(),
          'reason': 'صرف كابل لمقطع مسار شبكة: ${cableNumber.trim()}', 'actor_id': actorId,
          'actor_username': username, 'data_json': jsonEncode({'route_id': routeId, 'segment_id': id,
            'cable_type': cableType, 'sequence_number': sequenceNumber}), 'created_at': now});
      }
      await txn.insert('network_cable_route_segments', {'id': id, 'route_id': routeId,
        'sequence_number': sequenceNumber, 'cable_number': _requiredText(cableNumber, 'رقم الكابل'),
        'from_type': fromType, 'from_id': fromId, 'from_port': fromPort?.trim(),
        'to_type': toType, 'to_id': toId, 'to_port': toPort?.trim(), 'cable_type': _requiredText(cableType, 'نوع الكابل'),
        'length_m': lengthMeters, 'length_kind': lengthKind, 'status': status,
        'stock_item_id': stockItemId, 'stock_warehouse_id': stockWarehouseId,
        'stock_movement_number': stockMovementNumber,
        'data_json': '{}', 'created_at': now});
      await txn.update('network_cable_routes', {'status': 'in_progress', 'updated_at': now}, where: 'id = ?', whereArgs: [routeId]);
      await _audit(txn, actorId: actorId, username: username, action: 'add_network_cable_route_segment',
        entityType: 'network_cable_routes', entityId: routeId, details: {'segment_id': id, 'sequence_number': sequenceNumber, 'cable_number': cableNumber});
    });
    return id;
  }

  Future<List<Map<String, Object?>>> cableRoutes({required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.rawQuery('''SELECT r.*, COUNT(s.id) AS segment_count,
        COALESCE(SUM(CASE WHEN s.status = 'installed' THEN 1 ELSE 0 END),0) AS active_segment_count,
        COALESCE(SUM(CASE WHEN s.status = 'spare' THEN 1 ELSE 0 END),0) AS spare_segment_count,
        COALESCE(SUM(CASE WHEN s.status = 'faulty' THEN 1 ELSE 0 END),0) AS faulty_segment_count,
        COALESCE(SUM(CASE WHEN s.status = 'disconnected' THEN 1 ELSE 0 END),0) AS disconnected_segment_count,
        COALESCE(SUM(CASE WHEN s.status = 'removed' THEN 1 ELSE 0 END),0) AS removed_segment_count,
        COALESCE(SUM(CASE WHEN s.status <> 'removed' AND s.length_kind='actual' THEN s.length_m ELSE 0 END),0) AS actual_meters,
        COALESCE(SUM(CASE WHEN s.status <> 'removed' AND s.length_kind='estimated' THEN s.length_m ELSE 0 END),0) AS estimated_meters,
        COALESCE(SUM(CASE WHEN s.status = 'removed' THEN s.length_m ELSE 0 END),0) AS removed_meters,
        COALESCE(SUM(CASE WHEN s.stock_movement_number IS NOT NULL THEN s.length_m ELSE 0 END),0) AS issued_meters,
        COUNT(s.stock_movement_number) AS issued_segment_count
        FROM network_cable_routes r LEFT JOIN network_cable_route_segments s ON s.route_id=r.id
        GROUP BY r.id ORDER BY r.created_at DESC''');
    });
  }

  Future<List<Map<String, Object?>>> cableRouteSegments({required String routeId, required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      final rows = await txn.rawQuery('''SELECT s.*, i.name AS stock_item_name, w.name AS stock_warehouse_name
        FROM network_cable_route_segments s
        LEFT JOIN stock_items i ON i.id=s.stock_item_id
        LEFT JOIN warehouses w ON w.id=s.stock_warehouse_id
        WHERE s.route_id=? ORDER BY s.sequence_number''', [routeId]);
      final result = <Map<String,Object?>>[];
      for (final row in rows) {
        final item = Map<String,Object?>.from(row);
        item['from_label'] = await _endpointLabel(txn, row['from_type'].toString(), row['from_id'].toString(), row['from_port']?.toString());
        item['to_label'] = await _endpointLabel(txn, row['to_type'].toString(), row['to_id'].toString(), row['to_port']?.toString());
        result.add(item);
      }
      return result;
    });
  }

  Future<List<Map<String, Object?>>> cableRouteSegmentHistory({required String segmentId, required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      final segmentRows = await txn.query('network_cable_route_segments', columns: ['id'], where: 'id = ?', whereArgs: [segmentId], limit: 1);
      if (segmentRows.isEmpty) throw StateError('مقطع الكابل غير موجود.');
      final rows = await txn.query('network_cable_route_segment_history', where: 'segment_id = ?', whereArgs: [segmentId], orderBy: 'created_at DESC');
      return rows.map((row) => Map<String, Object?>.from(row)).toList();
    });
  }
  Future<void> removeCableRouteSegment({
    required String segmentId, required String reason,
    double recoveredLengthMeters = 0, String? recoveredStockItemId,
    String? recoveryWarehouseId, required String actorId, required String username,
  }) async {
    if (!recoveredLengthMeters.isFinite || recoveredLengthMeters < 0) throw ArgumentError('طول الكابل المسترجع غير صالح.');
    if ((recoveredLengthMeters > 0) != (recoveredStockItemId != null && recoveryWarehouseId != null)) {
      throw ArgumentError('حدد صنف الكابل والمستودع معاً عند تسجيل الاسترجاع.');
    }
    final cleanReason = _requiredText(reason, 'سبب إزالة الكابل');
    final now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      final rows = await txn.query('network_cable_route_segments', where: 'id = ?', whereArgs: [segmentId], limit: 1);
      if (rows.isEmpty) throw StateError('مقطع الكابل غير موجود.');
      final old = Map<String,Object?>.from(rows.single);
      if (old['status'] == 'removed') throw StateError('سبق تسجيل إزالة هذا المقطع؛ لا يمكن تكرار الإزالة أو الاسترجاع.');
      final segmentLength = (old['length_m'] as num).toDouble();
      if (recoveredLengthMeters > segmentLength) throw ArgumentError('الطول المسترجع يتجاوز طول المقطع المسجل.');
      String? recoveryMovementNumber;
      if (recoveredLengthMeters > 0) {
        if (old['length_kind'] != 'actual') throw StateError('لا يمكن استرجاع كابل من مقطع ذي طول تقديري.');
        final originalStockItemId = old['stock_item_id']?.toString();
        if (originalStockItemId != null && originalStockItemId != recoveredStockItemId) throw StateError('يجب إرجاع الكابل إلى صنف المخزون نفسه الذي صُرف منه.');
        final itemRows = await txn.query('stock_items', columns: ['id','unit'], where: 'id = ? AND is_active = 1', whereArgs: [recoveredStockItemId], limit: 1);
        if (itemRows.isEmpty) throw StateError('صنف الكابل المسترجع غير موجود أو غير نشط.');
        final unit = itemRows.single['unit']?.toString().trim().toLowerCase() ?? '';
        if (!{'متر','m','meter','meters'}.contains(unit)) throw StateError('وحدة صنف الكابل المسترجع يجب أن تكون المتر.');
        final warehouseRows = await txn.query('warehouses', columns: ['id'], where: 'id = ? AND is_active = 1', whereArgs: [recoveryWarehouseId], limit: 1);
        if (warehouseRows.isEmpty) throw StateError('مستودع الاستلام غير موجود أو غير نشط.');
        var balances = await txn.query('stock_balances', where: 'item_id = ? AND warehouse_id = ?', whereArgs: [recoveredStockItemId, recoveryWarehouseId], limit: 1);
        if (balances.isEmpty) {
          await txn.insert('stock_balances', {'id': _uuid.v4(), 'item_id': recoveredStockItemId, 'warehouse_id': recoveryWarehouseId, 'quantity': 0, 'reserved_quantity': 0, 'updated_at': now});
          balances = await txn.query('stock_balances', where: 'item_id = ? AND warehouse_id = ?', whereArgs: [recoveredStockItemId, recoveryWarehouseId], limit: 1);
        }
        final balance = balances.single;
        recoveryMovementNumber = await _nextStockMovementNumber(txn);
        await txn.rawUpdate('UPDATE stock_balances SET quantity = quantity + ?, updated_at = ? WHERE id = ?', [recoveredLengthMeters, now, balance['id']]);
        await txn.insert('stock_movements', {'id': _uuid.v4(), 'movement_number': recoveryMovementNumber, 'movement_type': 'receipt', 'item_id': recoveredStockItemId, 'source_warehouse_id': null, 'destination_warehouse_id': recoveryWarehouseId, 'quantity': recoveredLengthMeters, 'reference_number': old['cable_number'], 'reason': 'استرجاع كابل من إزالة مقطع شبكة', 'actor_id': actorId, 'actor_username': username, 'data_json': jsonEncode({'segment_id': segmentId, 'recovery_action': 'network_cable_segment_removal', 'original_issue_movement': old['stock_movement_number']}), 'created_at': now});
      }
      final previousData = jsonDecode(old['data_json']?.toString() ?? '{}');
      final metadata = previousData is Map ? Map<String,dynamic>.from(previousData) : <String,dynamic>{};
      metadata.addAll({'removed_at': now, 'removal_reason': cleanReason, 'recovered_length_m': recoveredLengthMeters, 'recovery_stock_item_id': recoveredLengthMeters > 0 ? recoveredStockItemId : null, 'recovery_warehouse_id': recoveredLengthMeters > 0 ? recoveryWarehouseId : null, 'recovery_movement_number': recoveryMovementNumber});
      final updatedData = jsonEncode(metadata);
      final updated = {...old, 'status': 'removed', 'data_json': updatedData};
      await txn.update('network_cable_route_segments', {'status':'removed','data_json':updatedData}, where: 'id = ?', whereArgs: [segmentId]);
      await txn.insert('network_cable_route_segment_history', {'id':_uuid.v4(), 'segment_id':segmentId, 'action':'remove', 'old_data_json':jsonEncode(old), 'new_data_json':jsonEncode(updated), 'reason':cleanReason, 'stock_movement_number':recoveryMovementNumber, 'actor_id':actorId, 'actor_username':username, 'created_at':now});
      await _audit(txn, actorId:actorId, username:username, action:'remove_network_cable_route_segment', entityType:'network_cable_route_segments', entityId:segmentId, details:{'cable_number':old['cable_number'], 'reason':cleanReason, 'recovered_length_m':recoveredLengthMeters, 'recovery_movement_number':recoveryMovementNumber});
    });
  }

  Future<String> createBuilding({
    required String code,
    required String name,
    String? address,
    required String actorId,
    required String username,
  }) async {
    final id = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      await txn.insert('network_buildings', {
        'id': id, 'building_code': _requiredText(code, 'رمز المبنى'),
        'name': _requiredText(name, 'اسم المبنى'), 'address': address?.trim(),
        'data_json': '{}', 'created_at': now, 'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.abort);
      await _audit(txn, actorId: actorId, username: username,
        action: 'create_network_building', entityType: 'network_buildings',
        entityId: id, details: {'code': code.trim(), 'name': name.trim()});
    });
    return id;
  }

  Future<String> createFloor({
    required String buildingId,
    required String floorNumber,
    String? name,
    required String actorId,
    required String username,
  }) async {
    final id = _uuid.v4(), now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      if (await txn.query('network_buildings', columns: ['id'],
          where: 'id = ?', whereArgs: [buildingId], limit: 1).then((x) => x.isEmpty)) {
        throw StateError('المبنى المحدد غير موجود.');
      }
      await txn.insert('network_floors', {
        'id': id, 'building_id': buildingId,
        'floor_number': _requiredText(floorNumber, 'رقم الطابق'),
        'name': name?.trim(), 'data_json': '{}', 'created_at': now, 'updated_at': now,
      });
      await _audit(txn, actorId: actorId, username: username,
        action: 'create_network_floor', entityType: 'network_floors',
        entityId: id, details: {'building_id': buildingId, 'floor_number': floorNumber});
    });
    return id;
  }

  Future<String> createRoom({
    required String floorId,
    required String roomNumber,
    String? name,
    required String actorId,
    required String username,
  }) async {
    final id = _uuid.v4(), now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      final floor = await txn.query('network_floors', columns: ['id'],
          where: 'id = ?', whereArgs: [floorId], limit: 1);
      if (floor.isEmpty) throw StateError('الطابق المحدد غير موجود.');
      await txn.insert('network_rooms', {
        'id': id, 'floor_id': floorId,
        'room_number': _requiredText(roomNumber, 'رقم الغرفة'),
        'name': name?.trim(), 'data_json': '{}', 'created_at': now, 'updated_at': now,
      });
      await _audit(txn, actorId: actorId, username: username,
        action: 'create_network_room', entityType: 'network_rooms',
        entityId: id, details: {'floor_id': floorId, 'room_number': roomNumber});
    });
    return id;
  }

  Future<String> createOutlet({
    required String roomId,
    required String outletNumber,
    String? label,
    required String actorId,
    required String username,
  }) async {
    final id = _uuid.v4(), now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      final room = await txn.query('network_rooms', columns: ['id'],
          where: 'id = ?', whereArgs: [roomId], limit: 1);
      if (room.isEmpty) throw StateError('الغرفة المحددة غير موجودة.');
      await txn.insert('network_outlets', {
        'id': id, 'room_id': roomId,
        'outlet_number': _requiredText(outletNumber, 'رقم نقطة الشبكة'),
        'label': label?.trim(), 'status': 'active', 'data_json': '{}',
        'created_at': now, 'updated_at': now,
      });
      await _audit(txn, actorId: actorId, username: username,
        action: 'create_network_outlet', entityType: 'network_outlets',
        entityId: id, details: {'room_id': roomId, 'outlet_number': outletNumber});
    });
    return id;
  }

  Future<String> createJack({
    required String outletId,
    required int jackNumber,
    required String usageType,
    String? networkName,
    String? vlanId,
    String? switchId,
    int? switchPortNumber,
    required String actorId,
    required String username,
  }) async {
    if (jackNumber < 1) throw ArgumentError('رقم منفذ المقبس يجب أن يبدأ من 1.');
    if (!usageTypes.contains(usageType)) throw ArgumentError('نوع استخدام نقطة الشبكة غير معروف.');
    if ((switchId == null) != (switchPortNumber == null)) {
      throw ArgumentError('يجب تحديد السويتش ورقم منفذه معاً أو تركهما فارغين.');
    }
    final id = _uuid.v4(), now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      final outlet = await txn.query('network_outlets', columns: ['id'],
          where: 'id = ?', whereArgs: [outletId], limit: 1);
      if (outlet.isEmpty) throw StateError('نقطة الشبكة المحددة غير موجودة.');
      if (switchId != null) {
        final port = await txn.query('network_switch_ports', columns: ['id'],
          where: 'switch_id = ? AND port_number = ?', whereArgs: [switchId, switchPortNumber], limit: 1);
        if (port.isEmpty) throw StateError('منفذ السويتش المحدد غير مسجل.');
      }
      await txn.insert('network_outlet_jacks', {
        'id': id, 'outlet_id': outletId, 'jack_number': jackNumber,
        'usage_type': usageType, 'network_name': networkName?.trim(),
        'vlan_id': vlanId?.trim(), 'switch_id': switchId,
        'switch_port_number': switchPortNumber, 'status': 'active',
        'data_json': '{}', 'created_at': now, 'updated_at': now,
      });
      await _audit(txn, actorId: actorId, username: username,
        action: 'create_network_outlet_jack', entityType: 'network_outlet_jacks',
        entityId: id, details: {'outlet_id': outletId, 'jack_number': jackNumber, 'usage_type': usageType});
    });
    return id;
  }

  Future<void> _ensureEndpointAvailable(
    Transaction txn, String type, String id, String? port,
  ) async {
    final normalizedPort = (port ?? '').trim();
    if (type == 'device' && normalizedPort.isEmpty) {
      throw ArgumentError('حدد منفذ الجهاز مثل LAN1 أو NIC1.');
    }
    if (type == 'patch_panel_port' && !{'front','rear'}.contains(normalizedPort)) {
      throw ArgumentError('حدد جهة منفذ Patch Panel: أمامية أو خلفية.');
    }
    final existingCable = await txn.rawQuery('''SELECT id FROM network_cables
      WHERE status IN ('installed','faulty') AND (
        (endpoint_a_type=? AND endpoint_a_id=? AND COALESCE(endpoint_a_port,'')=?)
        OR (endpoint_b_type=? AND endpoint_b_id=? AND COALESCE(endpoint_b_port,'')=?)
      ) LIMIT 1''', [type,id,normalizedPort,type,id,normalizedPort]);
    if (existingCable.isNotEmpty) throw StateError('المنفذ المحدد مشغول بكابل مسجل مسبقاً.');
    final existingSegment = await txn.rawQuery('''SELECT id FROM network_cable_route_segments
      WHERE status IN ('installed','faulty') AND (
        (from_type=? AND from_id=? AND COALESCE(from_port,'')=?)
        OR (to_type=? AND to_id=? AND COALESCE(to_port,'')=?)
      ) LIMIT 1''', [type,id,normalizedPort,type,id,normalizedPort]);
    if (existingSegment.isNotEmpty) throw StateError('المنفذ المحدد مشغول ضمن مسار تمديد آخر.');
  }

  Future<void> _validateEndpoint(
    Transaction txn, String type, String id, String? port,
  ) async {
    if (!endpointTypes.contains(type)) throw ArgumentError('نوع طرف الكابل غير مدعوم.');
    if (id.trim().isEmpty) throw ArgumentError('يجب تحديد طرفي الكابل.');
    final table = switch (type) {
      'device' => 'devices',
      'outlet_jack' || 'outlet_back' => 'network_outlet_jacks',
      'switch_port' => 'network_switch_ports',
      _ => throw ArgumentError('نوع طرف الكابل غير مدعوم.'),
    };
    final rows = await txn.query(table, columns: ['id'],
        where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) throw StateError('أحد طرفي الكابل غير موجود في السجل.');
    if (type == 'device' && (port == null || port.trim().isEmpty)) {
      throw ArgumentError('حدد منفذ الجهاز مثل LAN1 أو NIC1.');
    }
  }

  bool _validConnection(String kind, String a, String b) {
    final pair = {a, b};
    return switch (kind) {
      'computer_to_outlet' => pair.length == 2 && pair.containsAll({'device', 'outlet_jack'}),
      'outlet_to_switch' => pair.length == 2 && pair.containsAll({'outlet_back', 'switch_port'}),
      'switch_to_switch' => a == 'switch_port' && b == 'switch_port',
      'switch_to_hub' || 'hub_to_switch' =>
        pair.length == 2 && pair.containsAll({'switch_port', 'device'}),
      'hub_to_hub' || 'device_to_device' => a == 'device' && b == 'device',
      'other' => true,
      _ => false,
    };
  }

  Future<String> createCable({
    required String cableNumber,
    required String connectionType,
    required String endpointAType,
    required String endpointAId,
    String? endpointAPort,
    required String endpointBType,
    required String endpointBId,
    String? endpointBPort,
    required String cableType,
    required double lengthMeters,
    required String lengthKind,
    required String usageType,
    String status = 'installed',
    String? reason,
    Map<String, Object?> metadata = const {},
    String? stockItemId,
    String? stockWarehouseId,
    required String actorId,
    required String username,
  }) async {
    if (!connectionTypes.contains(connectionType)) throw ArgumentError('نوع التوصيل غير معروف.');
    if (!_validConnection(connectionType, endpointAType, endpointBType)) {
      throw ArgumentError('نوع طرفي الكابل لا يتوافق مع تصنيف التوصيل المحدد.');
    }
    if (lengthMeters <= 0 || !lengthMeters.isFinite) throw ArgumentError('طول الكابل يجب أن يكون رقماً موجباً.');
    if (!{'actual', 'estimated'}.contains(lengthKind)) throw ArgumentError('حدد إن كان الطول فعلياً أم تقديرياً.');
    if (!usageTypes.contains(usageType)) throw ArgumentError('نوع استخدام الكابل غير معروف.');
    if (!cableStatuses.contains(status)) throw ArgumentError('حالة الكابل غير معروفة.');
    if ((stockItemId == null) != (stockWarehouseId == null)) {
      throw ArgumentError('يجب تحديد صنف الكابل والمستودع معاً عند الصرف.');
    }
    if (stockItemId != null && lengthKind != 'actual') {
      throw ArgumentError('لا يمكن صرف طول تقديري من المستودع؛ أدخل الطول الفعلي أولاً.');
    }
    final id = _uuid.v4(), now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      await _validateEndpoint(txn, endpointAType, endpointAId, endpointAPort);
      await _validateEndpoint(txn, endpointBType, endpointBId, endpointBPort);
      final duplicateNumber = await txn.rawQuery('''SELECT id FROM network_cable_route_segments WHERE lower(cable_number)=lower(?) LIMIT 1''', [cableNumber.trim()]);
      if (duplicateNumber.isNotEmpty) throw StateError('رقم الكابل مستخدم مسبقاً ضمن مسار تمديد.');
      await _ensureEndpointAvailable(txn, endpointAType, endpointAId, endpointAPort);
      await _ensureEndpointAvailable(txn, endpointBType, endpointBId, endpointBPort);
      String? stockMovementNumber;
      if (stockItemId != null && stockWarehouseId != null) {
        final stockRows = await txn.query('stock_items',
          columns: ['id', 'name', 'unit', 'track_serial'],
          where: 'id = ? AND is_active = 1', whereArgs: [stockItemId], limit: 1);
        if (stockRows.isEmpty) throw StateError('صنف الكابل غير موجود أو غير نشط.');
        final stockItem = stockRows.single;
        final unit = stockItem['unit']?.toString().trim().toLowerCase() ?? '';
        if (!{'متر', 'm', 'meter', 'meters'}.contains(unit)) {
          throw StateError('يجب أن تكون وحدة صنف الكابل «متر» حتى يطابق الصرف طول التمديد.');
        }
        if ((stockItem['track_serial'] as int? ?? 0) == 1) {
          throw StateError('لا يمكن صرف كابل من صنف يتطلب تتبعاً تسلسلياً.');
        }
        final warehouseRows = await txn.query('warehouses',
          columns: ['id'], where: 'id = ? AND is_active = 1',
          whereArgs: [stockWarehouseId], limit: 1);
        if (warehouseRows.isEmpty) throw StateError('المستودع المحدد غير موجود أو غير نشط.');
        var balances = await txn.query('stock_balances',
          where: 'item_id = ? AND warehouse_id = ?',
          whereArgs: [stockItemId, stockWarehouseId], limit: 1);
        if (balances.isEmpty) {
          await txn.insert('stock_balances', {
            'id': _uuid.v4(), 'item_id': stockItemId,
            'warehouse_id': stockWarehouseId, 'quantity': 0,
            'reserved_quantity': 0, 'updated_at': now,
          });
          balances = await txn.query('stock_balances',
            where: 'item_id = ? AND warehouse_id = ?',
            whereArgs: [stockItemId, stockWarehouseId], limit: 1);
        }
        final balance = balances.single;
        final available = (balance['quantity'] as num).toDouble() -
            (balance['reserved_quantity'] as num).toDouble();
        if (available + 0.0000001 < lengthMeters) {
          throw StateError('رصيد الكابل غير كافٍ. المتاح: $available متر، والمطلوب: $lengthMeters متر.');
        }
        stockMovementNumber = await _nextStockMovementNumber(txn);
        await txn.rawUpdate(
          'UPDATE stock_balances SET quantity = quantity - ?, updated_at = ? WHERE id = ?',
          [lengthMeters, now, balance['id']],
        );
        await txn.insert('stock_movements', {
          'id': _uuid.v4(), 'movement_number': stockMovementNumber,
          'movement_type': 'issue', 'item_id': stockItemId,
          'source_warehouse_id': stockWarehouseId, 'destination_warehouse_id': null,
          'quantity': lengthMeters, 'reference_number': cableNumber.trim(),
          'reason': 'صرف كابل لتمديد شبكة: ${cableNumber.trim()}',
          'actor_id': actorId, 'actor_username': username,
          'data_json': jsonEncode({'cable_id': id, 'cable_type': cableType, 'connection_type': connectionType}),
          'created_at': now,
        });
      }
      await txn.insert('network_cables', {
        'id': id, 'cable_number': _requiredText(cableNumber, 'رقم الكابل'),
        'connection_type': connectionType,
        'endpoint_a_type': endpointAType, 'endpoint_a_id': endpointAId,
        'endpoint_a_port': endpointAPort?.trim(),
        'endpoint_b_type': endpointBType, 'endpoint_b_id': endpointBId,
        'endpoint_b_port': endpointBPort?.trim(),
        'cable_type': _requiredText(cableType, 'نوع الكابل'),
        'length_m': lengthMeters, 'length_kind': lengthKind,
        'usage_type': usageType, 'status': status,
        'stock_item_id': stockItemId, 'stock_warehouse_id': stockWarehouseId,
        'stock_movement_number': stockMovementNumber,
        'data_json': jsonEncode(metadata), 'created_at': now, 'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.abort);
      final snapshot = {
        'cable_number': cableNumber.trim(), 'connection_type': connectionType,
        'endpoint_a_type': endpointAType, 'endpoint_a_id': endpointAId,
        'endpoint_a_port': endpointAPort, 'endpoint_b_type': endpointBType,
        'endpoint_b_id': endpointBId, 'endpoint_b_port': endpointBPort,
        'cable_type': cableType, 'length_m': lengthMeters,
        'length_kind': lengthKind, 'usage_type': usageType, 'status': status,
        'stock_item_id': stockItemId, 'stock_warehouse_id': stockWarehouseId,
        'stock_movement_number': stockMovementNumber, 'metadata': metadata,
      };
      await txn.insert('network_cable_history', {
        'id': _uuid.v4(), 'cable_id': id, 'action': 'register',
        'old_data_json': '{}', 'new_data_json': jsonEncode(snapshot),
        'reason': reason, 'actor_id': actorId, 'actor_username': username,
        'created_at': now,
      });
      await _audit(txn, actorId: actorId, username: username,
        action: 'register_network_cable', entityType: 'network_cables',
        entityId: id, details: snapshot);
    });
    return id;
  }

  Future<void> updateCableStatus({
    required String cableId,
    required String status,
    required String reason,
    required String actorId,
    required String username,
  }) async {
    if (!cableStatuses.contains(status)) throw ArgumentError('حالة الكابل غير معروفة.');
    final now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      final rows = await txn.query('network_cables', where: 'id = ?', whereArgs: [cableId], limit: 1);
      if (rows.isEmpty) throw StateError('الكابل المحدد غير موجود.');
      final old = rows.first;
      final oldSnapshot = Map<String, Object?>.from(old);
      await txn.update('network_cables', {'status': status, 'updated_at': now},
          where: 'id = ?', whereArgs: [cableId]);
      final newSnapshot = {...oldSnapshot, 'status': status, 'updated_at': now};
      await txn.insert('network_cable_history', {
        'id': _uuid.v4(), 'cable_id': cableId, 'action': 'status_change',
        'old_data_json': jsonEncode(oldSnapshot), 'new_data_json': jsonEncode(newSnapshot),
        'reason': _requiredText(reason, 'سبب تغيير الحالة'),
        'actor_id': actorId, 'actor_username': username, 'created_at': now,
      });
      await _audit(txn, actorId: actorId, username: username,
        action: 'update_network_cable_status', entityType: 'network_cables',
        entityId: cableId, details: {'from': old['status'], 'to': status, 'reason': reason});
    });
  }

  Future<List<Map<String, Object?>>> outlets({
    required String actorId,
    required String username,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.rawQuery('''
        SELECT o.id AS outlet_id, o.outlet_number, o.label, o.status AS outlet_status,
          r.room_number, r.name AS room_name, f.floor_number, b.building_code,
          b.id AS building_id, f.id AS floor_id, r.id AS room_id,
          b.name AS building_name, j.id AS jack_id, j.jack_number, j.usage_type,
          j.network_name, j.vlan_id, j.switch_id, j.switch_port_number, s.switch_number, j.status AS jack_status
        FROM network_outlets o
        JOIN network_rooms r ON r.id=o.room_id
        JOIN network_floors f ON f.id=r.floor_id
        JOIN network_buildings b ON b.id=f.building_id
        LEFT JOIN network_outlet_jacks j ON j.outlet_id=o.id
        LEFT JOIN network_switches s ON s.id=j.switch_id
        ORDER BY b.building_code, f.floor_number, r.room_number, o.outlet_number, j.jack_number
      ''');
    });
  }

  Future<String> _nextStockMovementNumber(Transaction txn) async {
    final now = DateTime.now().toUtc();
    final stamp = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final rows = await txn.rawQuery(
      'SELECT COUNT(*) AS total FROM stock_movements WHERE movement_number LIKE ?',
      ['STK-$stamp-%'],
    );
    final count = (rows.single['total'] as num).toInt() + 1;
    return 'STK-$stamp-${count.toString().padLeft(4, '0')}';
  }

  Future<String> _endpointLabel(Transaction txn, String type, String id, String? port) async {
    if (type == 'device') {
      final rows = await txn.query('devices', columns: ['name', 'asset_number'],
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 'جهاز غير معروف';
      final asset = rows.first['asset_number']?.toString();
      return '${rows.first['name']}${asset == null || asset.isEmpty ? '' : ' — $asset'}${port == null || port.isEmpty ? '' : ' / $port'}';
    }
    if (type == 'switch_port') {
      final rows = await txn.rawQuery('''
        SELECT s.switch_number, s.name, p.port_number
        FROM network_switch_ports p JOIN network_switches s ON s.id=p.switch_id
        WHERE p.id = ? LIMIT 1
      ''', [id]);
      if (rows.isEmpty) return 'منفذ سويتش غير معروف';
      return '${rows.first['switch_number']} — منفذ ${rows.first['port_number']}';
    }
    if (type == 'patch_panel_port') {
      final rows = await txn.rawQuery('''SELECT p.panel_code, p.name, pp.port_number
        FROM network_patch_panel_ports pp JOIN network_patch_panels p ON p.id=pp.panel_id
        WHERE pp.id=? LIMIT 1''', [id]);
      if (rows.isEmpty) return 'منفذ Patch Panel غير معروف';
      final side = port == 'rear' ? 'خلفي' : (port == 'front' ? 'أمامي' : '');
      return '${rows.first['panel_code']} — منفذ ${rows.first['port_number']} ${side.isEmpty ? '' : '($side)'}';
    }
    final rows = await txn.rawQuery('''
      SELECT b.building_code, r.room_number, o.outlet_number, j.jack_number
      FROM network_outlet_jacks j
      JOIN network_outlets o ON o.id=j.outlet_id
      JOIN network_rooms r ON r.id=o.room_id
      JOIN network_floors f ON f.id=r.floor_id
      JOIN network_buildings b ON b.id=f.building_id
      WHERE j.id = ? LIMIT 1
    ''', [id]);
    if (rows.isEmpty) return 'مقبس شبكة غير معروف';
    final side = type == 'outlet_back' ? 'الجهة الخلفية' : 'واجهة المقبس';
    return '$side — ${rows.first['building_code']} / غرفة ${rows.first['room_number']} / نقطة ${rows.first['outlet_number']} / RJ45 ${rows.first['jack_number']}';
  }

  Future<List<Map<String, Object?>>> cables({
    required String actorId,
    required String username,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      final rows = await txn.query('network_cables', orderBy: 'cable_number COLLATE NOCASE');
      final result = <Map<String, Object?>>[];
      for (final row in rows) {
        final item = Map<String, Object?>.from(row);
        item['endpoint_a_label'] = await _endpointLabel(
          txn, row['endpoint_a_type'].toString(), row['endpoint_a_id'].toString(),
          row['endpoint_a_port']?.toString(),
        );
        item['endpoint_b_label'] = await _endpointLabel(
          txn, row['endpoint_b_type'].toString(), row['endpoint_b_id'].toString(),
          row['endpoint_b_port']?.toString(),
        );
        result.add(item);
      }
      return result;
    });
  }

  Future<List<Map<String, Object?>>> cableLengthSummary({
    required String actorId,
    required String username,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.rawQuery('''
        WITH all_cables AS (
          SELECT id, cable_type, usage_type, length_kind, status, length_m,
            endpoint_a_type AS from_type, endpoint_a_id AS from_id,
            endpoint_b_type AS to_type, endpoint_b_id AS to_id
          FROM network_cables
          UNION ALL
          SELECT s.id, s.cable_type, r.usage_type, s.length_kind, s.status, s.length_m,
            s.from_type, s.from_id, s.to_type, s.to_id
          FROM network_cable_route_segments s
          JOIN network_cable_routes r ON r.id=s.route_id
        )
        SELECT
          COALESCE(rf.id, rt.id, rpf.id, rpt.id) AS room_id,
          COALESCE(bf.building_code, bt.building_code, bpf.building_code, bpt.building_code) AS building_code,
          COALESCE(bf.name, bt.name, bpf.name, bpt.name) AS building_name,
          COALESCE(ff.floor_number, ft.floor_number, fpf.floor_number, fpt.floor_number) AS floor_number,
          COALESCE(rf.room_number, rt.room_number, rpf.room_number, rpt.room_number) AS room_number,
          c.cable_type, c.usage_type, c.length_kind, c.status,
          COUNT(c.id) AS cable_count, SUM(c.length_m) AS total_meters
        FROM all_cables c
        LEFT JOIN network_outlet_jacks jf ON c.from_type IN ('outlet_jack','outlet_back') AND jf.id=c.from_id
        LEFT JOIN network_outlets ofr ON ofr.id=jf.outlet_id
        LEFT JOIN network_rooms rf ON rf.id=ofr.room_id
        LEFT JOIN network_floors ff ON ff.id=rf.floor_id
        LEFT JOIN network_buildings bf ON bf.id=ff.building_id
        LEFT JOIN network_outlet_jacks jt ON c.to_type IN ('outlet_jack','outlet_back') AND jt.id=c.to_id
        LEFT JOIN network_outlets otr ON otr.id=jt.outlet_id
        LEFT JOIN network_rooms rt ON rt.id=otr.room_id
        LEFT JOIN network_floors ft ON ft.id=rt.floor_id
        LEFT JOIN network_buildings bt ON bt.id=ft.building_id
        LEFT JOIN network_patch_panel_ports ppf ON c.from_type='patch_panel_port' AND ppf.id=c.from_id
        LEFT JOIN network_patch_panels ppfp ON ppfp.id=ppf.panel_id
        LEFT JOIN network_racks rckf ON rckf.id=ppfp.rack_id
        LEFT JOIN network_rooms rpf ON rpf.id=rckf.room_id
        LEFT JOIN network_floors fpf ON fpf.id=rpf.floor_id
        LEFT JOIN network_buildings bpf ON bpf.id=fpf.building_id
        LEFT JOIN network_patch_panel_ports ppt ON c.to_type='patch_panel_port' AND ppt.id=c.to_id
        LEFT JOIN network_patch_panels pptp ON pptp.id=ppt.panel_id
        LEFT JOIN network_racks rckt ON rckt.id=pptp.rack_id
        LEFT JOIN network_rooms rpt ON rpt.id=rckt.room_id
        LEFT JOIN network_floors fpt ON fpt.id=rpt.floor_id
        LEFT JOIN network_buildings bpt ON bpt.id=fpt.building_id
        GROUP BY COALESCE(rf.id, rt.id, rpf.id, rpt.id),
          c.cable_type, c.usage_type, c.length_kind, c.status
        ORDER BY building_code, floor_number, room_number, c.cable_type, c.length_kind
      ''');
    });
  }

  Future<List<Map<String, Object?>>> cableHistory({
    required String cableId,
    required String actorId,
    required String username,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.query('network_cable_history',
        where: 'cable_id = ?', whereArgs: [cableId], orderBy: 'created_at');
    });
  }
  Future<List<Map<String, Object?>>> buildings({required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.query('network_buildings', orderBy: 'building_code COLLATE NOCASE');
    });
  }

  Future<List<Map<String, Object?>>> floors({required String buildingId, required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.query('network_floors', where: 'building_id = ?', whereArgs: [buildingId], orderBy: 'floor_number');
    });
  }

  Future<List<Map<String, Object?>>> rooms({required String floorId, required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.query('network_rooms', where: 'floor_id = ?', whereArgs: [floorId], orderBy: 'room_number COLLATE NOCASE');
    });
  }

  Future<List<Map<String, Object?>>> stockItems({required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.query('stock_items',
        where: "is_active = 1 AND track_serial = 0 AND lower(unit) IN ('متر','m','meter','meters')",
        orderBy: 'name COLLATE NOCASE');
    });
  }

  Future<List<Map<String, Object?>>> warehouses({required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.query('warehouses', where: 'is_active = 1', orderBy: 'name COLLATE NOCASE');
    });
  }

  Future<List<Map<String, Object?>>> devices({required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.query('devices', columns: ['id', 'name', 'category', 'asset_number'],
        orderBy: 'name COLLATE NOCASE');
    });
  }

  Future<List<Map<String, Object?>>> switchPorts({required String actorId, required String username}) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireReader(txn, actorId: actorId, username: username);
      return txn.rawQuery('''
        SELECT p.id, p.port_number, s.switch_number, s.name AS switch_name
        FROM network_switch_ports p
        JOIN network_switches s ON s.id = p.switch_id
        ORDER BY s.switch_number, p.port_number
      ''');
    });
  }

}
