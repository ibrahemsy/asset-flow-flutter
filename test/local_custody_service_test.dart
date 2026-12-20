import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_custody_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_repository.dart';
import 'package:asset_flow_flutter/services/local_network_service.dart';

void main() {
  late Directory temp;
  late LocalDatabase database;
  late LocalAuthService auth;
  late LocalCustodyService custody;
  late LocalUser director;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('asset_flow_test_');
    database = LocalDatabase.forTesting('${temp.path}/test.sqlite3');
    auth = LocalAuthService(database: database);
    custody = LocalCustodyService(database: database);
    director = await auth.createFirstAdministrator(
      username: 'admin.test', displayName: 'مدير الاختبار',
      password: 'StrongPass123!',
    );
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    // Custody operations require employees to exist in the authoritative
    // employee directory; seed the fixture rather than bypassing validation.
    await db.insert('employees', {
      'id': 'employee-ahmad',
      'employee_number': 'EMP-001',
      'full_name': 'أحمد',
      'status': 'active',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('employees', {
      'id': 'employee-sara',
      'employee_number': 'EMP-002',
      'full_name': 'سارة',
      'status': 'active',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    for (final row in [
      {'id':'available-1','name':'حاسوب 1','asset_number':'A-001','status':'متاح','assigned_employee':null},
      {'id':'available-2','name':'حاسوب 2','asset_number':'A-002','status':'متاح','assigned_employee':null},
      {'id':'assigned-1','name':'حاسوب 3','asset_number':'A-003','status':'بعهدة موظف','assigned_employee':'أحمد','assigned_employee_id':'employee-ahmad'},
      {'id':'unknown-1','name':'حاسوب 4','asset_number':'A-004','status':'','assigned_employee':null},
    ]) {
      await db.insert('devices', {
        ...row, 'barcode':null, 'serial_number':null, 'category':'حاسوب',
        'location':'المكتب', 'data_json':'{}',
        'created_at':DateTime.now().toUtc().toIso8601String(),
        'updated_at':DateTime.now().toUtc().toIso8601String(),
      });
    }
  });

  tearDown(() async {
    await database.close();
    await temp.delete(recursive: true);
  });

  test('viewer can read custody records but disabled users cannot', () async {
    final viewer = await auth.createUser(
      username: 'custody.viewer',
      displayName: 'مشاهد العهدة',
      password: 'ViewerPass123!',
      role: 'viewer',
      actingAdministratorId: director.id,
    );
    expect(
      await custody.documents(actorId:viewer.id,actorUsername:viewer.username),
      isEmpty,
    );
    final db = await database.database;
    await db.update('app_users', {'is_active': 0}, where: 'id = ?', whereArgs: [viewer.id]);
    await expectLater(
      custody.documents(actorId:viewer.id,actorUsername:viewer.username),
      throwsA(isA<StateError>()),
    );
  });

  test('multi-device handover creates one document and updates all devices', () async {
    final number = await custody.handover(
      employee:'أحمد',deviceIds:['available-1','available-2'],
      actorId:director.id,actorUsername:director.username,accessories:'شاحن، حقيبة',
    );
    final db = await database.database;
    final devices = await db.query('devices',where:'id IN (?,?)',whereArgs:['available-1','available-2']);
    expect(number, startsWith('HND-'));
    expect(devices, hasLength(2));
    expect(devices.every((d)=>d['assigned_employee']=='أحمد'&&d['assigned_employee_id']=='employee-ahmad'&&d['status']=='بعهدة موظف'),isTrue);
    expect(await custody.documents(actorId:director.id,actorUsername:director.username), hasLength(1));
    final doc=(await custody.documents(actorId:director.id,actorUsername:director.username)).single;
    expect(await custody.documentItems(doc['id'].toString(), actorId:director.id,actorUsername:director.username),hasLength(2));
  });

  test('offline custody operation is saved with a stable idempotency key', () async {
    final number = await custody.handover(
      employee: 'أحمد',
      employeeId: 'employee-ahmad',
      deviceIds: ['available-1', 'available-2'],
      actorId: director.id,
      actorUsername: director.username,
      accessoriesByDevice: {
        'available-1': 'شاحن',
        'available-2': 'فأرة',
      },
      notes: 'تسليم دون اتصال',
    );
    final db = await database.database;
    final rows = await db.query(
      'custody_operation_outbox',
      where: 'document_number = ?',
      whereArgs: [number],
    );
    expect(rows, hasLength(1));
    final outbox = rows.single;
    expect(outbox['document_id'], isNotEmpty);
    expect(outbox['operation_id'], outbox['document_id']);
    expect(outbox['document_type'], 'handover');
    expect(outbox['actor_id'], director.id);
    expect(outbox['actor_username'], director.username);
    expect(outbox['attempts'], 0);
    final request = jsonDecode(outbox['request_json'].toString()) as Map<String, dynamic>;
    expect(request['operationId'], outbox['operation_id']);
    expect(request['employeeToId'], 'employee-ahmad');
    expect(request['deviceIds'], ['available-1', 'available-2']);
    expect(request['accessoriesByDevice'], {
      'available-1': 'شاحن',
      'available-2': 'فأرة',
    });
    expect(request['notes'], 'تسليم دون اتصال');
  });

  test('batch handover stores accessories separately for each device', () async {
    final number = await custody.handover(
      employee: 'أحمد',
      deviceIds: ['available-1', 'available-2'],
      actorId: director.id,
      actorUsername: director.username,
      accessoriesByDevice: {
        'available-1': 'شاحن وحقيبة',
        'available-2': 'فأرة ولوحة مفاتيح',
      },
    );
    expect(number, startsWith('HND-'));
    final document = (await custody.documents(actorId:director.id,actorUsername:director.username)).single;
    final items = await custody.documentItems(document['id'].toString(), actorId:director.id,actorUsername:director.username);
    expect(items, hasLength(2));
    expect(
      items.firstWhere((item) => item['device_id'] == 'available-1')['accessories'],
      'شاحن وحقيبة',
    );
    expect(
      items.firstWhere((item) => item['device_id'] == 'available-2')['accessories'],
      'فأرة ولوحة مفاتيح',
    );
  });

  test('attached accessories follow handover and are included in the linked document', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('asset_accessories', {'id':'accessory-handover-1','accessory_number':'ACC-HND-1','name':'فأرة','category':'ملحقات حاسوب','condition':'سليم','status':'attached','device_id':'available-1','assigned_employee':null,'data_json':'{}','created_at':now,'updated_at':now});
    final number = await custody.handover(employee:'أحمد',deviceIds:['available-1'],actorId:director.id,actorUsername:director.username);
    final document = (await custody.documents(actorId:director.id,actorUsername:director.username)).single;
    final accessory = (await db.query('asset_accessories',where:'id = ?',whereArgs:['accessory-handover-1'])).single;
    expect(accessory['assigned_employee'],'أحمد');
    expect(accessory['assigned_employee_id'],'employee-ahmad');
    final movements = await db.query('accessory_movements',where:'accessory_id = ?',whereArgs:['accessory-handover-1']);
    expect(movements,hasLength(1));
    expect(movements.single['movement_type'],'custody_handover');
    expect(movements.single['to_employee_id'],'employee-ahmad');
    expect(movements.single['custody_document_id'],document['id']);
    final printed = await custody.documentAccessories(document['id'].toString(),actorId:director.id,actorUsername:director.username);
    expect(printed,hasLength(1));
    expect(printed.single['accessory_name'],'فأرة');
    expect(number,startsWith('HND-'));
  });

  test('attached accessories follow transfer and return history', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('asset_accessories', {'id':'accessory-transfer-1','accessory_number':'ACC-TRF-1','name':'لوحة مفاتيح','category':'ملحقات حاسوب','condition':'سليم','status':'attached','device_id':'assigned-1','assigned_employee':'أحمد','data_json':'{}','created_at':now,'updated_at':now});
    await custody.transfer(fromEmployee:'أحمد',toEmployee:'سارة',deviceIds:['assigned-1'],actorId:director.id,actorUsername:director.username);
    var accessory = (await db.query('asset_accessories',where:'id = ?',whereArgs:['accessory-transfer-1'])).single;
    expect(accessory['assigned_employee'],'سارة');
    expect(accessory['assigned_employee_id'],'employee-sara');
    await custody.returnDevices(employee:'سارة',deviceIds:['assigned-1'],actorId:director.id,actorUsername:director.username);
    accessory = (await db.query('asset_accessories',where:'id = ?',whereArgs:['accessory-transfer-1'])).single;
    expect(accessory['assigned_employee'],isNull);
    expect(accessory['assigned_employee_id'],isNull);
    final movements = await db.query('accessory_movements',where:'accessory_id = ?',whereArgs:['accessory-transfer-1'],orderBy:'created_at ASC');
    expect(movements.map((m)=>m['movement_type']).toList(),['custody_transfer','custody_return']);
    expect(movements.first['from_employee_id'],'employee-ahmad');
    expect(movements.first['to_employee_id'],'employee-sara');
    expect(movements.last['from_employee_id'],'employee-sara');
    expect(movements.every((m)=>m['custody_document_id'] != null),isTrue);
    expect(await custody.documents(actorId:director.id,actorUsername:director.username),hasLength(2));
  });

  test('attached accessories follow both sides of device replacement in one document', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    for (final accessory in [
      {'id':'accessory-old-replacement','accessory_number':'ACC-OLD-REP','name':'فأرة قديمة','device_id':'assigned-1','assigned_employee':'أحمد'},
      {'id':'accessory-new-replacement','accessory_number':'ACC-NEW-REP','name':'فأرة بديلة','device_id':'available-1','assigned_employee':null},
    ]) {
      await db.insert('asset_accessories', {
        ...accessory,
        'category':'ملحقات حاسوب','condition':'سليم','status':'attached',
        'data_json':'{}','created_at':now,'updated_at':now,
      });
    }
    await custody.replaceDevice(
      employee:'أحمد',oldDeviceId:'assigned-1',newDeviceId:'available-1',
      actorId:director.id,actorUsername:director.username,
    );
    final oldAccessory=(await db.query('asset_accessories',where:'id = ?',whereArgs:['accessory-old-replacement'])).single;
    final newAccessory=(await db.query('asset_accessories',where:'id = ?',whereArgs:['accessory-new-replacement'])).single;
    expect(oldAccessory['assigned_employee'],isNull);
    expect(newAccessory['assigned_employee'],'أحمد');
    final document=(await custody.documents(actorId:director.id,actorUsername:director.username)).single;
    final movements=await db.query('accessory_movements',where:'custody_document_id = ?',whereArgs:[document['id']]);
    expect(movements,hasLength(2));
    expect(movements.map((m)=>m['movement_type']).toSet(),{'custody_replacement'});
    final printed=await custody.documentAccessories(document['id'].toString(),actorId:director.id,actorUsername:director.username);
    expect(printed.map((m)=>m['accessory_name']).toSet(),{'فأرة قديمة','فأرة بديلة'});
    expect(await db.query('audit_logs',where:"action = 'accessory_custody_replacement'"),hasLength(2));
  });

  test('unknown status fails closed and creates no custody document', () async {
    await expectLater(custody.handover(employee:'أحمد',deviceIds:['unknown-1'],actorId:director.id,actorUsername:director.username),throwsA(isA<StateError>()));
    expect(await custody.documents(actorId:director.id,actorUsername:director.username),isEmpty);
  });

  test('failed multi-device handover rolls back earlier updates', () async {
    await expectLater(custody.handover(employee:'أحمد',deviceIds:['available-1','unknown-1'],actorId:director.id,actorUsername:director.username),throwsA(isA<StateError>()));
    final db=await database.database;
    final first=(await db.query('devices',where:'id = ?',whereArgs:['available-1'])).single;
    expect(first['assigned_employee'],isNull);
    expect(first['status'],'متاح');
    expect(await custody.documents(actorId:director.id,actorUsername:director.username),isEmpty);
  });

  test('transfer and return update custody and preserve movement history', () async {
    final transfer=await custody.transfer(fromEmployee:'أحمد',toEmployee:'سارة',deviceIds:['assigned-1'],actorId:director.id,actorUsername:director.username,accessories:'شاحن وحقيبة');
    var db=await database.database;
    var device=(await db.query('devices',where:'id = ?',whereArgs:['assigned-1'])).single;
    expect(transfer,startsWith('TRF-'));
    expect(device['assigned_employee'],'سارة');
    var outbox = (await db.query(
      'custody_operation_outbox',
      where: 'document_number = ?',
      whereArgs: [transfer],
    )).single;
    expect(outbox['document_type'], 'transfer');
    final transferRequest = jsonDecode(outbox['request_json'].toString()) as Map<String, dynamic>;
    expect(transferRequest['operationId'], outbox['operation_id']);
    expect(transferRequest['employeeFromId'], 'employee-ahmad');
    expect(transferRequest['employeeToId'], 'employee-sara');
    final transferDoc=(await custody.documents(actorId:director.id,actorUsername:director.username)).single;
    expect((await custody.documentItems(transferDoc['id'].toString(), actorId:director.id,actorUsername:director.username)).single['accessories'],'شاحن وحقيبة');
    final returned=await custody.returnDevices(employee:'سارة',deviceIds:['assigned-1'],actorId:director.id,actorUsername:director.username,condition:'يحتاج فحص');
    db=await database.database;
    device=(await db.query('devices',where:'id = ?',whereArgs:['assigned-1'])).single;
    expect(returned,startsWith('RTN-'));
    expect(device['assigned_employee'],isNull);
    outbox = (await db.query(
      'custody_operation_outbox',
      where: 'document_number = ?',
      whereArgs: [returned],
    )).single;
    expect(outbox['document_type'], 'return');
    final returnRequest = jsonDecode(outbox['request_json'].toString()) as Map<String, dynamic>;
    expect(returnRequest['operationId'], outbox['operation_id']);
    expect(returnRequest['employeeFromId'], 'employee-sara');
    expect(returnRequest['deviceIds'], ['assigned-1']);
    expect(device['status'],'يحتاج فحص');
    await expectLater(
      custody.handover(employee:'سارة',deviceIds:['assigned-1'],actorId:director.id,actorUsername:director.username),
      throwsA(isA<StateError>()),
    );
    expect(await db.query('movements',where:'device_id = ?',whereArgs:['assigned-1']),hasLength(2));
  });

  test('handover rejects inactive employees without changing device state', () async {
    final db = await database.database;
    await db.insert('employees', {
      'id': 'employee-inactive',
      'employee_number': 'EMP-003',
      'full_name': 'موظف غير نشط',
      'status': 'inactive',
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });

    await expectLater(
      custody.handover(
        employee: 'موظف غير نشط',
        deviceIds: ['available-1'],
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );
    final device = (await db.query(
      'devices',
      where: 'id = ?',
      whereArgs: ['available-1'],
    )).single;
    expect(device['assigned_employee'], isNull);
    expect(device['status'], 'متاح');
    expect(await custody.documents(actorId:director.id,actorUsername:director.username), isEmpty);
  });

  test('transfer to inactive employee is rejected atomically', () async {
    final db = await database.database;
    await db.insert('employees', {
      'id': 'employee-inactive',
      'employee_number': 'EMP-003',
      'full_name': 'موظف غير نشط',
      'status': 'inactive',
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });

    await expectLater(
      custody.transfer(
        fromEmployee: 'أحمد',
        toEmployee: 'موظف غير نشط',
        deviceIds: ['assigned-1'],
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );
    final device = (await db.query(
      'devices',
      where: 'id = ?',
      whereArgs: ['assigned-1'],
    )).single;
    expect(device['assigned_employee'], 'أحمد');
    expect(device['status'], 'بعهدة موظف');
    expect(await custody.documents(actorId:director.id,actorUsername:director.username), isEmpty);
  });

  test('replacement rolls back old-device return if replacement device is missing', () async {
    final db = await database.database;
    await expectLater(
      custody.replaceDevice(
        employee: 'أحمد',
        oldDeviceId: 'assigned-1',
        newDeviceId: 'missing-device',
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );
    final oldDevice = (await db.query(
      'devices',
      where: 'id = ?',
      whereArgs: ['assigned-1'],
    )).single;
    expect(oldDevice['assigned_employee'], 'أحمد');
    expect(oldDevice['status'], 'بعهدة موظف');
    expect(await custody.documents(actorId:director.id,actorUsername:director.username), isEmpty);
    expect(await db.query('movements'), isEmpty);
  });

  test('viewer cannot perform custody operations', () async {
    final viewer=await auth.createUser(username:'viewer.test',displayName:'مشاهد اختبار',password:'ViewerPass123!',role:'viewer',actingAdministratorId:director.id);
    await expectLater(custody.handover(employee:'أحمد',deviceIds:['available-1'],actorId:viewer.id,actorUsername:viewer.username),throwsA(isA<StateError>()));
    expect(await custody.documents(actorId:director.id,actorUsername:director.username),isEmpty);
  });
  test('general asset editing cannot bypass custody ownership controls', () async {
    final repository = LocalRepository(database: database);
    await expectLater(
      repository.save(
        'devices',
        id: 'assigned-1',
        actorId: director.id,
        actorUsername: director.username,
        values: {'assigned_employee': 'سارة'},
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repository.delete(
        'devices',
        id: 'assigned-1',
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );
    final db = await database.database;
    final device = (await db.query('devices', where: 'id = ?', whereArgs: ['assigned-1'])).single;
    expect(device['assigned_employee'], 'أحمد');
  });

  test('replacement returns the old device and assigns the replacement atomically', () async {
    final number = await custody.replaceDevice(
      employee: 'أحمد',
      oldDeviceId: 'assigned-1',
      newDeviceId: 'available-1',
      actorId: director.id,
      actorUsername: director.username,
      oldAccessories: 'شاحن قديم',
      newAccessories: 'شاحن جديد وحقيبة',
    );
    final db = await database.database;
    final oldDevice = (await db.query('devices', where: 'id = ?', whereArgs: ['assigned-1'])).single;
    final newDevice = (await db.query('devices', where: 'id = ?', whereArgs: ['available-1'])).single;
    expect(number, startsWith('REP-'));
    final replacementOutbox = (await db.query(
      'custody_operation_outbox',
      where: 'document_number = ?',
      whereArgs: [number],
    )).single;
    expect(replacementOutbox['document_type'], 'replacement');
    final replacementRequest =
        jsonDecode(replacementOutbox['request_json'].toString()) as Map<String, dynamic>;
    expect(replacementRequest['operationId'], replacementOutbox['operation_id']);
    expect(replacementRequest['oldDeviceId'], 'assigned-1');
    expect(replacementRequest['newDeviceId'], 'available-1');
    expect(oldDevice['assigned_employee'], isNull);
    expect(oldDevice['status'], 'متاح');
    expect(newDevice['assigned_employee'], 'أحمد');
    expect(newDevice['status'], 'بعهدة موظف');
    expect(await custody.documents(actorId:director.id,actorUsername:director.username), hasLength(1));
    final doc=(await custody.documents(actorId:director.id,actorUsername:director.username)).single;
    final items=await custody.documentItems(doc['id'].toString(), actorId:director.id,actorUsername:director.username);
    expect(items.first['accessories'],'شاحن قديم');
    expect(items.last['accessories'],'شاحن جديد وحقيبة');
    final movementRows = await db.query(
      'movements',
      where: 'reference_number = ?',
      whereArgs: [number],
    );
    expect(movementRows, hasLength(2));
    for (final movement in movementRows) {
      final details = jsonDecode(movement['data_json'] as String) as Map<String, dynamic>;
      expect(details['employee_id'], 'employee-ahmad');
    }
  });

  test('replacement preserves inspection condition and blocks immediate re-handover', () async {
    await custody.replaceDevice(
      employee: 'أحمد',
      oldDeviceId: 'assigned-1',
      newDeviceId: 'available-1',
      actorId: director.id,
      actorUsername: director.username,
      condition: 'يحتاج فحص',
    );
    final db = await database.database;
    final oldDevice = (await db.query('devices', where: 'id = ?', whereArgs: ['assigned-1'])).single;
    expect(oldDevice['assigned_employee'], isNull);
    expect(oldDevice['status'], 'يحتاج فحص');
    await expectLater(
      custody.handover(employee: 'سارة', deviceIds: ['assigned-1'], actorId: director.id, actorUsername: director.username),
      throwsA(isA<StateError>()),
    );
  });

  test('network port register prevents duplicate ports and duplicate device links', () async {
    final db = await database.database;
    await db.insert('network_switches', {
      'id':'switch-1','switch_number':'SW-01','name':'سويتش الاختبار',
      'ports_count':4,'data_json':'{}',
      'created_at':DateTime.now().toUtc().toIso8601String(),
      'updated_at':DateTime.now().toUtc().toIso8601String(),
    });
    final network = LocalNetworkService(database: database);
    expect(await network.ensurePortsForSwitch(switchId:'switch-1',actorId:director.id,username:director.username),4);
    expect(await network.ensurePortsForSwitch(switchId:'switch-1',actorId:director.id,username:director.username),0);
    await network.assignDevice(switchId:'switch-1',portNumber:1,deviceId:'available-1',actorId:director.id,username:director.username);
    await expectLater(
      network.assignDevice(switchId:'switch-1',portNumber:1,deviceId:'available-2',actorId:director.id,username:director.username),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      network.assignDevice(switchId:'switch-1',portNumber:2,deviceId:'available-1',actorId:director.id,username:director.username),
      throwsA(isA<StateError>()),
    );
    expect(await network.assignments(actorId:director.id,username:director.username),hasLength(4));
    expect((await network.assignments(actorId:director.id,username:director.username)).where((row)=>row['device_id']!=null),hasLength(1));
  });


  test('duplicate employee names can be selected and assigned by employee ID', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('employees', {
      'id': 'employee-ahmad-duplicate',
      'employee_number': 'EMP-004',
      'full_name': 'أحمد',
      'status': 'active',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });

    await custody.handover(
      employee: 'أحمد',
      employeeId: 'employee-ahmad-duplicate',
      deviceIds: ['available-1'],
      actorId: director.id,
      actorUsername: director.username,
    );
    final device = (await db.query('devices', where: 'id = ?', whereArgs: ['available-1'])).single;
    expect(device['assigned_employee'], 'أحمد');
    expect(device['assigned_employee_id'], 'employee-ahmad-duplicate');
  });

  test('ambiguous duplicate employee names are rejected without changing custody', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('employees', {
      'id': 'employee-ahmad-duplicate',
      'employee_number': 'EMP-004',
      'full_name': 'أحمد',
      'status': 'active',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });

    await expectLater(
      custody.handover(
        employee: 'أحمد',
        deviceIds: ['available-1'],
        actorId: director.id,
        actorUsername: director.username,
      ),
      throwsA(isA<StateError>()),
    );

    final device = (await db.query(
      'devices',
      where: 'id = ?',
      whereArgs: ['available-1'],
    )).single;
    expect(device['assigned_employee'], isNull);
    expect(device['status'], 'متاح');
    expect(
      await custody.documents(
        actorId: director.id,
        actorUsername: director.username,
      ),
      isEmpty,
    );
  });

}
