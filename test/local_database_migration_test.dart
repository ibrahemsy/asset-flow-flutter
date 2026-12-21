import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_database_key_store.dart';

class _MemorySecureStore implements SecureKeyValueStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late String databasePath;
  late LocalDatabase activeDatabase;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('asset_flow_migration_');
    databasePath = '${temp.path}/migration.sqlite3';
    activeDatabase = LocalDatabase.forTesting(databasePath);
  });

  tearDown(() async {
    await activeDatabase.close();
    if (await temp.exists()) {
      await temp.delete(recursive: true);
    }
  });

  test('version 11 upgrades schema and links only unambiguous legacy custody movements through the current schema',
      () async {
    final oldDatabase = await activeDatabase.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await oldDatabase.insert('employees', {
      'id': 'legacy-employee-1',
      'employee_number': 'LEG-001',
      'full_name': 'موظف قديم',
      'department': 'الدعم الفني',
      'status': 'active',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });


    await oldDatabase.insert('employees', {
      'id': 'legacy-employee-2', 'employee_number': 'LEG-002',
      'full_name': 'أحمد', 'status': 'active', 'data_json': '{}',
      'created_at': now, 'updated_at': now,
    });
    await oldDatabase.insert('employees', {
      'id': 'legacy-employee-3', 'employee_number': 'LEG-003',
      'full_name': 'أحمد', 'status': 'active', 'data_json': '{}',
      'created_at': now, 'updated_at': now,
    });
    for (final row in [
      {'id':'legacy-device-1','name':'جهاز قديم','assigned_employee':'موظف قديم'},
      {'id':'ambiguous-device-1','name':'جهاز ملتبس','assigned_employee':'أحمد'},
    ]) {
      await oldDatabase.insert('devices', {
        ...row, 'asset_number':row['id'], 'barcode':null, 'serial_number':null,
        'category':'حاسوب', 'status':'بعهدة موظف', 'location':'المكتب',
        'data_json':'{}', 'created_at':now, 'updated_at':now,
      });
    }

    // Legacy custody movement JSON stored names but not stable employee IDs.
    await oldDatabase.insert('movements', {
      'id': 'legacy-handover-unique',
      'reference_number': 'HND-LEGACY-001',
      'type': 'handover',
      'device_id': 'legacy-device-1',
      'date': now,
      'data_json': jsonEncode({'employee': 'موظف قديم', 'accessories': 'شاحن'}),
      'created_at': now,
    });
    await oldDatabase.insert('movements', {
      'id': 'legacy-handover-ambiguous',
      'reference_number': 'HND-LEGACY-002',
      'type': 'handover',
      'device_id': 'ambiguous-device-1',
      'date': now,
      'data_json': jsonEncode({'employee': 'أحمد'}),
      'created_at': now,
    });
    await oldDatabase.insert('movements', {
      'id': 'legacy-transfer-mixed',
      'reference_number': 'TRF-LEGACY-001',
      'type': 'transfer',
      'device_id': 'legacy-device-1',
      'date': now,
      'data_json': jsonEncode({'from': 'أحمد', 'to': 'موظف قديم'}),
      'created_at': now,
    });

    // Recreate the schema shape immediately before migration 12. The old
    // database has department text only and no component history tables.
    await oldDatabase.execute('PRAGMA foreign_keys = OFF');
    await oldDatabase.execute('DROP TABLE employee_department_movements');
    await oldDatabase.execute('DROP TABLE departments');
    await oldDatabase.execute('''
      CREATE TABLE employees_v11 (
        id TEXT PRIMARY KEY,
        employee_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        full_name TEXT NOT NULL,
        department TEXT,
        job_title TEXT,
        phone TEXT,
        email TEXT,
        status TEXT NOT NULL DEFAULT 'active',
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await oldDatabase.execute('''
      INSERT INTO employees_v11 (
        id, employee_number, full_name, department, job_title, phone, email,
        status, data_json, created_at, updated_at
      )
      SELECT
        id, employee_number, full_name, department, job_title, phone, email,
        status, data_json, created_at, updated_at
      FROM employees
    ''');
    await oldDatabase.execute('DROP TABLE employees');
    await oldDatabase.execute('ALTER TABLE employees_v11 RENAME TO employees');
    await oldDatabase.execute(
      'CREATE INDEX employees_name_idx ON employees(full_name COLLATE NOCASE)',
    );
    await oldDatabase.execute('DROP TABLE device_component_movements');
    await oldDatabase.execute('DROP TABLE device_components');
    await oldDatabase.execute('DROP TABLE stock_item_serials');
    await oldDatabase.execute('PRAGMA user_version = 11');
    await activeDatabase.close();

    activeDatabase = LocalDatabase.forTesting(databasePath);
    final upgraded = await activeDatabase.database;

    final version = await upgraded.rawQuery('PRAGMA user_version');
    expect(version.single.values.single, 23);

    
    final assigned = (await upgraded.query('devices', where: "id = ?", whereArgs: ['legacy-device-1'])).single;
    expect(assigned['assigned_employee_id'], 'legacy-employee-1');
    final ambiguous = (await upgraded.query('devices', where: "id = ?", whereArgs: ['ambiguous-device-1'])).single;
    expect(ambiguous['assigned_employee_id'], isNull);

    final uniqueMovement = (await upgraded.query(
      'movements',
      where: 'id = ?',
      whereArgs: ['legacy-handover-unique'],
    )).single;
    final uniqueDetails = jsonDecode(uniqueMovement['data_json'] as String) as Map<String, dynamic>;
    expect(uniqueDetails['employee_id'], 'legacy-employee-1');
    expect(uniqueDetails['accessories'], 'شاحن');

    final ambiguousMovement = (await upgraded.query(
      'movements',
      where: 'id = ?',
      whereArgs: ['legacy-handover-ambiguous'],
    )).single;
    final ambiguousDetails = jsonDecode(ambiguousMovement['data_json'] as String) as Map<String, dynamic>;
    expect(ambiguousDetails.containsKey('employee_id'), isFalse);

    final mixedTransfer = (await upgraded.query(
      'movements',
      where: 'id = ?',
      whereArgs: ['legacy-transfer-mixed'],
    )).single;
    final transferDetails = jsonDecode(mixedTransfer['data_json'] as String) as Map<String, dynamic>;
    expect(transferDetails.containsKey('from_employee_id'), isFalse);
    expect(transferDetails['to_employee_id'], 'legacy-employee-1');

    final employee = (await upgraded.query(
      'employees',
      where: 'id = ?',
      whereArgs: ['legacy-employee-1'],
    )).single;
    expect(employee['department'], 'الدعم الفني');
    expect(employee['department_id'], isNotNull);

    final departments = await upgraded.query(
      'departments',
      where: 'id = ?',
      whereArgs: [employee['department_id']],
    );
    expect(departments.single['name'], 'الدعم الفني');

    final tables = await upgraded.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final tableNames = tables.map((row) => row['name'].toString()).toSet();
    expect(tableNames, containsAll([
      'departments',
      'employee_department_movements',
      'device_components',
      'device_component_movements',
      'stock_item_serials',
    ]));

    final indexes = await upgraded.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'index'",
    );
    expect(
      indexes.map((row) => row['name'].toString()),
      containsAll(['employee_department_history_idx', 'stock_item_serials_item_status_idx', 'stock_item_serials_employee_idx']),
    );
    expect(await upgraded.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    expect(
      (await upgraded.rawQuery('PRAGMA integrity_check')).single.values.single,
      'ok',
    );
  });

  test('version 14 database migrates employee and serial references in the current schema', () async {
    final oldDatabase = await activeDatabase.database;
    final now = DateTime.now().toUtc().toIso8601String();
    for (final employee in [
      {'id': 'v14-unique', 'employee_number': 'V14-001', 'full_name': 'موظف منفرد'},
      {'id': 'v14-duplicate-a', 'employee_number': 'V14-002', 'full_name': 'أحمد'},
      {'id': 'v14-duplicate-b', 'employee_number': 'V14-003', 'full_name': 'أحمد'},
    ]) {
      await oldDatabase.insert('employees', {
        ...employee,
        'status': 'active',
        'data_json': '{}',
        'created_at': now,
        'updated_at': now,
      });
    }
    await oldDatabase.insert('devices', {
      'id': 'v14-device',
      'asset_number': 'V14-DEVICE-001',
      'name': 'جهاز من قاعدة الإصدار 14',
      'category': 'حاسوب',
      'status': 'متاح',
      'assigned_employee': null,
      'location': 'المكتب',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await oldDatabase.insert('movements', {
      'id': 'v14-unique-handover',
      'reference_number': 'HND-V14-001',
      'type': 'handover',
      'device_id': 'v14-device',
      'date': now,
      'data_json': jsonEncode({'employee': 'موظف منفرد'}),
      'created_at': now,
    });
    await oldDatabase.insert('movements', {
      'id': 'v14-ambiguous-handover',
      'reference_number': 'HND-V14-002',
      'type': 'handover',
      'device_id': 'v14-device',
      'date': now,
      'data_json': jsonEncode({'employee': 'أحمد'}),
      'created_at': now,
    });

    await oldDatabase.execute('PRAGMA user_version = 14');
    await activeDatabase.close();
    activeDatabase = LocalDatabase.forTesting(databasePath);
    final upgraded = await activeDatabase.database;

    expect((await upgraded.rawQuery('PRAGMA user_version')).single.values.single, 23);
    final unique = (await upgraded.query(
      'movements',
      where: 'id = ?',
      whereArgs: ['v14-unique-handover'],
    )).single;
    expect(
      (jsonDecode(unique['data_json'] as String) as Map<String, dynamic>)['employee_id'],
      'v14-unique',
    );
    final ambiguous = (await upgraded.query(
      'movements',
      where: 'id = ?',
      whereArgs: ['v14-ambiguous-handover'],
    )).single;
    expect(
      (jsonDecode(ambiguous['data_json'] as String) as Map<String, dynamic>)
          .containsKey('employee_id'),
      isFalse,
    );
    expect(await upgraded.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    expect(
      (await upgraded.rawQuery('PRAGMA integrity_check')).single.values.single,
      'ok',
    );
  });

  test('version 15 backfills serial stock employee IDs only for unique names in the current schema', () async {
    final oldDatabase = await activeDatabase.database;
    final now = DateTime.now().toUtc().toIso8601String();
    for (final employee in [
      {'id': 'v15-unique', 'employee_number': 'V15-001', 'full_name': 'موظف منفرد'},
      {'id': 'v15-duplicate-a', 'employee_number': 'V15-002', 'full_name': 'أحمد'},
      {'id': 'v15-duplicate-b', 'employee_number': 'V15-003', 'full_name': 'أحمد'},
    ]) {
      await oldDatabase.insert('employees', {
        ...employee,
        'status': 'active',
        'data_json': '{}',
        'created_at': now,
        'updated_at': now,
      });
    }
    await oldDatabase.insert('stock_items', {
      'id': 'v15-serial-item',
      'item_code': 'V15-SERIAL',
      'name': 'قطعة تسلسلية قديمة',
      'category': 'اختبار',
      'unit': 'قطعة',
      'track_serial': 1,
      'minimum_quantity': 0,
      'compatibility_json': '[]',
      'data_json': '{}',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });
    await oldDatabase.insert('stock_item_serials', {
      'id': 'v15-serial-unique',
      'item_id': 'v15-serial-item',
      'serial_number': 'V15-UNIQUE-001',
      'warehouse_id': null,
      'status': 'issued',
      'assigned_employee': 'موظف منفرد',
      'last_movement_number': 'STK-V15-001',
      'created_at': now,
      'updated_at': now,
    });
    await oldDatabase.insert('stock_item_serials', {
      'id': 'v15-serial-ambiguous',
      'item_id': 'v15-serial-item',
      'serial_number': 'V15-AMBIGUOUS-001',
      'warehouse_id': null,
      'status': 'issued',
      'assigned_employee': 'أحمد',
      'last_movement_number': 'STK-V15-002',
      'created_at': now,
      'updated_at': now,
    });

    // Recreate the v15 table shape without the v16 foreign-key column.
    // Rebuild instead of DROP COLUMN because SQLite does not allow dropping a
    // column that participates in a foreign-key constraint.
    await oldDatabase.execute('DROP INDEX IF EXISTS stock_item_serials_employee_idx');
    await oldDatabase.execute(
      'ALTER TABLE stock_item_serials RENAME TO stock_item_serials_v16_test_backup',
    );
    await oldDatabase.execute('''
      CREATE TABLE stock_item_serials (
        id TEXT PRIMARY KEY,
        item_id TEXT NOT NULL,
        serial_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        warehouse_id TEXT,
        status TEXT NOT NULL DEFAULT 'available'
          CHECK (status IN ('available','issued','installed','maintenance','damaged','retired')),
        assigned_device_id TEXT,
        assigned_employee TEXT,
        last_movement_number TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(item_id) REFERENCES stock_items(id) ON DELETE RESTRICT,
        FOREIGN KEY(warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT,
        FOREIGN KEY(assigned_device_id) REFERENCES devices(id) ON DELETE RESTRICT
      )
    ''');
    await oldDatabase.execute('''
      INSERT INTO stock_item_serials (
        id, item_id, serial_number, warehouse_id, status, assigned_device_id,
        assigned_employee, last_movement_number, notes, created_at, updated_at
      )
      SELECT
        id, item_id, serial_number, warehouse_id, status, assigned_device_id,
        assigned_employee, last_movement_number, notes, created_at, updated_at
      FROM stock_item_serials_v16_test_backup
    ''');
    await oldDatabase.execute('DROP TABLE stock_item_serials_v16_test_backup');
    await oldDatabase.execute(
      'CREATE INDEX stock_item_serials_item_status_idx ON stock_item_serials(item_id, status)',
    );
    await oldDatabase.execute(
      'CREATE INDEX stock_item_serials_warehouse_idx ON stock_item_serials(warehouse_id, status)',
    );
    await oldDatabase.execute(
      'CREATE INDEX stock_item_serials_device_idx ON stock_item_serials(assigned_device_id)',
    );
    await oldDatabase.execute('PRAGMA user_version = 15');
    await activeDatabase.close();
    activeDatabase = LocalDatabase.forTesting(databasePath);
    final upgraded = await activeDatabase.database;

    expect((await upgraded.rawQuery('PRAGMA user_version')).single.values.single, 23);
    final columns = await upgraded.rawQuery('PRAGMA table_info(stock_item_serials)');
    expect(columns.map((row) => row['name']), contains('assigned_employee_id'));

    final unique = (await upgraded.query(
      'stock_item_serials',
      where: 'id = ?',
      whereArgs: ['v15-serial-unique'],
    )).single;
    expect(unique['assigned_employee_id'], 'v15-unique');
    final ambiguous = (await upgraded.query(
      'stock_item_serials',
      where: 'id = ?',
      whereArgs: ['v15-serial-ambiguous'],
    )).single;
    expect(ambiguous['assigned_employee_id'], isNull);
    expect(await upgraded.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    expect(
      (await upgraded.rawQuery('PRAGMA integrity_check')).single.values.single,
      'ok',
    );
  });


  test('version 22 network tables upgrade without losing cabling records or history', () async {
    final oldDatabase = await activeDatabase.database;
    final now = DateTime.now().toUtc().toIso8601String();

    await oldDatabase.insert('network_buildings', {
      'id': 'v22-building', 'building_code': 'V22-BLD', 'name': 'Building',
      'data_json': '{}', 'created_at': now, 'updated_at': now,
    });
    await oldDatabase.insert('network_floors', {
      'id': 'v22-floor', 'building_id': 'v22-building', 'floor_number': '1',
      'data_json': '{}', 'created_at': now, 'updated_at': now,
    });
    await oldDatabase.insert('network_rooms', {
      'id': 'v22-room', 'floor_id': 'v22-floor', 'room_number': '101',
      'data_json': '{}', 'created_at': now, 'updated_at': now,
    });
    await oldDatabase.insert('network_outlets', {
      'id': 'v22-outlet', 'room_id': 'v22-room', 'outlet_number': 'A-01',
      'status': 'active', 'data_json': '{}', 'created_at': now, 'updated_at': now,
    });
    await oldDatabase.insert('network_outlet_jacks', {
      'id': 'v22-jack', 'outlet_id': 'v22-outlet', 'jack_number': 1,
      'usage_type': 'lan', 'network_name': 'LAN', 'status': 'active',
      'data_json': '{}', 'created_at': now, 'updated_at': now,
    });
    await oldDatabase.insert('network_cables', {
      'id': 'v22-cable', 'cable_number': 'V22-CAB-01',
      'connection_type': 'computer_to_outlet',
      'endpoint_a_type': 'device', 'endpoint_a_id': 'device-v22',
      'endpoint_a_port': 'NIC1', 'endpoint_b_type': 'outlet_jack',
      'endpoint_b_id': 'v22-jack', 'cable_type': 'Cat6',
      'length_m': 4, 'length_kind': 'actual', 'usage_type': 'lan',
      'status': 'installed', 'data_json': '{}', 'created_at': now,
      'updated_at': now,
    });
    await oldDatabase.insert('network_cable_history', {
      'id': 'v22-cable-history', 'cable_id': 'v22-cable',
      'action': 'created', 'old_data_json': '{}', 'new_data_json': '{}',
      'actor_username': 'migration-test', 'created_at': now,
    });
    await oldDatabase.insert('network_cable_routes', {
      'id': 'v22-route', 'route_code': 'V22-ROUTE', 'name': 'Route',
      'usage_type': 'lan', 'status': 'planned', 'data_json': '{}',
      'created_at': now, 'updated_at': now,
    });
    await oldDatabase.insert('network_cable_route_segments', {
      'id': 'v22-segment', 'route_id': 'v22-route', 'sequence_number': 1,
      'cable_number': 'V22-SEG-01', 'from_type': 'device',
      'from_id': 'device-v22', 'to_type': 'switch_port',
      'to_id': 'switch-v22-port-1', 'cable_type': 'Cat6',
      'length_m': 4, 'length_kind': 'actual', 'status': 'installed',
      'data_json': '{}', 'created_at': now,
    });
    await oldDatabase.insert('network_cable_route_segment_history', {
      'id': 'v22-segment-history', 'segment_id': 'v22-segment',
      'action': 'remove', 'old_data_json': '{}', 'new_data_json': '{}',
      'reason': 'migration test', 'actor_username': 'migration-test',
      'created_at': now,
    });

    // Reopen through the version 22 -> 23 migration path.
    await oldDatabase.execute('PRAGMA user_version = 22');
    await activeDatabase.close();
    activeDatabase = LocalDatabase.forTesting(databasePath);
    final upgraded = await activeDatabase.database;

    expect((await upgraded.rawQuery('PRAGMA user_version')).single.values.single, 23);
    expect((await upgraded.query('network_outlet_jacks', where: 'id = ?', whereArgs: ['v22-jack'])).single['network_name'], 'LAN');
    expect((await upgraded.query('network_cables', where: 'id = ?', whereArgs: ['v22-cable'])).single['cable_number'], 'V22-CAB-01');
    expect((await upgraded.query('network_cable_history', where: 'id = ?', whereArgs: ['v22-cable-history'])), hasLength(1));
    expect((await upgraded.query('network_cable_routes', where: 'id = ?', whereArgs: ['v22-route'])).single['route_code'], 'V22-ROUTE');
    expect((await upgraded.query('network_cable_route_segments', where: 'id = ?', whereArgs: ['v22-segment'])), hasLength(1));
    expect((await upgraded.query('network_cable_route_segment_history', where: 'id = ?', whereArgs: ['v22-segment-history'])), hasLength(1));

    await upgraded.update('network_outlet_jacks', {'usage_type': 'شبكة أجهزة طبية'}, where: 'id = ?', whereArgs: ['v22-jack']);
    await upgraded.update('network_cables', {'usage_type': 'شبكة أجهزة طبية'}, where: 'id = ?', whereArgs: ['v22-cable']);
    await upgraded.update('network_cable_routes', {'usage_type': 'شبكة أجهزة طبية'}, where: 'id = ?', whereArgs: ['v22-route']);
    expect((await upgraded.query('network_outlet_jacks', where: 'id = ?', whereArgs: ['v22-jack'])).single['usage_type'], 'شبكة أجهزة طبية');
    expect((await upgraded.query('network_cables', where: 'id = ?', whereArgs: ['v22-cable'])).single['usage_type'], 'شبكة أجهزة طبية');
    expect((await upgraded.query('network_cable_routes', where: 'id = ?', whereArgs: ['v22-route'])).single['usage_type'], 'شبكة أجهزة طبية');
    expect(await upgraded.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    expect((await upgraded.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');
  });

  test('encrypted local database uses the current schema version 23', () async {
    activeDatabase = LocalDatabase.forTesting(
      databasePath,
      enableEncryption: true,
      keyStore: LocalDatabaseKeyStore(storage: _MemorySecureStore()),
    );

    final encrypted = await activeDatabase.database;
    final version = await encrypted.rawQuery('PRAGMA user_version');
    expect(version.single.values.single, 23);

    final deviceColumns = await encrypted.rawQuery('PRAGMA table_info(devices)');
    expect(
      deviceColumns.map((row) => row['name']),
      contains('assigned_employee_id'),
    );
    expect(await encrypted.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

}
