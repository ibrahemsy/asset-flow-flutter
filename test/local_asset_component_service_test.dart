import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:asset_flow_flutter/services/local_asset_component_service.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';

void main() {
  late Directory temp;
  late LocalDatabase database;
  late LocalUser admin;
  late LocalAssetComponentService components;
  late LocalAuthService auth;
  late LocalDepartmentService departments;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('asset_flow_components_');
    database = LocalDatabase.forTesting('${temp.path}/components.sqlite3');
    auth = LocalAuthService(database: database);
    admin = await auth.createFirstAdministrator(
      username: 'parts.admin',
      displayName: 'مدير القطع',
      password: 'PartsAdmin123!',
    );
    components = LocalAssetComponentService(database: database);
    departments = LocalDepartmentService(database: database);
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('devices', {
      'id':'pc-1','asset_number':'PC-001','name':'حاسوب اختبار',
      'category':'حاسوب','status':'متاح','data_json':'{}',
      'created_at':now,'updated_at':now,
    });
    await db.insert('employees', {
      'id':'emp-1','employee_number':'E-001','full_name':'أحمد',
      'department':'الدعم','department_id':null,'status':'active',
      'data_json':'{}','created_at':now,'updated_at':now,
    });
  });

  tearDown(() async {
    await database.close();
    await temp.delete(recursive: true);
  });

  test('viewer cannot read internal component inventory or movement history', () async {
    final viewer = await auth.createUser(
      username: 'parts.viewer',
      displayName: 'مشاهد القطع',
      password: 'ViewerPass123!',
      role: 'viewer',
      actingAdministratorId: admin.id,
    );
    await expectLater(
      components.components(actorId: viewer.id, actorUsername: viewer.username),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      components.history('missing', actorId: viewer.id, actorUsername: viewer.username),
      throwsA(isA<StateError>()),
    );
  });

  test('internal component can be installed, replaced and removed with history', () async {
    await components.register(
      id:'ram-old',number:'CMP-RAM-001',deviceId:'pc-1',
      componentType:'RAM',name:'ذاكرة 8GB DDR4',
      manufacturer:'Kingston',model:'KVR26N19S8/8',
      serialNumber:'RAM-OLD',actorId:admin.id,actorUsername:admin.username,
    );
    await components.register(
      id:'ram-new',number:'CMP-RAM-002',deviceId:'pc-1',
      componentType:'RAM',name:'ذاكرة 16GB DDR4',
      manufacturer:'Kingston',model:'KVR32N22S8/16',
      serialNumber:'RAM-NEW',actorId:admin.id,actorUsername:admin.username,
    );
    await components.install(
      componentId:'ram-old',actorId:admin.id,
      actorUsername:admin.username,reason:'تركيب الذاكرة القديمة',
    );
    final movement = await components.replace(
      oldComponentId:'ram-old',newComponentId:'ram-new',
      actorId:admin.id,actorUsername:admin.username,
      reason:'ترقية الذاكرة',
    );
    expect(movement,startsWith('CMP-'));
    var rows=await components.components(deviceId:'pc-1', actorId:admin.id,actorUsername:admin.username);
    expect(rows.singleWhere((r)=>r['id']=='ram-old')['status'],'in_stock');
    expect(rows.singleWhere((r)=>r['id']=='ram-new')['status'],'installed');
    await components.remove(
      componentId:'ram-new',actorId:admin.id,
      actorUsername:admin.username,reason:'فك الذاكرة للفحص',
      condition:'يحتاج فحص',
    );
    rows=await components.components(deviceId:'pc-1', actorId:admin.id,actorUsername:admin.username);
    expect(rows.singleWhere((r)=>r['id']=='ram-new')['status'],'maintenance');
    expect(await components.history('ram-old',actorId:admin.id,actorUsername:admin.username),hasLength(3));
    expect(await components.history('ram-new',actorId:admin.id,actorUsername:admin.username),hasLength(3));
  });

  test('failed component replacement changes neither component', () async {
    await components.register(
      id:'ssd-old',number:'CMP-SSD-001',deviceId:'pc-1',
      componentType:'SSD',name:'SSD 256GB',
      actorId:admin.id,actorUsername:admin.username,
    );
    await components.register(
      id:'ssd-new',number:'CMP-SSD-002',deviceId:'pc-1',
      componentType:'SSD',name:'SSD 512GB',
      actorId:admin.id,actorUsername:admin.username,
    );
    await components.install(
      componentId:'ssd-old',actorId:admin.id,
      actorUsername:admin.username,reason:'تركيب SSD',
    );
    await expectLater(
      components.replace(
        oldComponentId:'ssd-old',newComponentId:'missing',
        actorId:admin.id,actorUsername:admin.username,reason:'استبدال',
      ),
      throwsA(isA<StateError>()),
    );
    final rows=await components.components(deviceId:'pc-1', actorId:admin.id,actorUsername:admin.username);
    expect(rows.singleWhere((r)=>r['id']=='ssd-old')['status'],'installed');
    expect(rows.singleWhere((r)=>r['id']=='ssd-new')['status'],'in_stock');
  });

  test('creating departments requires an active director and writes audit history', () async {
    final technician = await LocalAuthService(database: database).createUser(
      username: 'parts.tech',
      displayName: 'فني',
      password: 'PartsTech123!',
      role: 'technician',
      actingAdministratorId: admin.id,
    );

    await expectLater(
      departments.createDepartment(
        id: 'dept-denied',
        code: 'DENIED',
        name: 'قسم غير مصرح',
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
    await departments.createDepartment(
      id: 'dept-authorized',
      code: 'AUTHORIZED',
      name: 'قسم مصرح',
      actorId: admin.id,
      actorUsername: admin.username,
    );
    final db = await database.database;
    expect(
      await db.query('departments', where: 'id = ?', whereArgs: ['dept-denied']),
      isEmpty,
    );
    expect(
      await db.query('audit_logs', where: 'action = ? AND entity_id = ?',
        whereArgs: ['create_department', 'dept-authorized']),
      hasLength(1),
    );
  });

  test('employee department transfer updates current department and preserves history', () async {
    await departments.createDepartment(id:'dept-a',code:'A',name:'الدعم',actorId:admin.id,actorUsername:admin.username);
    await departments.createDepartment(id:'dept-b',code:'B',name:'الشبكات',actorId:admin.id,actorUsername:admin.username);
    final db=await database.database;
    await db.update('employees',{'department_id':'dept-a'},where:'id = ?',whereArgs:['emp-1']);
    final movement=await departments.transferEmployee(
      employeeId:'emp-1',destinationDepartmentId:'dept-b',
      actorId:admin.id,actorUsername:admin.username,
      reason:'نقل تنظيمي',
    );
    expect(movement,isNotEmpty);
    final employee=(await db.query('employees',where:'id = ?',whereArgs:['emp-1'])).single;
    expect(employee['department'],'الشبكات');
    expect(employee['department_id'],'dept-b');
    final history=await departments.employeeHistory('emp-1',actorId:admin.id,actorUsername:admin.username);
    expect(history,hasLength(1));
    expect(history.single['from_department'],'الدعم');
    expect(history.single['to_department'],'الشبكات');
  });
}
