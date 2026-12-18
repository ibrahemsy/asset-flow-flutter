import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_inventory_service.dart';

void main() {
  late Directory temp;
  late LocalDatabase database;
  late LocalInventoryService inventory;
  late LocalUser director;
  late LocalAuthService auth;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('asset_flow_inventory_');
    database = LocalDatabase.forTesting('${temp.path}/inventory.sqlite3');
    auth = LocalAuthService(database: database);
    director = await auth.createFirstAdministrator(
      username: 'inventory.admin',
      displayName: 'مدير المستودع',
      password: 'InventoryPass123!',
    );
    inventory = LocalInventoryService(database: database);
    await inventory.saveWarehouse(
      id: 'main',
      code: 'WH-MAIN',
      name: 'المستودع الرئيسي',
      actorId: director.id,
      actorUsername: director.username,
    );
    await inventory.saveWarehouse(
      id: 'repair',
      code: 'WH-REPAIR',
      name: 'مستودع الصيانة',
      actorId: director.id,
      actorUsername: director.username,
      type: 'maintenance',
    );
    await inventory.saveItem(
      id: 'ram-ddr4-16',
      code: 'RAM-DDR4-16',
      name: 'ذاكرة RAM DDR4 16GB',
      category: 'قطع حاسوب',
      unit: 'قطعة',
      manufacturer: 'Test Vendor',
      model: 'DDR4-3200',
      minimumQuantity: 2,
      compatibleModels: ['Desktop DDR4'],
      actorId: director.id,
      actorUsername: director.username,
    );
  });

  tearDown(() async {
    await database.close();
    await temp.delete(recursive: true);
  });

  test('viewer cannot read private inventory and serial records', () async {
    final viewer = await auth.createUser(
      username: 'inventory.viewer',
      displayName: 'مشاهد المخزون',
      password: 'ViewerPass123!',
      role: 'viewer',
      actingAdministratorId: director.id,
    );
    await expectLater(
      inventory.serials(actorId: viewer.id, actorUsername: viewer.username),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      inventory.warehouses(actorId: viewer.id, actorUsername: viewer.username),
      throwsA(isA<StateError>()),
    );
  });

  test('receipts, transfers and issues update balances and keep ledger history', () async {
    final receipt = await inventory.receive(
      itemId: 'ram-ddr4-16',
      warehouseId: 'main',
      quantity: 10,
      actorId: director.id,
      actorUsername: director.username,
      referenceNumber: 'PO-100',
      reason: 'استلام مشتريات',
    );
    expect(receipt, 'PO-100');

    final transfer = await inventory.transfer(
      itemId: 'ram-ddr4-16',
      fromWarehouseId: 'main',
      toWarehouseId: 'repair',
      quantity: 3,
      actorId: director.id,
      actorUsername: director.username,
      reason: 'تغذية مستودع الصيانة',
    );
    expect(transfer, startsWith('STK-'));

    await inventory.issue(
      itemId: 'ram-ddr4-16',
      warehouseId: 'repair',
      quantity: 1,
      actorId: director.id,
      actorUsername: director.username,
      reason: 'صرف لفني الصيانة',
    );

    final balances = await inventory.balances(actorId: director.id, actorUsername: director.username);
    final main = balances.singleWhere((row) => row['warehouse_id'] == 'main');
    final repair = balances.singleWhere((row) => row['warehouse_id'] == 'repair');
    expect(main['quantity'], 7);
    expect(repair['quantity'], 2);

    final movements = await inventory.movements(itemId: 'ram-ddr4-16', actorId: director.id, actorUsername: director.username);
    expect(movements, hasLength(4));
    expect(movements.where((row) => row['movement_number'] == transfer), hasLength(2));
    expect(movements.map((row) => row['movement_type']).toSet(),
        containsAll(['receipt', 'transfer_out', 'transfer_in', 'issue']));
  });

  test('insufficient stock is rejected without changing balances or ledger', () async {
    await inventory.receive(
      itemId: 'ram-ddr4-16',
      warehouseId: 'main',
      quantity: 2,
      actorId: director.id,
      actorUsername: director.username,
    );
    await expectLater(
      inventory.issue(
        itemId: 'ram-ddr4-16',
        warehouseId: 'main',
        quantity: 3,
        actorId: director.id,
        actorUsername: director.username,
        reason: 'اختبار صرف زائد',
      ),
      throwsA(isA<StateError>()),
    );
    expect((await inventory.balances(actorId: director.id, actorUsername: director.username)).single['quantity'], 2);
    expect(await inventory.movements(itemId: 'ram-ddr4-16', actorId: director.id, actorUsername: director.username), hasLength(1));
  });

  test('negative and non-finite quantities are rejected', () async {
    await expectLater(
      inventory.receive(
        itemId: 'ram-ddr4-16',
        warehouseId: 'main',
        quantity: -1,
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      inventory.receive(
        itemId: 'ram-ddr4-16',
        warehouseId: 'main',
        quantity: double.infinity,
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<ArgumentError>()),
    );
    expect(await inventory.balances(actorId: director.id, actorUsername: director.username), isEmpty);
  });

  test('inactive warehouse cannot receive or issue stock', () async {
    final db = await database.database;
    await db.update('warehouses', {'is_active': 0}, where: 'id = ?', whereArgs: ['main']);
    await expectLater(
      inventory.receive(
        itemId: 'ram-ddr4-16',
        warehouseId: 'main',
        quantity: 1,
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await inventory.movements(actorId: director.id, actorUsername: director.username), isEmpty);
  });

  test('custom asset types store administrator-defined fields locally', () async {
    await inventory.saveAssetTypeDefinition(
      id: 'weather-sensor',
      code: 'weather_sensor',
      name: 'حساس أرصاد جوية',
      description: 'أجهزة القياس الميدانية',
      fields: [
        {'key': 'sensor_range', 'label': 'مجال القياس', 'type': 'text'},
        {'key': 'calibration_due', 'label': 'موعد المعايرة', 'type': 'date'},
      ],
      actorId: director.id,
      actorUsername: director.username,
    );
    final definitions = await inventory.assetTypeDefinitions(actorId: director.id, actorUsername: director.username);
    final sensor = definitions.singleWhere((row) => row['id'] == 'weather-sensor');
    expect(sensor['display_name'], 'حساس أرصاد جوية');
    expect(jsonDecode(sensor['field_schema_json'] as String), hasLength(2));
    await expectLater(
      inventory.saveAssetTypeDefinition(
        id: 'invalid-type',
        code: 'invalid_type',
        name: 'نوع غير صالح',
        fields: [
          {'key': 'bad key', 'label': 'حقل غير صالح'},
        ],
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('one cartridge model can be approved for multiple printer models', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    for (final device in [
      {'id': 'printer-a', 'model': 'LaserJet M404dn'},
      {'id': 'printer-b', 'model': 'LaserJet M404dw'},
    ]) {
      await db.insert('devices', {
        'id': device['id'],
        'name': device['model'],
        'category': 'طابعة ليزر',
        'status': 'متاح',
        'data_json': jsonEncode({'manufacturer': 'HP', 'model': device['model']}),
        'created_at': now,
        'updated_at': now,
      });
    }
    await inventory.saveItem(
      id: 'toner-shared',
      code: 'TONER-SHARED',
      name: 'تونر مشترك',
      category: 'تونر',
      unit: 'خرطوشة',
      actorId: director.id,
      actorUsername: director.username,
      data: {'color': 'black', 'supply_type': 'toner'},
    );
    await inventory.saveCompatibility(
      itemId: 'toner-shared',
      manufacturer: 'HP',
      model: 'LaserJet M404',
      kind: 'model_series',
      actorId: director.id,
      actorUsername: director.username,
      source: 'قائمة توافق معتمدة',
    );
    expect((await inventory.compatibleItemsForDevice('printer-a', actorId: director.id, actorUsername: director.username)).single['id'], 'toner-shared');
    expect((await inventory.compatibleItemsForDevice('printer-b', actorId: director.id, actorUsername: director.username)).single['id'], 'toner-shared');
    expect(await inventory.compatibilities(itemId: 'toner-shared', actorId: director.id, actorUsername: director.username), hasLength(1));
  });

  test('serial-tracked stock items retain the tracking flag', () async {
    await inventory.saveItem(
      id: 'ssd-nvme-serial',
      code: 'SSD-NVME-SERIAL',
      name: 'قرص NVMe برقم تسلسلي',
      category: 'تخزين',
      unit: 'قطعة',
      trackSerial: true,
      actorId: director.id,
      actorUsername: director.username,
    );
    final db = await database.database;
    final rows = await db.query('stock_items', where: 'id = ?', whereArgs: ['ssd-nvme-serial']);
    expect(rows.single['track_serial'], 1);
  });


  test('serial-tracked receipts, issues and transfers track each unique unit atomically', () async {
    await inventory.saveItem(
      id: 'serial-ssd',
      code: 'SSD-SERIAL',
      name: 'قرص SSD',
      category: 'تخزين',
      unit: 'قطعة',
      trackSerial: true,
      actorId: director.id,
      actorUsername: director.username,
    );

    final receipt = await inventory.receiveSerials(
      itemId: 'serial-ssd',
      warehouseId: 'main',
      serialNumbers: ['SSD-A-001', 'SSD-A-002'],
      actorId: director.id,
      actorUsername: director.username,
      referenceNumber: 'SERIAL-RECEIPT-01',
    );
    expect(receipt, 'SERIAL-RECEIPT-01');
    expect((await inventory.balances(warehouseId: 'main', actorId: director.id, actorUsername: director.username)).single['quantity'], 2);
    expect(await inventory.serials(itemId: 'serial-ssd', warehouseId: 'main', status: 'available', actorId: director.id, actorUsername: director.username), hasLength(2));

    await inventory.transferSerials(
      itemId: 'serial-ssd',
      fromWarehouseId: 'main',
      toWarehouseId: 'repair',
      serialNumbers: ['SSD-A-002'],
      actorId: director.id,
      actorUsername: director.username,
    );
    expect((await inventory.balances(warehouseId: 'main', actorId: director.id, actorUsername: director.username)).single['quantity'], 1);
    expect((await inventory.balances(warehouseId: 'repair', actorId: director.id, actorUsername: director.username)).single['quantity'], 1);

    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('employees', {
      'id': 'inventory-employee-1',
      'employee_number': 'INV-EMP-001',
      'full_name': 'موظف الاختبار',
      'status': 'active',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await inventory.issueSerials(
      itemId: 'serial-ssd',
      warehouseId: 'repair',
      serialNumbers: ['SSD-A-002'],
      actorId: director.id,
      actorUsername: director.username,
      employeeId: 'inventory-employee-1',
    );
    final issued = await inventory.serials(itemId: 'serial-ssd', status: 'issued', actorId: director.id, actorUsername: director.username);
    expect(issued.single['serial_number'], 'SSD-A-002');
    expect(issued.single['assigned_employee'], 'موظف الاختبار');
    expect(issued.single['assigned_employee_id'], 'inventory-employee-1');
    expect((await inventory.balances(warehouseId: 'repair', actorId: director.id, actorUsername: director.username)).single['quantity'], 0);

    final movements = await db.query('stock_movements', where: 'item_id = ?', whereArgs: ['serial-ssd']);
    expect(movements, hasLength(4)); // receipt, transfer out/in, issue
    expect(jsonDecode(movements.first['data_json'] as String), contains('serial_numbers'));
    final issueMovement = movements.singleWhere((row) => row['movement_type'] == 'issue');
    final issueDetails = jsonDecode(issueMovement['data_json'] as String) as Map<String, dynamic>;
    expect(issueDetails['employee_id'], 'inventory-employee-1');

    await inventory.returnSerials(
      itemId: 'serial-ssd',
      warehouseId: 'main',
      serialNumbers: ['SSD-A-002'],
      actorId: director.id,
      actorUsername: director.username,
      reason: 'إرجاع من الموظف',
    );
    final returned = await inventory.serials(itemId: 'serial-ssd', status: 'available', actorId: director.id, actorUsername: director.username);
    expect(returned, hasLength(2));
    final returnedUnit = returned.singleWhere((row) => row['serial_number'] == 'SSD-A-002');
    expect(returnedUnit['warehouse_id'], 'main');
    expect(returnedUnit['assigned_employee'], isNull);
    expect(returnedUnit['assigned_employee_id'], isNull);
    expect((await inventory.balances(warehouseId: 'main', actorId: director.id, actorUsername: director.username)).single['quantity'], 2);
  });

  test('serial issues reject inactive employees without moving stock', () async {
    await inventory.saveItem(
      id: 'serial-inactive-employee',
      code: 'SERIAL-INACTIVE-EMPLOYEE',
      name: 'قطعة لا تصرف لموظف غير نشط',
      category: 'قطع حاسوب',
      unit: 'قطعة',
      trackSerial: true,
      actorId: director.id,
      actorUsername: director.username,
    );
    await inventory.receiveSerials(
      itemId: 'serial-inactive-employee',
      warehouseId: 'main',
      serialNumbers: ['SERIAL-INACTIVE-001'],
      actorId: director.id,
      actorUsername: director.username,
    );

    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('employees', {
      'id': 'serial-inactive-employee-id',
      'employee_number': 'SERIAL-INACTIVE-EMP-001',
      'full_name': 'موظف غير نشط',
      'status': 'inactive',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });

    await expectLater(
      inventory.issueSerials(
        itemId: 'serial-inactive-employee',
        warehouseId: 'main',
        serialNumbers: ['SERIAL-INACTIVE-001'],
        actorId: director.id,
        actorUsername: director.username,
        employeeId: 'serial-inactive-employee-id',
      ),
      throwsA(isA<StateError>()),
    );

    final available = await inventory.serials(
      itemId: 'serial-inactive-employee',
      status: 'available',
      actorId: director.id,
      actorUsername: director.username,
    );
    expect(available, hasLength(1));
    expect(available.single['serial_number'], 'SERIAL-INACTIVE-001');
    expect(available.single['assigned_employee_id'], isNull);
    expect(
      (await inventory.balances(
        warehouseId: 'main',
        actorId: director.id,
        actorUsername: director.username,
      )).single['quantity'],
      1,
    );
  });

  test('serial issues reject ambiguous employee names and persist the selected employee ID', () async {
    await inventory.saveItem(
      id: 'serial-employee-identity',
      code: 'SERIAL-EMPLOYEE-ID',
      name: 'قطعة صرف مرتبطة بموظف',
      category: 'قطع حاسوب',
      unit: 'قطعة',
      trackSerial: true,
      actorId: director.id,
      actorUsername: director.username,
    );
    await inventory.receiveSerials(
      itemId: 'serial-employee-identity',
      warehouseId: 'main',
      serialNumbers: ['SERIAL-EMP-001'],
      actorId: director.id,
      actorUsername: director.username,
    );
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    for (final employee in [
      {'id': 'serial-employee-a', 'employee_number': 'SERIAL-EMP-A'},
      {'id': 'serial-employee-b', 'employee_number': 'SERIAL-EMP-B'},
    ]) {
      await db.insert('employees', {
        ...employee,
        'full_name': 'أحمد',
        'status': 'active',
        'data_json': '{}',
        'created_at': now,
        'updated_at': now,
      });
    }

    await expectLater(
      inventory.issueSerials(
        itemId: 'serial-employee-identity',
        warehouseId: 'main',
        serialNumbers: ['SERIAL-EMP-001'],
        actorId: director.id,
        actorUsername: director.username,
        employeeName: 'أحمد',
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      (await inventory.serials(
        itemId: 'serial-employee-identity',
        status: 'available',
        actorId: director.id,
        actorUsername: director.username,
      )).single['serial_number'],
      'SERIAL-EMP-001',
    );
    expect(
      (await inventory.balances(
        warehouseId: 'main',
        actorId: director.id,
        actorUsername: director.username,
      )).single['quantity'],
      1,
    );

    await inventory.issueSerials(
      itemId: 'serial-employee-identity',
      warehouseId: 'main',
      serialNumbers: ['SERIAL-EMP-001'],
      actorId: director.id,
      actorUsername: director.username,
      employeeId: 'serial-employee-b',
    );
    final issued = (await inventory.serials(
      itemId: 'serial-employee-identity',
      status: 'issued',
      actorId: director.id,
      actorUsername: director.username,
    )).single;
    expect(issued['assigned_employee_id'], 'serial-employee-b');
    expect(issued['assigned_employee'], 'أحمد');
  });

  test('serial tracking rejects duplicates, unknown serials and generic quantity movements', () async {
    await inventory.saveItem(
      id: 'serial-ram',
      code: 'RAM-SERIAL',
      name: 'ذاكرة برقم تسلسلي',
      category: 'ذاكرة',
      unit: 'قطعة',
      trackSerial: true,
      actorId: director.id,
      actorUsername: director.username,
    );
    await inventory.receiveSerials(
      itemId: 'serial-ram',
      warehouseId: 'main',
      serialNumbers: ['RAM-001'],
      actorId: director.id,
      actorUsername: director.username,
    );
    await expectLater(
      inventory.receiveSerials(
        itemId: 'serial-ram', warehouseId: 'main',
        serialNumbers: ['ram-001'], actorId: director.id, actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      inventory.issueSerials(
        itemId: 'serial-ram', warehouseId: 'main',
        serialNumbers: ['UNKNOWN'], actorId: director.id, actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      inventory.receiveSerials(
        itemId: 'serial-ram', warehouseId: 'main',
        serialNumbers: ['RAM-NEW', 'RAM-001'],
        actorId: director.id, actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await inventory.serials(itemId: 'serial-ram', actorId: director.id, actorUsername: director.username), hasLength(1));
    await expectLater(
      inventory.issue(
        itemId: 'serial-ram', warehouseId: 'main', quantity: 1,
        actorId: director.id, actorUsername: director.username, reason: 'محاولة صرف كمي',
      ),
      throwsA(isA<StateError>()),
    );
    expect((await inventory.balances(warehouseId: 'main', actorId: director.id, actorUsername: director.username)).single['quantity'], 1);
    expect(await inventory.serials(itemId: 'serial-ram', actorId: director.id, actorUsername: director.username), hasLength(1));
  });

  test('serial parts can be installed on an asset and returned with their identity preserved', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('devices', {
      'id': 'serial-device-01',
      'asset_number': 'PC-SERIAL-01',
      'name': 'حاسوب اختبار القطع',
      'category': 'حاسوب',
      'status': 'متاح',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await inventory.saveItem(
      id: 'serial-component',
      code: 'SERIAL-COMPONENT',
      name: 'قرص SSD برقم تسلسلي',
      category: 'تخزين',
      unit: 'قطعة',
      trackSerial: true,
      actorId: director.id,
      actorUsername: director.username,
    );
    await inventory.receiveSerials(
      itemId: 'serial-component',
      warehouseId: 'main',
      serialNumbers: ['SSD-INST-001'],
      actorId: director.id,
      actorUsername: director.username,
    );
    await inventory.issueSerials(
      itemId: 'serial-component',
      warehouseId: 'main',
      serialNumbers: ['SSD-INST-001'],
      actorId: director.id,
      actorUsername: director.username,
      deviceId: 'serial-device-01',
    );
    final installed = await inventory.serials(itemId: 'serial-component', status: 'installed', actorId: director.id, actorUsername: director.username);
    expect(installed.single['assigned_device_id'], 'serial-device-01');
    expect(installed.single['device_name'], 'حاسوب اختبار القطع');

    await inventory.returnSerials(
      itemId: 'serial-component',
      warehouseId: 'main',
      serialNumbers: ['SSD-INST-001'],
      actorId: director.id,
      actorUsername: director.username,
    );
    final returned = await inventory.serials(itemId: 'serial-component', status: 'available', actorId: director.id, actorUsername: director.username);
    expect(returned.single['assigned_device_id'], isNull);
    expect(returned.single['warehouse_id'], 'main');
  });

  test('viewer cannot perform serial stock operations', () async {
    final viewer = await LocalAuthService(database: database).createUser(
      username: 'inventory.viewer',
      displayName: 'مشاهد المخزون',
      password: 'ViewerPass123!',
      role: 'viewer',
      actingAdministratorId: director.id,
    );
    await inventory.saveItem(
      id: 'viewer-serial-item',
      code: 'VIEWER-SERIAL',
      name: 'قطعة تسلسلية للمشاهدة',
      category: 'اختبار',
      unit: 'قطعة',
      trackSerial: true,
      actorId: director.id,
      actorUsername: director.username,
    );
    await expectLater(
      inventory.receiveSerials(
        itemId: 'viewer-serial-item',
        warehouseId: 'main',
        serialNumbers: ['VIEWER-001'],
        actorId: viewer.id,
        actorUsername: viewer.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await inventory.serials(itemId: 'viewer-serial-item', actorId: director.id, actorUsername: director.username), isEmpty);
    expect(await inventory.balances(warehouseId: 'main', actorId: director.id, actorUsername: director.username), isEmpty);
  });

  test('serial tracking cannot be enabled over unnumbered legacy stock or disabled after registration', () async {
    await inventory.receive(
      itemId: 'ram-ddr4-16',
      warehouseId: 'main',
      quantity: 2,
      actorId: director.id,
      actorUsername: director.username,
    );
    await expectLater(
      inventory.saveItem(
        id: 'ram-ddr4-16',
        code: 'RAM-DDR4-16',
        name: 'ذاكرة RAM DDR4 16GB',
        category: 'قطع حاسوب',
        unit: 'قطعة',
        trackSerial: true,
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );
    await inventory.saveItem(
      id: 'serial-lock',
      code: 'SERIAL-LOCK',
      name: 'قطعة تتبع محمي',
      category: 'اختبار',
      unit: 'قطعة',
      trackSerial: true,
      actorId: director.id,
      actorUsername: director.username,
    );
    await inventory.receiveSerials(
      itemId: 'serial-lock',
      warehouseId: 'main',
      serialNumbers: ['LOCK-001'],
      actorId: director.id,
      actorUsername: director.username,
    );
    await expectLater(
      inventory.saveItem(
        id: 'serial-lock',
        code: 'SERIAL-LOCK',
        name: 'قطعة تتبع محمي',
        category: 'اختبار',
        unit: 'قطعة',
        trackSerial: false,
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('printer cartridge compatibility is explicit and enforced at issue time', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('devices', {
      'id': 'printer-01',
      'asset_number': 'PRN-001',
      'name': 'HP LaserJet Pro M404dn',
      'category': 'طابعة ليزر',
      'status': 'متاح',
      'data_json': jsonEncode({'manufacturer': 'HP', 'model': 'LaserJet Pro M404dn'}),
      'created_at': now,
      'updated_at': now,
    });
    await inventory.saveItem(
      id: 'toner-58a',
      code: 'TONER-58A',
      name: 'تونر 58A أسود',
      category: 'تونر',
      unit: 'خرطوشة',
      actorId: director.id,
      actorUsername: director.username,
      data: {'color': 'black', 'yield_pages': 3000, 'supply_type': 'toner'},
    );
    await inventory.receive(
      itemId: 'toner-58a',
      warehouseId: 'main',
      quantity: 4,
      actorId: director.id,
      actorUsername: director.username,
    );
    await expectLater(
      inventory.issueForDevice(
        itemId: 'toner-58a',
        warehouseId: 'main',
        deviceId: 'printer-01',
        quantity: 1,
        actorId: director.id,
        actorUsername: director.username,
        reason: 'اختبار توافق غير معتمد',
      ),
      throwsA(isA<StateError>()),
    );
    await inventory.saveCompatibility(
      itemId: 'toner-58a',
      manufacturer: 'HP',
      model: 'LaserJet Pro M404dn',
      actorId: director.id,
      actorUsername: director.username,
      source: 'دليل الشركة المصنعة',
    );
    expect((await inventory.compatibleItemsForDevice('printer-01', actorId: director.id, actorUsername: director.username)).single['id'], 'toner-58a');
    await inventory.issueForDevice(
      itemId: 'toner-58a',
      warehouseId: 'main',
      deviceId: 'printer-01',
      quantity: 1,
      actorId: director.id,
      actorUsername: director.username,
      reason: 'تركيب تونر متوافق',
    );
    expect((await inventory.balances(warehouseId: 'main', actorId: director.id, actorUsername: director.username)).single['quantity'], 3);
  });
}
