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
    for (final employee in [
      {'id':'employee-ahmad','employee_number':'EMP-001','full_name':'أحمد'},
      {'id':'employee-sara','employee_number':'EMP-002','full_name':'سارة'},
    ]) {
      await db.insert('employees', {
        ...employee, 'department':'تقنية المعلومات', 'job_title':'موظف',
        'phone':null, 'email':null, 'status':'active', 'data_json':'{}',
        'created_at':DateTime.now().toUtc().toIso8601String(),
        'updated_at':DateTime.now().toUtc().toIso8601String(),
      });
    }
    for (final row in [
      {'id':'available-1','name':'حاسوب 1','asset_number':'A-001','status':'متاح','assigned_employee':null},
      {'id':'available-2','name':'حاسوب 2','asset_number':'A-002','status':'متاح','assigned_employee':null},
      {'id':'assigned-1','name':'حاسوب 3','asset_number':'A-003','status':'بعهدة موظف','assigned_employee':'أحمد'},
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

  test('multi-device handover creates one document and updates all devices', () async {
    final number = await custody.handover(
      employee:'أحمد',deviceIds:['available-1','available-2'],
      actorId:director.id,actorUsername:director.username,accessories:'شاحن، حقيبة',
    );
    final db = await database.database;
    final devices = await db.query('devices',where:'id IN (?,?)',whereArgs:['available-1','available-2']);
    expect(number, startsWith('HND-'));
    expect(devices, hasLength(2));
    expect(devices.every((d)=>d['assigned_employee']=='أحمد'&&d['status']=='بعهدة موظف'),isTrue);
    expect(await custody.documents(), hasLength(1));
    final doc=(await custody.documents()).single;
    expect(await custody.documentItems(doc['id'].toString()),hasLength(2));
  });

  test('multi-device handover records accessories independently for each device', () async {
    await custody.handover(
      employee: 'أحمد',
      deviceIds: ['available-1', 'available-2'],
      actorId: director.id,
      actorUsername: director.username,
      accessoriesByDevice: {
        'available-1': 'شاحن أصلي وحقيبة',
        'available-2': 'فأرة ولوحة مفاتيح',
      },
    );
    final doc = (await custody.documents()).single;
    final items = await custody.documentItems(doc['id'].toString());
    expect(items.firstWhere((item) => item['device_id'] == 'available-1')['accessories'], 'شاحن أصلي وحقيبة');
    expect(items.firstWhere((item) => item['device_id'] == 'available-2')['accessories'], 'فأرة ولوحة مفاتيح');
  });

  test('unknown status fails closed and creates no custody document', () async {
    await expectLater(custody.handover(employee:'أحمد',deviceIds:['unknown-1'],actorId:director.id,actorUsername:director.username),throwsA(isA<StateError>()));
    expect(await custody.documents(),isEmpty);
  });

  test('failed multi-device handover rolls back earlier updates', () async {
    await expectLater(custody.handover(employee:'أحمد',deviceIds:['available-1','unknown-1'],actorId:director.id,actorUsername:director.username),throwsA(isA<StateError>()));
    final db=await database.database;
    final first=(await db.query('devices',where:'id = ?',whereArgs:['available-1'])).single;
    expect(first['assigned_employee'],isNull);
    expect(first['status'],'متاح');
    expect(await custody.documents(),isEmpty);
  });

  test('transfer and return update custody and preserve movement history', () async {
    final transfer=await custody.transfer(fromEmployee:'أحمد',toEmployee:'سارة',deviceIds:['assigned-1'],actorId:director.id,actorUsername:director.username,accessories:'شاحن وحقيبة');
    var db=await database.database;
    var device=(await db.query('devices',where:'id = ?',whereArgs:['assigned-1'])).single;
    expect(transfer,startsWith('TRF-'));
    expect(device['assigned_employee'],'سارة');
    final transferDoc=(await custody.documents()).single;
    expect((await custody.documentItems(transferDoc['id'].toString())).single['accessories'],'شاحن وحقيبة');
    final returned=await custody.returnDevices(employee:'سارة',deviceIds:['assigned-1'],actorId:director.id,actorUsername:director.username,condition:'يحتاج فحص');
    db=await database.database;
    device=(await db.query('devices',where:'id = ?',whereArgs:['assigned-1'])).single;
    expect(returned,startsWith('RTN-'));
    expect(device['assigned_employee'],isNull);
    expect(device['status'],'يحتاج فحص');
    await expectLater(
      custody.handover(employee:'سارة',deviceIds:['assigned-1'],actorId:director.id,actorUsername:director.username),
      throwsA(isA<StateError>()),
    );
    expect(await db.query('movements',where:'device_id = ?',whereArgs:['assigned-1']),hasLength(2));
  });

  test('custody employee matching ignores Latin letter case', () async {
    final db = await database.database;
    await db.insert('employees', {
      'id': 'employee-alex', 'employee_number': 'EMP-003',
      'full_name': 'Alex', 'department': 'IT', 'job_title': 'Staff',
      'phone': null, 'email': null, 'status': 'active', 'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    await db.update('devices', {'assigned_employee': 'Alex', 'status': 'بعهدة موظف'},
      where: 'id = ?', whereArgs: ['assigned-1']);
    await custody.transfer(
      fromEmployee: 'aLeX', toEmployee: 'سارة', deviceIds: ['assigned-1'],
      actorId: director.id, actorUsername: director.username,
    );
    final moved = (await db.query('devices', where: 'id = ?', whereArgs: ['assigned-1'])).single;
    expect(moved['assigned_employee'], 'سارة');
  });

  test('viewer cannot perform custody operations', () async {
    final viewer=await auth.createUser(username:'viewer.test',displayName:'مشاهد اختبار',password:'ViewerPass123!',role:'viewer',actingAdministratorId:director.id);
    await expectLater(custody.handover(employee:'أحمد',deviceIds:['available-1'],actorId:viewer.id,actorUsername:viewer.username),throwsA(isA<StateError>()));
    expect(await custody.documents(),isEmpty);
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
    expect(oldDevice['assigned_employee'], isNull);
    expect(oldDevice['status'], 'متاح');
    expect(newDevice['assigned_employee'], 'أحمد');
    expect(newDevice['status'], 'بعهدة موظف');
    expect(await custody.documents(), hasLength(1));
    final doc=(await custody.documents()).single;
    final items=await custody.documentItems(doc['id'].toString());
    expect(items.first['accessories'],'شاحن قديم');
    expect(items.last['accessories'],'شاحن جديد وحقيبة');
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
    expect(await network.assignments(),hasLength(4));
    expect((await network.assignments()).where((row)=>row['device_id']!=null),hasLength(1));
  });

}
