import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late LocalDatabase database;
  late LocalAuthService auth;
  late LocalRepository repository;
  late LocalUser admin;
  late LocalUser technician;
  late LocalUser viewer;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('asset_flow_repository_');
    database = LocalDatabase.forTesting('${temp.path}/repository.sqlite3');
    auth = LocalAuthService(database: database);
    repository = LocalRepository(database: database);
    admin = await auth.createFirstAdministrator(
      username: 'repository.admin',
      displayName: 'Repository Admin',
      password: 'Admin-Password-123',
    );
    technician = await auth.createUser(
      username: 'repository.tech',
      displayName: 'Repository Technician',
      password: 'Tech-Password-1234',
      role: 'technician',
      actingAdministratorId: admin.id,
    );
    viewer = await auth.createUser(
      username: 'repository.viewer',
      displayName: 'Repository Viewer',
      password: 'Viewer-Password-123',
      role: 'viewer',
      actingAdministratorId: admin.id,
    );
  });

  tearDown(() async {
    await database.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('technician can save operational records', () async {
    await repository.save(
      'devices',
      id: 'device-1',
      values: {'name': 'Laptop', 'status': 'متاح', 'data_json': '{}'},
      actorId: technician.id,
      actorUsername: technician.username,
    );
    expect(await repository.byId('devices', 'device-1', actorId: technician.id, actorUsername: technician.username), isNotNull);
  });

  test('viewer cannot create or delete records', () async {
    await expectLater(
      repository.save(
        'devices',
        id: 'blocked-device',
        values: {'name': 'Blocked', 'status': 'متاح', 'data_json': '{}'},
        actorId: viewer.id,
        actorUsername: viewer.username,
      ),
      throwsA(isA<StateError>()),
    );
    await repository.save(
      'devices',
      id: 'owned-device',
      values: {'name': 'Owned', 'status': 'متاح', 'data_json': '{}'},
      actorId: technician.id,
      actorUsername: technician.username,
    );
    await expectLater(
      repository.delete(
        'devices',
        id: 'owned-device',
        actorId: viewer.id,
        actorUsername: viewer.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await repository.byId('devices', 'owned-device', actorId: technician.id, actorUsername: technician.username), isNotNull);
  });

  test('only a director can create or review approval requests', () async {
    final request = {
      'request_type': 'update',
      'entity_type': 'devices',
      'requested_by': technician.id,
      'status': 'pending',
      'data_json': '{}',
    };
    await expectLater(
      repository.save(
        'pending_requests',
        id: 'request-blocked',
        values: request,
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
    await repository.save(
      'pending_requests',
      id: 'request-1',
      values: request,
      actorId: admin.id,
      actorUsername: admin.username,
    );
    expect(
      await repository.byId(
        'pending_requests',
        'request-1',
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      isNotNull,
    );
  });

  test('only an active director can read approval requests and audit logs', () async {
    await repository.save(
      'pending_requests',
      id: 'request-read-test',
      values: {
        'request_type': 'create',
        'entity_type': 'devices',
        'requested_by': technician.id,
        'status': 'pending',
        'data_json': '{}',
      },
      actorId: admin.id,
      actorUsername: admin.username,
    );

    expect(
      await repository.all(
        'pending_requests',
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      hasLength(1),
    );
    expect(
      await repository.auditLogs(
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      isNotEmpty,
    );

    await expectLater(
      repository.all('pending_requests', actorId: technician.id, actorUsername: technician.username),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repository.all(
        'pending_requests',
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repository.auditLogs(),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repository.byId('pending_requests', 'request-read-test', actorId: technician.id, actorUsername: technician.username),
      throwsA(isA<StateError>()),
    );
  });

  test('inactive accounts cannot mutate local data', () async {
    await auth.setUserActive(
      actingAdministratorId: admin.id,
      targetUserId: technician.id,
      active: false,
    );
    await expectLater(
      repository.save(
        'devices',
        id: 'inactive-device',
        values: {'name': 'Inactive', 'status': 'متاح', 'data_json': '{}'},
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repository.all('devices', actorId: technician.id, actorUsername: technician.username),
      throwsA(isA<StateError>()),
    );
  });

  test('existing employee department cannot be changed outside transfer workflow', () async {
    const employeeId = 'employee-department-guard';
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('departments', {
      'id': 'department-guard-it',
      'code': 'GUARD-IT',
      'name': 'تقنية المعلومات',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });
    await repository.save(
      'employees',
      id: employeeId,
      values: {
        'employee_number': 'EMP-DEPT-001',
        'full_name': 'موظف القسم',
        'department': 'تقنية المعلومات',
        'department_id': 'department-guard-it',
        'status': 'active',
        'data_json': '{}',
      },
      actorId: admin.id,
      actorUsername: admin.username,
    );
    await expectLater(
      repository.save(
        'employees',
        id: employeeId,
        values: {'department': 'الشؤون المالية'},
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repository.save(
        'employees',
        id: employeeId,
        values: {'department_id': 'department-guard-finance'},
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    final saved = await repository.byId(
      'employees',
      employeeId,
      actorId: admin.id,
      actorUsername: admin.username,
    );
    expect(saved?['department'],'تقنية المعلومات');
    expect(saved?['department_id'],'department-guard-it');
  });

  test('new employee department must reference an active department and cannot bypass transfer history', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    for (final department in [
      {'id': 'department-it', 'code': 'IT', 'name': 'تقنية المعلومات'},
      {'id': 'department-finance', 'code': 'FIN', 'name': 'الشؤون المالية'},
    ]) {
      await db.insert('departments', {
        ...department,
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
      });
    }

    await repository.save(
      'employees',
      id: 'employee-managed-department',
      values: {
        'employee_number': 'EMP-MANAGED-001',
        'full_name': 'موظف مرتبط بقسم',
        'department': 'تقنية المعلومات',
        'department_id': 'department-it',
        'status': 'active',
        'data_json': '{}',
      },
      actorId: admin.id,
      actorUsername: admin.username,
    );
    final saved = await repository.byId(
      'employees',
      'employee-managed-department',
      actorId: admin.id,
      actorUsername: admin.username,
    );
    expect(saved?['department_id'], 'department-it');

    await expectLater(
      repository.save(
        'employees',
        id: 'employee-managed-department',
        values: {'department_id': 'department-finance'},
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      repository.save(
        'employees',
        id: 'employee-name-only-department',
        values: {
          'employee_number': 'EMP-MANAGED-003',
          'full_name': 'موظف بقسم نصي فقط',
          'department': 'تقنية المعلومات',
          'status': 'active',
          'data_json': '{}',
        },
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      repository.save(
        'employees',
        id: 'employee-invalid-department',
        values: {
          'employee_number': 'EMP-MANAGED-002',
          'full_name': 'موظف بقسم غير صالح',
          'department': 'قسم غير موجود',
          'department_id': 'department-missing',
          'status': 'active',
          'data_json': '{}',
        },
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      throwsA(isA<StateError>()),
    );

    await db.insert('departments', {
      'id': 'department-inactive',
      'code': 'INACTIVE',
      'name': 'قسم غير نشط',
      'is_active': 0,
      'created_at': now,
      'updated_at': now,
    });
    await expectLater(
      repository.save(
        'employees',
        id: 'employee-inactive-department',
        values: {
          'employee_number': 'EMP-MANAGED-004',
          'full_name': 'موظف بقسم غير نشط',
          'department': 'قسم غير نشط',
          'department_id': 'department-inactive',
          'status': 'active',
          'data_json': '{}',
        },
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('employee create and update always maintain required UTC timestamps', () async {
    const employeeId = 'employee-timestamp-test';
    await repository.save(
      'employees',
      id: employeeId,
      values: {
        'employee_number': 'EMP-TIME-001',
        'full_name': 'موظف اختبار التوقيت',
        'status': 'active',
        'data_json': '{}',
      },
      actorId: admin.id,
      actorUsername: admin.username,
    );

    final created = await repository.byId('employees', employeeId, actorId: admin.id, actorUsername: admin.username);
    expect(created, isNotNull);
    expect(DateTime.tryParse(created!['created_at'] as String), isNotNull);
    expect(DateTime.tryParse(created['updated_at'] as String), isNotNull);
    final originalCreatedAt = created['created_at'];

    await repository.save(
      'employees',
      id: employeeId,
      values: {
        'employee_number': 'EMP-TIME-001',
        'full_name': 'موظف اختبار بعد التعديل',
        'status': 'active',
        'data_json': '{}',
      },
      actorId: admin.id,
      actorUsername: admin.username,
    );

    final updated = await repository.byId('employees', employeeId, actorId: admin.id, actorUsername: admin.username);
    expect(updated, isNotNull);
    expect(updated!['created_at'], originalCreatedAt);
    expect(DateTime.tryParse(updated['updated_at'] as String), isNotNull);
    expect(updated['full_name'], 'موظف اختبار بعد التعديل');
  });

  test('employee records cannot be deleted while assigned assets still reference them', () async {
    final db = await database.database;
    await db.insert('employees', {
      'id': 'employee-1',
      'employee_number': 'EMP-0001',
      'full_name': 'موظف اختبار',
      'status': 'active',
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    await db.insert('devices', {
      'id': 'employee-device',
      'name': 'Assigned laptop',
      'asset_number': 'AST-EMP-1',
      'status': 'بعهدة موظف',
      'assigned_employee': 'موظف اختبار',
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    await expectLater(
      repository.delete(
        'employees',
        id: 'employee-1',
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await repository.byId('employees', 'employee-1', actorId: admin.id, actorUsername: admin.username), isNotNull);
  });

  test('employee deletion distinguishes duplicate names and blocks assigned accessories', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    for (final employee in [
      {'id': 'duplicate-employee-1', 'employee_number': 'EMP-DUP-001'},
      {'id': 'duplicate-employee-2', 'employee_number': 'EMP-DUP-002'},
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
    await db.insert('devices', {
      'id': 'duplicate-owner-device',
      'name': 'Laptop assigned to second Ahmad',
      'asset_number': 'AST-DUP-002',
      'status': 'بعهدة موظف',
      'assigned_employee': 'أحمد',
      'assigned_employee_id': 'duplicate-employee-2',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('asset_accessories', {
      'id': 'duplicate-owner-accessory',
      'accessory_number': 'ACC-DUP-002',
      'name': 'Mouse assigned to second Ahmad',
      'category': 'ملحقات حاسوب',
      'condition': 'سليم',
      'status': 'available',
      'assigned_employee': 'أحمد',
      'assigned_employee_id': 'duplicate-employee-2',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });

    // The second employee's assets must not prevent deleting the first
    // employee merely because both people have the same display name.
    await repository.delete(
      'employees',
      id: 'duplicate-employee-1',
      actorId: admin.id,
      actorUsername: admin.username,
    );
    expect(
      await repository.byId(
        'employees',
        'duplicate-employee-1',
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      isNull,
    );

    // The actual owner cannot be deleted while an assigned accessory remains.
    await expectLater(
      repository.delete(
        'employees',
        id: 'duplicate-employee-2',
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      await repository.byId(
        'employees',
        'duplicate-employee-2',
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      isNotNull,
    );
  });

  test('employee cannot be deleted while serial-tracked stock is assigned', () async {
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('employees', {
      'id': 'serial-stock-employee',
      'employee_number': 'EMP-SERIAL-001',
      'full_name': 'موظف القطع التسلسلية',
      'status': 'active',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('stock_items', {
      'id': 'serial-stock-item',
      'item_code': 'SERIAL-STOCK-ITEM',
      'name': 'قرص SSD تسلسلي',
      'category': 'تخزين',
      'unit': 'قطعة',
      'track_serial': 1,
      'minimum_quantity': 0,
      'compatibility_json': '[]',
      'data_json': '{}',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('stock_item_serials', {
      'id': 'serial-stock-unit',
      'item_id': 'serial-stock-item',
      'serial_number': 'SSD-EMPLOYEE-001',
      'status': 'issued',
      'assigned_employee': 'موظف القطع التسلسلية',
      'assigned_employee_id': 'serial-stock-employee',
      'last_movement_number': 'STK-ISSUE-001',
      'created_at': now,
      'updated_at': now,
    });

    await expectLater(
      repository.delete(
        'employees',
        id: 'serial-stock-employee',
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      await repository.byId(
        'employees',
        'serial-stock-employee',
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      isNotNull,
    );
  });

  test('movement history remains readable but cannot be changed through generic repository actions', () async {
    final db = await database.database;
    await db.insert('movements', {
      'id': 'immutable-movement',
      'reference_number': 'HND-TEST-0001',
      'type': 'handover',
      'device_id': null,
      'date': DateTime.now().toUtc().toIso8601String(),
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });

    expect(await repository.all('movements', actorId: technician.id, actorUsername: technician.username), hasLength(1));
    await expectLater(
      repository.save(
        'movements',
        id: 'immutable-movement',
        values: {'type': 'forged'},
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repository.delete(
        'movements',
        id: 'immutable-movement',
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await repository.all('movements', actorId: technician.id, actorUsername: technician.username), hasLength(1));
  });

  test('generic deletion fails closed for a device with a non-available status even when assignee is blank', () async {
    final db = await database.database;
    await db.insert('devices', {
      'id': 'inconsistent-custody-device',
      'name': 'Legacy custody device',
      'status': 'بعهدة موظف',
      'assigned_employee': null,
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });

    await expectLater(
      repository.delete(
        'devices',
        id: 'inconsistent-custody-device',
        actorId: technician.id,
        actorUsername: technician.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      await repository.byId('devices', 'inconsistent-custody-device', actorId: technician.id, actorUsername: technician.username),
      isNotNull,
    );
  });
}
