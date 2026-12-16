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

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('asset_flow_inventory_');
    database = LocalDatabase.forTesting('${temp.path}/inventory.sqlite3');
    final auth = LocalAuthService(database: database);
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

    final balances = await inventory.balances();
    final main = balances.singleWhere((row) => row['warehouse_id'] == 'main');
    final repair = balances.singleWhere((row) => row['warehouse_id'] == 'repair');
    expect(main['quantity'], 7);
    expect(repair['quantity'], 2);

    final movements = await inventory.movements(itemId: 'ram-ddr4-16');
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
    expect((await inventory.balances()).single['quantity'], 2);
    expect(await inventory.movements(itemId: 'ram-ddr4-16'), hasLength(1));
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
    expect(await inventory.balances(), isEmpty);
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
    expect(await inventory.movements(), isEmpty);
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
    expect((await inventory.compatibleItemsForDevice('printer-01')).single['id'], 'toner-58a');
    await inventory.issueForDevice(
      itemId: 'toner-58a',
      warehouseId: 'main',
      deviceId: 'printer-01',
      quantity: 1,
      actorId: director.id,
      actorUsername: director.username,
      reason: 'تركيب تونر متوافق',
    );
    expect((await inventory.balances(warehouseId: 'main')).single['quantity'], 3);
  });
}
