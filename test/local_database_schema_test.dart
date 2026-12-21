import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temporaryDirectory;
  late LocalDatabase database;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('asset_flow_schema_');
    database = LocalDatabase.forTesting(
      '${temporaryDirectory.path}/schema.sqlite3',
    );
  });

  tearDown(() async {
    await database.close();
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('fresh SQLite database creates all required domain tables and indexes',
      () async {
    final db = await database.database;
    final version = await db.rawQuery('PRAGMA user_version');
    expect(version.single.values.single, 22);

    final tableRows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final tables = tableRows.map((row) => row['name'].toString()).toSet();

    final deviceColumns = await db.rawQuery('PRAGMA table_info(devices)');
    expect(deviceColumns.map((row) => row['name']), contains('assigned_employee_id'));
    final accessoryColumns = await db.rawQuery('PRAGMA table_info(asset_accessories)');
    expect(accessoryColumns.map((row) => row['name']), contains('assigned_employee_id'));
    final custodyColumns = await db.rawQuery('PRAGMA table_info(custody_documents)');
    expect(custodyColumns.map((row) => row['name']), containsAll(['employee_from_id', 'employee_to_id']));
    final accessoryMovementColumns = await db.rawQuery('PRAGMA table_info(accessory_movements)');
    expect(accessoryMovementColumns.map((row) => row['name']), containsAll(['from_employee_id', 'to_employee_id']));
    final serialColumns = await db.rawQuery('PRAGMA table_info(stock_item_serials)');
    expect(serialColumns.map((row) => row['name']), contains('assigned_employee_id'));
    final panelColumns = await db.rawQuery('PRAGMA table_info(network_patch_panels)');
    expect(panelColumns.map((row) => row['name']), containsAll(['rack_id','rack_unit','ports_count']));
    final segmentColumns = await db.rawQuery('PRAGMA table_info(network_cable_route_segments)');
    expect(segmentColumns.map((row) => row['name']), containsAll(['route_id','sequence_number','from_type','to_type','length_m']));
    expect(segmentColumns.map((row) => row['name']), containsAll(['stock_item_id','stock_warehouse_id','stock_movement_number']));
    final historyTables = await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
    expect(historyTables.map((row)=>row['name']), contains('network_cable_route_segment_history'));
    expect(historyTables.map((row)=>row['name']), contains('attachment_deletion_outbox'));
    expect(historyTables.map((row)=>row['name']), contains('custody_operation_outbox'));
    final cableColumns = await db.rawQuery('PRAGMA table_info(network_cables)');
    expect(cableColumns.map((row) => row['name']),
      containsAll(['stock_item_id', 'stock_warehouse_id', 'stock_movement_number']));

    const requiredTables = {
      'app_users',
      'local_password_recovery',
      'app_settings',
      'attachment_deletion_outbox',
      'custody_operation_outbox',
      'devices',
      'employees',
      'departments',
      'employee_department_movements',
      'custody_cards',
      'custody_documents',
      'custody_document_items',
      'movements',
      'maintenance_tickets',
      'phone_directory',
      'telecom_networks',
      'network_switches',
      'network_switch_ports',
      'network_buildings',
      'network_floors',
      'network_rooms',
      'network_outlets',
      'network_outlet_jacks',
      'network_cables',
      'network_cable_history',
      'pending_requests',
      'audit_logs',
      'attachments',
      'device_components',
      'device_component_movements',
      'asset_accessories',
      'accessory_movements',
      'asset_type_definitions',
      'warehouses',
      'stock_items',
      'stock_balances',
      'stock_movements',
      'stock_item_compatibility',
      'stock_item_serials',
    };

    expect(tables, containsAll(requiredTables));
    expect(tables, isNot(contains('accessory_movements_new')));

    final indexRows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'index'",
    );
    final indexes = indexRows.map((row) => row['name'].toString()).toSet();
    expect(
      indexes,
      containsAll({
        'devices_asset_number_unique',
        'devices_barcode_unique',
        'employees_name_idx',
        'attachments_entity_idx',
        'movements_device_date_idx',
        'maintenance_device_idx',
        'ports_switch_idx',
        'network_floors_building_idx',
        'network_rooms_floor_idx',
        'network_outlets_room_idx',
        'network_jacks_outlet_idx',
        'network_jacks_switch_idx',
        'network_jacks_switch_port_unique',
        'network_cables_endpoint_a_idx',
        'network_cables_endpoint_b_idx',
        'network_cables_status_idx',
        'network_cable_history_cable_date_idx',
        'pending_status_date_idx',
        'audit_created_at_idx',
        'employee_department_history_idx',
        'device_components_device_status_idx',
        'device_components_serial_idx',
        'device_component_movements_history_idx',
        'accessory_movements_accessory_date_idx',
        'accessory_movements_document_idx',
        'accessories_device_idx',
        'accessories_status_idx',
        'accessories_serial_idx',
        'asset_type_definitions_name_idx',
        'stock_balances_item_idx',
        'stock_movements_number_idx',
        'stock_item_compatibility_item_idx',
        'stock_item_compatibility_model_idx',
        'stock_movements_item_date_idx',
        'stock_movements_warehouse_date_idx',
        'stock_item_serials_item_status_idx',
        'stock_item_serials_warehouse_idx',
        'stock_item_serials_device_idx',
        'stock_item_serials_employee_idx',
        'custody_documents_date_idx',
        'custody_items_document_idx',
        'custody_items_device_idx',
      }),
    );
  });

  test('version 16 databases migrate through the current network schema', () async {
    final db = await database.database;
    await db.execute('DROP TRIGGER IF EXISTS network_cable_no_double_connection_insert');
    await db.execute('DROP TRIGGER IF EXISTS network_cable_no_double_connection_update');
    await db.execute('DROP TABLE network_cable_history');
    await db.execute('DROP TABLE network_cables');
    await db.execute('DROP TABLE network_outlet_jacks');
    await db.execute('DROP TABLE network_outlets');
    await db.execute('DROP TABLE network_rooms');
    await db.execute('DROP TABLE network_floors');
    await db.execute('DROP TABLE network_buildings');
    await db.execute('PRAGMA user_version = 16');
    await database.close();

    final upgraded = await database.database;
    expect((await upgraded.rawQuery('PRAGMA user_version')).single.values.single, 22);
    final tables = (await upgraded.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    )).map((row) => row['name'].toString()).toSet();
    expect(tables, containsAll({
      'network_buildings', 'network_floors', 'network_rooms',
      'network_outlets', 'network_outlet_jacks', 'network_cables',
      'network_cable_history',
    }));
    final routeSegmentColumns = await upgraded.rawQuery('PRAGMA table_info(network_cable_route_segments)');
    expect(routeSegmentColumns.map((row) => row['name']), containsAll(['stock_item_id','stock_warehouse_id','stock_movement_number']));
    expect(await upgraded.rawQuery('PRAGMA integrity_check'), isNotEmpty);
    expect((await upgraded.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');
  });

  test('fresh SQLite schema passes integrity and foreign-key checks', () async {
    final db = await database.database;
    final integrity = await db.rawQuery('PRAGMA integrity_check');
    expect(integrity.single.values.single, 'ok');

    final foreignKeyViolations = await db.rawQuery('PRAGMA foreign_key_check');
    expect(foreignKeyViolations, isEmpty);

    final foreignKeys = await db.rawQuery('PRAGMA foreign_keys');
    expect(foreignKeys.single.values.single, 1);
  });

  test('stock and custody records persist and can be queried by their keys',
      () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();

    await db.insert('warehouses', {
      'id': 'schema-warehouse',
      'code': 'WH-SCHEMA-TEST',
      'name': 'مستودع الاختبار',
      'warehouse_type': 'main',
      'is_active': 1,
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('stock_items', {
      'id': 'schema-stock-item',
      'item_code': 'RAM-DDR4-SCHEMA',
      'name': 'RAM DDR4',
      'category': 'قطع غيار',
      'unit': 'قطعة',
      'track_serial': 1,
      'is_active': 1,
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });

    final stockItem = await db.query(
      'stock_items',
      where: 'id = ?',
      whereArgs: ['schema-stock-item'],
    );
    expect(stockItem, hasLength(1));
    expect(stockItem.single['track_serial'], 1);

    final warehouse = await db.query(
      'warehouses',
      where: 'id = ?',
      whereArgs: ['schema-warehouse'],
    );
    expect(warehouse.single['name'], 'مستودع الاختبار');

    await db.insert('devices', {
      'id': 'schema-device',
      'asset_number': 'AST-SCHEMA-001',
      'name': 'حاسوب اختبار',
      'status': 'متاح',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('custody_documents', {
      'id': 'schema-document',
      'document_number': 'HND-SCHEMA-001',
      'document_type': 'handover',
      'employee_to': 'موظف اختبار',
      'document_date': now,
      'status': 'completed',
      'issued_by': 'مدير الاختبار',
      'data_json': '{}',
      'created_at': now,
    });
    await db.insert('custody_document_items', {
      'id': 'schema-document-item',
      'document_id': 'schema-document',
      'device_id': 'schema-device',
      'asset_number': 'AST-SCHEMA-001',
      'device_name': 'حاسوب اختبار',
      'action': 'handover',
    });

    final custodyRows = await db.rawQuery(
      'SELECT d.document_number, i.device_name, i.asset_number '
      'FROM custody_documents d '
      'JOIN custody_document_items i ON i.document_id = d.id '
      'WHERE d.id = ?',
      ['schema-document'],
    );
    expect(custodyRows, hasLength(1));
    expect(custodyRows.single['document_number'], 'HND-SCHEMA-001');
    expect(custodyRows.single['device_name'], 'حاسوب اختبار');
  });
}
