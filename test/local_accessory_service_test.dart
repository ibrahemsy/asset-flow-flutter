import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:asset_flow_flutter/services/local_accessory_service.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_inventory_service.dart';

void main() {
  late Directory temp;
  late LocalDatabase database;
  late LocalAccessoryService accessories;
  late LocalUser director;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('asset_flow_accessories_');
    database = LocalDatabase.forTesting('${temp.path}/accessories.sqlite3');
    director = await LocalAuthService(database: database).createFirstAdministrator(
      username: 'accessory.admin',
      displayName: 'مدير الملحقات',
      password: 'AccessoryPass123!',
    );
    accessories = LocalAccessoryService(database: database);
    final now = DateTime.now().toUtc().toIso8601String();
    final db = await database.database;
    await db.insert('employees', {
      'id': 'employee-1',
      'employee_number': 'EMP-001',
      'full_name': 'أحمد',
      'status': 'active',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('devices', {
      'id': 'computer-1',
      'asset_number': 'PC-001',
      'name': 'حاسوب المكتب',
      'category': 'حاسوب',
      'status': 'بعهدة موظف',
      'assigned_employee': 'أحمد',
      'assigned_employee_id': 'employee-1',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await LocalInventoryService(database: database).saveWarehouse(
      id: 'warehouse-1',
      code: 'WH-1',
      name: 'المستودع الرئيسي',
      actorId: director.id,
      actorUsername: director.username,
    );
  });

  tearDown(() async {
    await database.close();
    await temp.delete(recursive: true);
  });

  Future<void> registerMouse(String id, String number) =>
      accessories.register(
        id: id,
        number: number,
        name: 'فأرة',
        category: 'ملحقات حاسوب',
        manufacturer: 'Logitech',
        model: 'M90',
        serialNumber: 'SN-\$number',
        actorId: director.id,
        actorUsername: director.username,
        warehouseId: 'warehouse-1',
      );

  test('accessory can be attached, replaced and returned independently', () async {
    await registerMouse('mouse-old', 'ACC-MOUSE-001');
    await registerMouse('mouse-new', 'ACC-MOUSE-002');
    await accessories.attachToDevice(
      accessoryId: 'mouse-old',
      deviceId: 'computer-1',
      actorId: director.id,
      actorUsername: director.username,
      reason: 'إلحاق الفأرة بالحاسوب',
    );
    final number = await accessories.replaceOnDevice(
      oldAccessoryId: 'mouse-old',
      newAccessoryId: 'mouse-new',
      deviceId: 'computer-1',
      actorId: director.id,
      actorUsername: director.username,
      reason: 'استبدال الفأرة القديمة',
      oldWarehouseId: 'warehouse-1',
    );
    expect(number, startsWith('ACC-'));
    var old = (await accessories.accessories(actorId:director.id,actorUsername:director.username)).singleWhere((a) => a['id'] == 'mouse-old');
    var fresh = (await accessories.accessories(actorId:director.id,actorUsername:director.username)).singleWhere((a) => a['id'] == 'mouse-new');
    expect(old['device_id'], isNull);
    expect(old['status'], 'available');
    expect(old['warehouse_id'], 'warehouse-1');
    expect(fresh['device_id'], 'computer-1');
    expect(fresh['status'], 'attached');
    expect(fresh['assigned_employee'], 'أحمد');
    expect(fresh['assigned_employee_id'], 'employee-1');

    await accessories.detachFromDevice(
      accessoryId: 'mouse-new',
      actorId: director.id,
      actorUsername: director.username,
      reason: 'إعادة الفأرة للمستودع',
      warehouseId: 'warehouse-1',
    );
    fresh = (await accessories.accessories(actorId:director.id,actorUsername:director.username)).singleWhere((a) => a['id'] == 'mouse-new');
    expect(fresh['device_id'], isNull);
    expect(fresh['status'], 'available');
    expect(await accessories.history('mouse-old', actorId:director.id,actorUsername:director.username), hasLength(3));
    expect(await accessories.history('mouse-new', actorId:director.id,actorUsername:director.username), hasLength(3));
  });

  test('a failed replacement leaves both accessories unchanged', () async {
    await registerMouse('mouse-old', 'ACC-MOUSE-011');
    await registerMouse('mouse-new', 'ACC-MOUSE-012');
    await accessories.attachToDevice(
      accessoryId: 'mouse-old',
      deviceId: 'computer-1',
      actorId: director.id,
      actorUsername: director.username,
      reason: 'إلحاق أولي',
    );
    await expectLater(
      accessories.replaceOnDevice(
        oldAccessoryId: 'mouse-old',
        newAccessoryId: 'mouse-missing',
        deviceId: 'computer-1',
        actorId: director.id,
        actorUsername: director.username,
        reason: 'اختبار فشل الاستبدال',
      ),
      throwsA(isA<StateError>()),
    );
    final old = (await accessories.accessories(actorId:director.id,actorUsername:director.username)).singleWhere((a) => a['id'] == 'mouse-old');
    final fresh = (await accessories.accessories(actorId:director.id,actorUsername:director.username)).singleWhere((a) => a['id'] == 'mouse-new');
    expect(old['device_id'], 'computer-1');
    expect(old['status'], 'attached');
    expect(fresh['device_id'], isNull);
    expect(fresh['status'], 'available');
    expect(await accessories.history('mouse-old', actorId:director.id,actorUsername:director.username), hasLength(2));
  });

  test('one accessory cannot be attached to two devices at once', () async {
    await registerMouse('mouse-one', 'ACC-MOUSE-021');
    final db = await database.database;
    await db.insert('devices', {
      'id': 'computer-2',
      'asset_number': 'PC-002',
      'name': 'حاسوب ثان',
      'category': 'حاسوب',
      'status': 'متاح',
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    await accessories.attachToDevice(
      accessoryId: 'mouse-one',
      deviceId: 'computer-1',
      actorId: director.id,
      actorUsername: director.username,
      reason: 'إلحاق بالحاسوب الأول',
    );
    await expectLater(
      accessories.attachToDevice(
        accessoryId: 'mouse-one',
        deviceId: 'computer-2',
        actorId: director.id,
        actorUsername: director.username,
        reason: 'محاولة إلحاق ثانية',
      ),
      throwsA(isA<StateError>()),
    );
    expect((await accessories.accessories(actorId:director.id,actorUsername:director.username)).single['device_id'], 'computer-1');
  });
}
