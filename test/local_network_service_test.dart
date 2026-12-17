import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_network_service.dart';
import 'package:asset_flow_flutter/services/local_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late LocalDatabase database;
  late LocalNetworkService network;
  late LocalUser admin;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('asset_flow_network_');
    database = LocalDatabase.forTesting('${temp.path}/network.sqlite3');
    network = LocalNetworkService(database: database);
    admin = await LocalAuthService(database: database).createFirstAdministrator(
      username: 'network.admin',
      displayName: 'Network Administrator',
      password: 'Strong-Password-123',
    );

    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('network_switches', {
      'id': 'switch-1',
      'switch_number': 'SW-01',
      'name': 'Main floor switch',
      'ports_count': 8,
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    for (final id in ['device-1', 'device-2']) {
      await db.insert('devices', {
        'id': id,
        'name': id,
        'asset_number': 'ASSET-$id',
        'status': 'متاح',
        'data_json': '{}',
        'created_at': now,
        'updated_at': now,
      });
    }
  });

  tearDown(() async {
    await database.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('rejects read-only users from changing the switch port registry', () async {
    final viewer = await LocalAuthService(database: database).createUser(
      username: 'network.viewer',
      displayName: 'Read Only Viewer',
      password: 'Viewer-Password-123',
      role: 'viewer',
      actingAdministratorId: admin.id,
    );
    await expectLater(
      network.ensurePortsForSwitch(
        switchId: 'switch-1',
        actorId: viewer.id,
        username: viewer.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await network.assignments(actorId: viewer.id, username: viewer.username), isEmpty);
    final db = await database.database;
    await db.update('app_users', {'is_active': 0}, where: 'id = ?', whereArgs: [viewer.id]);
    await expectLater(
      network.assignments(actorId: viewer.id, username: viewer.username),
      throwsA(isA<StateError>()),
    );
  });

  test('creates a standalone port register and later assigns a device', () async {
    final created = await network.ensurePortsForSwitch(
      switchId: 'switch-1',
      actorId: admin.id,
      username: admin.username,
    );
    expect(created, 8);
    expect(await network.assignments(actorId: admin.id, username: admin.username), hasLength(8));
    expect(await network.ensurePortsForSwitch(
      switchId: 'switch-1',
      actorId: admin.id,
      username: admin.username,
    ), 0);

    await network.assignDevice(
      switchId: 'switch-1',
      portNumber: 5,
      deviceId: 'device-1',
      actorId: admin.id,
      username: admin.username,
    );
    final port = (await network.assignments(actorId: admin.id, username: admin.username))
        .singleWhere((row) => row['port_number'] == 5);
    expect(port['device_id'], 'device-1');
    expect(await network.assignments(actorId: admin.id, username: admin.username), hasLength(8));
  });

  test('assigns an existing device to a valid switch port', () async {
    await network.assignDevice(
      switchId: 'switch-1',
      portNumber: 3,
      deviceId: 'device-1',
      actorId: admin.id,
      username: admin.username,
    );

    final rows = await network.assignments(actorId: admin.id, username: admin.username);
    expect(rows, hasLength(1));
    expect(rows.single['port_number'], 3);
    expect(rows.single['device_id'], 'device-1');
    expect(await network.unassignedDevices(actorId: admin.id, username: admin.username), hasLength(1));
  });

  test('switch capacity cannot be reduced below its registered ports', () async {
    await network.ensurePortsForSwitch(
      switchId: 'switch-1',
      actorId: admin.id,
      username: admin.username,
    );
    final repository = LocalRepository(database: database);
    await expectLater(
      repository.save(
        'network_switches',
        id: 'switch-1',
        values: {
          'switch_number': 'SW-01',
          'name': 'Main floor switch',
          'ports_count': 4,
          'data_json': '{}',
        },
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect((await network.switches(actorId: admin.id, username: admin.username)).single['ports_count'], 8);
  });

  test('switch port registry enforces a safe maximum capacity', () async {
    final db = await database.database;
    await db.insert('network_switches', {
      'id': 'oversized-switch',
      'switch_number': 'SW-OVERSIZED',
      'name': 'Oversized switch',
      'ports_count': 4097,
      'data_json': '{}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    await expectLater(
      network.ensurePortsForSwitch(
        switchId: 'oversized-switch',
        actorId: admin.id,
        username: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await network.assignments(actorId: admin.id, username: admin.username), isEmpty);
  });

  test('switch deletion removes only empty port registers and preserves linked switches', () async {
    await network.ensurePortsForSwitch(
      switchId: 'switch-1',
      actorId: admin.id,
      username: admin.username,
    );
    await network.assignDevice(
      switchId: 'switch-1',
      portNumber: 2,
      deviceId: 'device-1',
      actorId: admin.id,
      username: admin.username,
    );
    final repository = LocalRepository(database: database);
    await expectLater(
      repository.delete(
        'network_switches',
        id: 'switch-1',
        actorId: admin.id,
        actorUsername: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      network.deleteSwitch(
        switchId: 'switch-1',
        actorId: admin.id,
        username: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await network.switches(actorId: admin.id, username: admin.username), hasLength(1));

    await network.unassign(
      (await network.assignments(actorId: admin.id, username: admin.username)).singleWhere((p) => p['device_id'] == 'device-1')['id'].toString(),
      actorId: admin.id,
      username: admin.username,
    );
    await network.deleteSwitch(
      switchId: 'switch-1',
      actorId: admin.id,
      username: admin.username,
    );
    expect(await network.switches(actorId: admin.id, username: admin.username), isEmpty);
    expect(await network.assignments(actorId: admin.id, username: admin.username), isEmpty);
  });

  test('rejects out-of-range and already occupied ports', () async {
    await expectLater(
      network.assignDevice(
        switchId: 'switch-1',
        portNumber: 9,
        deviceId: 'device-1',
        actorId: admin.id,
        username: admin.username,
      ),
      throwsA(isA<RangeError>()),
    );

    await network.assignDevice(
      switchId: 'switch-1',
      portNumber: 2,
      deviceId: 'device-1',
      actorId: admin.id,
      username: admin.username,
    );
    await expectLater(
      network.assignDevice(
        switchId: 'switch-1',
        portNumber: 2,
        deviceId: 'device-2',
        actorId: admin.id,
        username: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await network.assignments(actorId: admin.id, username: admin.username), hasLength(1));
  });

  test('prevents assigning one device twice and releases its port on unassign', () async {
    await network.assignDevice(
      switchId: 'switch-1',
      portNumber: 1,
      deviceId: 'device-1',
      actorId: admin.id,
      username: admin.username,
    );
    await expectLater(
      network.assignDevice(
        switchId: 'switch-1',
        portNumber: 2,
        deviceId: 'device-1',
        actorId: admin.id,
        username: admin.username,
      ),
      throwsA(isA<StateError>()),
    );

    final assignment = (await network.assignments(actorId: admin.id, username: admin.username)).single;
    await network.unassign(
      assignment['id'].toString(),
      actorId: admin.id,
      username: admin.username,
    );
    final ports = await network.assignments(actorId: admin.id, username: admin.username);
    expect(ports, hasLength(1));
    expect(ports.single['device_id'], isNull);
    expect(await network.unassignedDevices(actorId: admin.id, username: admin.username), hasLength(2));
  });
}
