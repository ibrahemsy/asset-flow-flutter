import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_custody_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late LocalDatabase database;
  late LocalAuthService auth;
  late LocalCustodyService custody;
  late LocalUser admin;

  Future<void> addDevice(String id,String name) async {
    final db=await database.database;
    final now=DateTime.now().toUtc().toIso8601String();
    await db.insert('devices',{'id':id,'name':name,'asset_number':'ASSET-'+id,
      'status':'متاح','data_json':'{}','created_at':now,'updated_at':now});
  }

  setUp(() async {
    temp=await Directory.systemTemp.createTemp('asset_flow_custody_');
    database=LocalDatabase.forTesting(temp.path+'/custody.sqlite3');
    auth=LocalAuthService(database:database);
    custody=LocalCustodyService(database:database);
    admin=await auth.createFirstAdministrator(username:'custody.admin',
      displayName:'Custody Administrator',password:'Strong-Password-123');
    await addDevice('device-1','حاسوب محمول');
    await addDevice('device-2','طابعة');
  });
  tearDown(() async {
    await database.close();
    if(await temp.exists()) await temp.delete(recursive:true);
  });

  test('one handover assigns multiple devices and creates one numbered document',() async {
    final number=await custody.handover(employee:'أحمد محمد',
      deviceIds:['device-1','device-2'],actorId:admin.id,actorUsername:admin.username,
      accessories:'شاحن، حقيبة');
    final db=await database.database;
    final devices=await db.query('devices',orderBy:'id');
    expect(number,startsWith('HND-'));
    expect(devices.every((d)=>d['assigned_employee']=='أحمد محمد'),isTrue);
    expect(devices.every((d)=>d['status']=='بعهدة موظف'),isTrue);
    expect((await custody.documents()).length,1);
    expect((await custody.documentItems((await custody.documents()).single['id'].toString())).length,2);
  });

  test('normalizes custodian names consistently across handover and transfer',() async {
    await custody.handover(employee:'  أحمد محمد  ',deviceIds:['device-1'],
      actorId:admin.id,actorUsername:admin.username);
    var row=(await (await database.database).query('devices',
      where:'id=?',whereArgs:['device-1'])).single;
    expect(row['assigned_employee'],'أحمد محمد');

    var document=(await custody.documents()).first;
    expect(document['employee_to'],'أحمد محمد');
    expect(document['received_by'],'أحمد محمد');

    await custody.transfer(fromEmployee:' أحمد محمد ',toEmployee:' سارة علي  ',
      deviceIds:['device-1'],actorId:admin.id,actorUsername:admin.username);
    row=(await (await database.database).query('devices',
      where:'id=?',whereArgs:['device-1'])).single;
    expect(row['assigned_employee'],'سارة علي');
    document=(await custody.documents()).first;
    expect(document['employee_from'],'أحمد محمد');
    expect(document['employee_to'],'سارة علي');
  });

  test('return and transfer update current custodian and retain movement history',() async {
    await custody.handover(employee:'أحمد محمد',deviceIds:['device-1'],
      actorId:admin.id,actorUsername:admin.username);
    final transfer=await custody.transfer(fromEmployee:'أحمد محمد',toEmployee:'سارة علي',
      deviceIds:['device-1'],actorId:admin.id,actorUsername:admin.username);
    expect(transfer,startsWith('TRF-'));
    var row=(await (await database.database).query('devices',where:'id=?',whereArgs:['device-1'])).single;
    expect(row['assigned_employee'],'سارة علي');
    final returned=await custody.returnDevices(employee:'سارة علي',deviceIds:['device-1'],
      actorId:admin.id,actorUsername:admin.username,condition:'سليم');
    expect(returned,startsWith('RTN-'));
    row=(await (await database.database).query('devices',where:'id=?',whereArgs:['device-1'])).single;
    expect(row['assigned_employee'],isNull);
    expect(row['status'],'متاح');
    expect((await (await database.database).query('movements',where:'device_id=?',whereArgs:['device-1'])).length,3);
  });

  test('handover rejects a device with a missing availability status',() async {
    final db=await database.database;
    await db.update('devices',{'status':''},where:'id=?',whereArgs:['device-1']);
    await expectLater(custody.handover(employee:'أحمد محمد',deviceIds:['device-1'],
      actorId:admin.id,actorUsername:admin.username),throwsA(isA<StateError>()));
    expect((await custody.documents()).isEmpty,isTrue);
    final row=(await db.query('devices',where:'id=?',whereArgs:['device-1'])).single;
    expect(row['assigned_employee'],isNull);
    expect(row['status'],'');
  });

  test('cannot hand over an already assigned device and transaction rolls back',() async {
    await custody.handover(employee:'أحمد محمد',deviceIds:['device-1'],
      actorId:admin.id,actorUsername:admin.username);
    await expectLater(custody.handover(employee:'سارة علي',deviceIds:['device-1'],
      actorId:admin.id,actorUsername:admin.username),throwsA(isA<StateError>()));
    expect((await custody.documents()).length,1);
    final row=(await (await database.database).query('devices',where:'id=?',whereArgs:['device-1'])).single;
    expect(row['assigned_employee'],'أحمد محمد');
  });

  test('transfer rejects an empty source custodian without mutating available devices',() async {
    await expectLater(custody.transfer(fromEmployee:'',toEmployee:'أحمد محمد',
      deviceIds:['device-1'],actorId:admin.id,actorUsername:admin.username),
      throwsA(isA<ArgumentError>()));
    expect((await custody.documents()).isEmpty,isTrue);
    final row=(await (await database.database).query('devices',
      where:'id=?',whereArgs:['device-1'])).single;
    expect(row['assigned_employee'],isNull);
    expect(row['status'],'متاح');
  });

  test('replacement rejects an empty employee before changing device assignments',() async {
    await expectLater(custody.replaceDevice(employee:'',oldDeviceId:'device-1',
      newDeviceId:'device-2',actorId:admin.id,actorUsername:admin.username),
      throwsA(isA<ArgumentError>()));
    expect((await custody.documents()).isEmpty,isTrue);
    final rows=await (await database.database).query('devices',orderBy:'id');
    expect(rows.every((row)=>row['assigned_employee']==null),isTrue);
  });

  test('replacement links the old and new device in one document',() async {
    await custody.handover(employee:'أحمد محمد',deviceIds:['device-1'],
      actorId:admin.id,actorUsername:admin.username);
    final number=await custody.replaceDevice(employee:'أحمد محمد',oldDeviceId:'device-1',
      newDeviceId:'device-2',actorId:admin.id,actorUsername:admin.username);
    expect(number,startsWith('REP-'));
    final rows=await (await database.database).query('devices',orderBy:'id');
    expect(rows[0]['assigned_employee'],isNull);
    expect(rows[1]['assigned_employee'],'أحمد محمد');
    final docs=await custody.documents();
    expect((await custody.documentItems(docs.first['id'].toString())).length,2);
  });
}
