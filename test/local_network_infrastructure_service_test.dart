import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_network_infrastructure_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late LocalDatabase database;
  late LocalNetworkInfrastructureService infrastructure;
  late LocalUser admin;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('asset_flow_network_infrastructure_');
    database = LocalDatabase.forTesting('${temp.path}/infrastructure.sqlite3');
    infrastructure = LocalNetworkInfrastructureService(database: database);
    admin = await LocalAuthService(database: database).createFirstAdministrator(
      username: 'infra.admin',
      displayName: 'Infrastructure Administrator',
      password: 'Strong-Password-123',
    );

    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('network_switches', {
      'id': 'switch-1',
      'switch_number': 'SW-01',
      'name': 'Floor switch',
      'ports_count': 8,
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('network_switch_ports', {
      'id': 'switch-1-port-1',
      'switch_id': 'switch-1',
      'port_number': 1,
      'device_id': null,
      'data_json': '{}',
    });
    await db.insert('devices', {
      'id': 'computer-1',
      'name': 'Office computer',
      'category': 'Computer',
      'asset_number': 'PC-001',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('devices', {
      'id': 'hub-1',
      'name': 'Office hub',
      'category': 'Hub',
      'asset_number': 'HUB-001',
      'data_json': '{}',
      'created_at': now,
      'updated_at': now,
    });
  });

  tearDown(() async {
    await database.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<Map<String, String>> createLocation() async {
    final building = await infrastructure.createBuilding(
      code: 'BLD-A', name: 'Main building',
      actorId: admin.id, username: admin.username,
    );
    final floor = await infrastructure.createFloor(
      buildingId: building, floorNumber: '2', name: 'Second floor',
      actorId: admin.id, username: admin.username,
    );
    final room = await infrastructure.createRoom(
      floorId: floor, roomNumber: '205', name: 'Office 205',
      actorId: admin.id, username: admin.username,
    );
    final outlet = await infrastructure.createOutlet(
      roomId: room, outletNumber: 'N-205-01', label: 'Desk 1',
      actorId: admin.id, username: admin.username,
    );
    final jack = await infrastructure.createJack(
      outletId: outlet, jackNumber: 1, usageType: 'lan',
      networkName: 'LAN', actorId: admin.id, username: admin.username,
    );
    final jack2 = await infrastructure.createJack(
      outletId: outlet, jackNumber: 2, usageType: 'internet',
      networkName: 'Internet', actorId: admin.id, username: admin.username,
    );
    return {'building': building, 'floor': floor, 'room': room,
      'outlet': outlet, 'jack': jack, 'jack2': jack2};
  }

  test('accepts locally defined network usage types for jacks and routes', () async {
    final location = await createLocation();
    final customJack = await infrastructure.createJack(
      outletId: location['outlet']!,
      jackNumber: 3,
      usageType: 'شبكة أجهزة طبية',
      networkName: 'Medical-IoT',
      actorId: admin.id,
      username: admin.username,
    );
    final routeId = await infrastructure.createCableRoute(
      code: 'ROUTE-CUSTOM',
      name: 'Medical network route',
      usageType: 'شبكة أجهزة طبية',
      actorId: admin.id,
      username: admin.username,
    );
    final customCableId = await infrastructure.createCable(
      cableNumber: 'CAB-CUSTOM-01',
      connectionType: 'computer_to_outlet',
      endpointAType: 'device',
      endpointAId: 'computer-1',
      endpointAPort: 'NIC2',
      endpointBType: 'outlet_jack',
      endpointBId: location['jack2']!,
      cableType: 'Cat6',
      lengthMeters: 3,
      lengthKind: 'actual',
      usageType: 'شبكة أجهزة طبية',
      actorId: admin.id,
      username: admin.username,
    );
    final db = await database.database;
    final jackRows = await db.query(
      'network_outlet_jacks',
      where: 'id = ?',
      whereArgs: [customJack],
    );
    final routeRows = await db.query(
      'network_cable_routes',
      where: 'id = ?',
      whereArgs: [routeId],
    );
    expect(jackRows.single['usage_type'], 'شبكة أجهزة طبية');
    expect(routeRows.single['usage_type'], 'شبكة أجهزة طبية');
    final cableRows = await infrastructure.cables(
      actorId: admin.id,
      username: admin.username,
    );
    expect(cableRows.singleWhere((row) => row['id'] == customCableId)['usage_type'], 'شبكة أجهزة طبية');
  });

  test('records building, floor, room, outlet and individually classified jacks', () async {
    final location = await createLocation();
    final rows = await infrastructure.outlets(actorId: admin.id, username: admin.username);
    expect(rows, hasLength(2));
    expect(rows.map((r) => r['building_code']).toSet(), {'BLD-A'});
    expect(rows.map((r) => r['room_number']).toSet(), {'205'});
    expect(rows.map((r) => r['jack_number']).toSet(), {1, 2});
    expect(rows.map((r) => r['usage_type']).toSet(), {'lan', 'internet'});
    expect(location['outlet'], isNotEmpty);
  });

  test('models the two physical sides of a wall jack as separate cable endpoints', () async {
    final location = await createLocation();
    final computerCable = await infrastructure.createCable(
      cableNumber: 'CAB-0001',
      connectionType: 'computer_to_outlet',
      endpointAType: 'device', endpointAId: 'computer-1', endpointAPort: 'NIC1',
      endpointBType: 'outlet_jack', endpointBId: location['jack']!,
      cableType: 'Cat6', lengthMeters: 2.5, lengthKind: 'actual',
      usageType: 'lan', actorId: admin.id, username: admin.username,
    );
    final backboneCable = await infrastructure.createCable(
      cableNumber: 'CAB-0002',
      connectionType: 'outlet_to_switch',
      endpointAType: 'outlet_back', endpointAId: location['jack']!,
      endpointBType: 'switch_port', endpointBId: 'switch-1-port-1',
      cableType: 'Cat6', lengthMeters: 31, lengthKind: 'estimated',
      usageType: 'lan', actorId: admin.id, username: admin.username,
    );
    final cables = await infrastructure.cables(actorId: admin.id, username: admin.username);
    expect(cables, hasLength(2));
    expect(cables.firstWhere((c) => c['id'] == computerCable)['length_kind'], 'actual');
    expect(cables.firstWhere((c) => c['id'] == backboneCable)['length_m'], 31);
    expect(cables.firstWhere((c) => c['id'] == backboneCable)['endpoint_a_type'], 'outlet_back');
    final summary = await infrastructure.cableLengthSummary(actorId: admin.id, username: admin.username);
    expect(summary, hasLength(2));
    expect(summary.map((row) => (row['total_meters'] as num).toDouble()).toSet(), {2.5, 31.0});
  });

  test('prevents one physical endpoint from being assigned to two installed cables', () async {
    final location = await createLocation();
    await infrastructure.createCable(
      cableNumber: 'CAB-0101',
      connectionType: 'computer_to_outlet',
      endpointAType: 'device', endpointAId: 'computer-1', endpointAPort: 'NIC1',
      endpointBType: 'outlet_jack', endpointBId: location['jack']!,
      cableType: 'Cat6', lengthMeters: 2, lengthKind: 'actual',
      usageType: 'lan', actorId: admin.id, username: admin.username,
    );
    await expectLater(
      infrastructure.createCable(
        cableNumber: 'CAB-0102',
        connectionType: 'computer_to_outlet',
        endpointAType: 'device', endpointAId: 'computer-1', endpointAPort: 'NIC1',
        endpointBType: 'outlet_jack', endpointBId: location['jack2']!,
        cableType: 'Cat6', lengthMeters: 3, lengthKind: 'actual',
        usageType: 'internet', actorId: admin.id, username: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('retains cable history and releases endpoints after marking a cable faulty', () async {
    final location = await createLocation();
    final cableId = await infrastructure.createCable(
      cableNumber: 'CAB-0201',
      connectionType: 'computer_to_outlet',
      endpointAType: 'device', endpointAId: 'computer-1', endpointAPort: 'NIC1',
      endpointBType: 'outlet_jack', endpointBId: location['jack']!,
      cableType: 'Cat6', lengthMeters: 2, lengthKind: 'actual',
      usageType: 'lan', actorId: admin.id, username: admin.username,
    );
    await infrastructure.updateCableStatus(
      cableId: cableId, status: 'faulty', reason: 'قطع في الكابل',
      actorId: admin.id, username: admin.username,
    );
    final history = await infrastructure.cableHistory(
      cableId: cableId, actorId: admin.id, username: admin.username,
    );
    expect(history, hasLength(2));
    expect(history.last['action'], 'status_change');
    expect((await infrastructure.cables(actorId: admin.id, username: admin.username))
      .single['status'], 'faulty');
    await expectLater(
      infrastructure.createCable(
        cableNumber: 'CAB-0202',
        connectionType: 'computer_to_outlet',
        endpointAType: 'device', endpointAId: 'computer-1', endpointAPort: 'NIC1',
        endpointBType: 'outlet_jack', endpointBId: location['jack2']!,
        cableType: 'Cat6', lengthMeters: 4, lengthKind: 'estimated',
        usageType: 'internet', actorId: admin.id, username: admin.username,
      ),
      throwsA(isA<StateError>()),
    );
    await infrastructure.updateCableStatus(
      cableId: cableId, status: 'disconnected', reason: 'فصل الكابل التالف واستبداله',
      actorId: admin.id, username: admin.username,
    );
    await infrastructure.createCable(
      cableNumber: 'CAB-0202',
      connectionType: 'computer_to_outlet',
      endpointAType: 'device', endpointAId: 'computer-1', endpointAPort: 'NIC1',
      endpointBType: 'outlet_jack', endpointBId: location['jack2']!,
      cableType: 'Cat6', lengthMeters: 4, lengthKind: 'estimated',
      usageType: 'internet', actorId: admin.id, username: admin.username,
    );
  });

  test('issues actual cable length from the selected warehouse atomically', () async {
    final location = await createLocation();
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('warehouses', {
      'id': 'cable-warehouse', 'code': 'WH-CABLE', 'name': 'Cable warehouse',
      'warehouse_type': 'main', 'is_active': 1, 'data_json': '{}',
      'created_at': now, 'updated_at': now,
    });
    await db.insert('stock_items', {
      'id': 'cat6-meter', 'item_code': 'CAT6-M', 'name': 'Cat6 cable',
      'category': 'كابلات شبكات', 'unit': 'متر', 'track_serial': 0,
      'minimum_quantity': 5, 'compatibility_json': '[]', 'data_json': '{}',
      'is_active': 1, 'created_at': now, 'updated_at': now,
    });
    await db.insert('stock_balances', {
      'id': 'cat6-balance', 'warehouse_id': 'cable-warehouse',
      'item_id': 'cat6-meter', 'quantity': 305, 'reserved_quantity': 10,
      'updated_at': now,
    });
    final cableId = await infrastructure.createCable(
      cableNumber: 'CAB-STOCK-01',
      connectionType: 'computer_to_outlet',
      endpointAType: 'device', endpointAId: 'computer-1', endpointAPort: 'NIC1',
      endpointBType: 'outlet_jack', endpointBId: location['jack']!,
      cableType: 'Cat6', lengthMeters: 40, lengthKind: 'actual',
      usageType: 'lan', stockItemId: 'cat6-meter',
      stockWarehouseId: 'cable-warehouse',
      actorId: admin.id, username: admin.username,
    );
    final balance = (await db.query('stock_balances', where: 'id = ?', whereArgs: ['cat6-balance'])).single;
    expect(balance['quantity'], 265);
    expect(balance['reserved_quantity'], 10);
    final movement = (await db.query('stock_movements',
      where: 'reference_number = ?', whereArgs: ['CAB-STOCK-01'])).single;
    expect(movement['movement_type'], 'issue');
    expect(movement['quantity'], 40);
    final cable = (await infrastructure.cables(actorId: admin.id, username: admin.username))
      .singleWhere((row) => row['id'] == cableId);
    expect(cable['stock_movement_number'], movement['movement_number']);
  });

  test('does not issue stock for estimated lengths or insufficient balance', () async {
    final location = await createLocation();
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('warehouses', {
      'id': 'cable-warehouse', 'code': 'WH-CABLE', 'name': 'Cable warehouse',
      'warehouse_type': 'main', 'is_active': 1, 'data_json': '{}',
      'created_at': now, 'updated_at': now,
    });
    await db.insert('stock_items', {
      'id': 'cat6-meter', 'item_code': 'CAT6-M', 'name': 'Cat6 cable',
      'category': 'كابلات شبكات', 'unit': 'متر', 'track_serial': 0,
      'minimum_quantity': 0, 'compatibility_json': '[]', 'data_json': '{}',
      'is_active': 1, 'created_at': now, 'updated_at': now,
    });
    await db.insert('stock_balances', {
      'id': 'cat6-balance', 'warehouse_id': 'cable-warehouse',
      'item_id': 'cat6-meter', 'quantity': 5, 'reserved_quantity': 1,
      'updated_at': now,
    });
    Future<String> add({required String number, required String kind, required double length}) =>
      infrastructure.createCable(
        cableNumber: number, connectionType: 'computer_to_outlet',
        endpointAType: 'device', endpointAId: 'computer-1', endpointAPort: 'NIC1',
        endpointBType: 'outlet_jack', endpointBId: location['jack']!,
        cableType: 'Cat6', lengthMeters: length, lengthKind: kind,
        usageType: 'lan', stockItemId: 'cat6-meter',
        stockWarehouseId: 'cable-warehouse',
        actorId: admin.id, username: admin.username,
      );
    await expectLater(add(number: 'CAB-EST-01', kind: 'estimated', length: 2),
      throwsArgumentError);
    await expectLater(add(number: 'CAB-NO-STOCK-01', kind: 'actual', length: 10),
      throwsA(isA<StateError>()));
    expect((await db.query('stock_balances', where: 'id = ?', whereArgs: ['cat6-balance'])).single['quantity'], 5);
    expect(await infrastructure.cables(actorId: admin.id, username: admin.username), isEmpty);
    expect(await db.query('stock_movements'), isEmpty);
  });

  test('creates rack, patch panel ports and ordered route segments through patch panel', () async {
    final db = await database.database;
    final rackId = await infrastructure.createRack(code: 'RACK-01', name: 'Main rack',
      rackUnits: 42, actorId: admin.id, username: admin.username);
    final panelId = await infrastructure.createPatchPanel(code: 'PP-01', name: 'Floor patch panel',
      rackId: rackId, rackUnit: 12, portsCount: 24, actorId: admin.id, username: admin.username);
    final ports = await infrastructure.patchPanelPorts(panelId: panelId, actorId: admin.id, username: admin.username);
    expect(ports, hasLength(24));
    final routeId = await infrastructure.createCableRoute(code: 'ROUTE-01', name: 'Room 205 to rack',
      actorId: admin.id, username: admin.username);
    final deviceId = (await infrastructure.devices(actorId: admin.id, username: admin.username)).first['id'].toString();
    await infrastructure.addCableRouteSegment(routeId: routeId, sequenceNumber: 1,
      cableNumber: 'SEG-01', fromType: 'device', fromId: deviceId, fromPort: 'NIC1',
      toType: 'patch_panel_port', toId: ports.first['id'].toString(), toPort: 'rear',
      cableType: 'Cat6', lengthMeters: 18, lengthKind: 'actual',
      actorId: admin.id, username: admin.username);
    final rows = await infrastructure.cableRoutes(actorId: admin.id, username: admin.username);
    expect(rows.single['segment_count'], 1);
    expect(rows.single['actual_meters'], 18);
    expect(await infrastructure.cableRouteSegments(routeId: routeId, actorId: admin.id, username: admin.username), hasLength(1));
    expect((await db.query('network_patch_panels')).single['rack_id'], rackId);
    final lengthSummary = await infrastructure.cableLengthSummary(actorId: admin.id, username: admin.username);
    expect(lengthSummary, hasLength(1));
    expect(lengthSummary.single['total_meters'], 18);
  });

  test('rejects nonexistent patch panel endpoints and duplicate physical port usage', () async {
    final routeId = await infrastructure.createCableRoute(code: 'ROUTE-02', name: 'Test route',
      actorId: admin.id, username: admin.username);
    final deviceId = (await infrastructure.devices(actorId: admin.id, username: admin.username)).first['id'].toString();
    await expectLater(infrastructure.addCableRouteSegment(routeId: routeId, sequenceNumber: 1,
      cableNumber: 'SEG-BAD', fromType: 'device', fromId: deviceId,
      toType: 'patch_panel_port', toId: 'missing-port', cableType: 'Cat6',
      lengthMeters: 5, lengthKind: 'estimated', actorId: admin.id, username: admin.username),
      throwsA(isA<StateError>()));
  });


  test('summarizes installed, spare, faulty and disconnected route segments separately', () async {
    final rackId = await infrastructure.createRack(code: 'RACK-STATUS', name: 'Status rack',
      actorId: admin.id, username: admin.username);
    final panelId = await infrastructure.createPatchPanel(code: 'PP-STATUS', name: 'Status panel',
      rackId: rackId, portsCount: 8, actorId: admin.id, username: admin.username);
    final ports = await infrastructure.patchPanelPorts(panelId: panelId,
      actorId: admin.id, username: admin.username);
    final routeId = await infrastructure.createCableRoute(code: 'ROUTE-STATUS', name: 'Status route',
      actorId: admin.id, username: admin.username);
    const statuses = ['installed', 'spare', 'faulty', 'disconnected'];
    for (var i = 0; i < statuses.length; i++) {
      await infrastructure.addCableRouteSegment(
        routeId: routeId, sequenceNumber: i + 1, cableNumber: 'STATUS-SEG-${i + 1}',
        fromType: 'patch_panel_port', fromId: ports[i * 2]['id'].toString(), fromPort: 'front',
        toType: 'patch_panel_port', toId: ports[i * 2 + 1]['id'].toString(), toPort: 'rear',
        cableType: 'Cat6', lengthMeters: 10 + i.toDouble(), lengthKind: 'actual',
        status: statuses[i], actorId: admin.id, username: admin.username,
      );
    }
    final summary = (await infrastructure.cableRoutes(actorId: admin.id, username: admin.username)).single;
    expect(summary['segment_count'], 4);
    final emptyRouteId = await infrastructure.createCableRoute(code: 'ROUTE-EMPTY', name: 'Empty route',
      actorId: admin.id, username: admin.username);
    final emptySummary = (await infrastructure.cableRoutes(actorId: admin.id, username: admin.username))
        .singleWhere((route) => route['id'] == emptyRouteId);
    expect(emptySummary['segment_count'], 0);
    expect(emptySummary['active_segment_count'], 0);
    expect(emptySummary['spare_segment_count'], 0);
    expect(emptySummary['faulty_segment_count'], 0);
    expect(emptySummary['disconnected_segment_count'], 0);
    expect(emptySummary['removed_segment_count'], 0);
    expect(emptySummary['actual_meters'], 0);

    expect(summary['active_segment_count'], 1);
    expect(summary['spare_segment_count'], 1);
    expect(summary['faulty_segment_count'], 1);
    expect(summary['disconnected_segment_count'], 1);
    expect(summary['actual_meters'], 46);
  });

  test('issues exact measured stock length for an individual route segment atomically', () async {
    final location = await createLocation();
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('warehouses', {'id':'route-stock-wh','code':'WH-ROUTE','name':'Route stock',
      'warehouse_type':'main','is_active':1,'data_json':'{}','created_at':now,'updated_at':now});
    await db.insert('stock_items', {'id':'route-cat6','item_code':'ROUTE-CAT6','name':'Cat6 cable',
      'category':'كابلات شبكات','unit':'متر','track_serial':0,'minimum_quantity':0,
      'compatibility_json':'[]','data_json':'{}','is_active':1,'created_at':now,'updated_at':now});
    await db.insert('stock_balances', {'id':'route-cat6-balance','warehouse_id':'route-stock-wh',
      'item_id':'route-cat6','quantity':100,'reserved_quantity':15,'updated_at':now});
    final routeId = await infrastructure.createCableRoute(code:'ROUTE-STOCK-01',name:'Stock-linked route',
      actorId:admin.id,username:admin.username);
    final segmentId = await infrastructure.addCableRouteSegment(routeId:routeId,sequenceNumber:1,
      cableNumber:'ROUTE-CAB-STOCK-01',fromType:'device',fromId:'computer-1',fromPort:'NIC3',
      toType:'outlet_jack',toId:location['jack']!,cableType:'Cat6',lengthMeters:12.5,lengthKind:'actual',
      stockItemId:'route-cat6',stockWarehouseId:'route-stock-wh',
      actorId:admin.id,username:admin.username);
    final balance = (await db.query('stock_balances',where:'id=?',whereArgs:['route-cat6-balance'])).single;
    expect(balance['quantity'],87.5);
    expect(balance['reserved_quantity'],15);
    final movement = (await db.query('stock_movements',where:'reference_number=?',
      whereArgs:['ROUTE-CAB-STOCK-01'])).single;
    expect(movement['quantity'],12.5);
    expect(movement['movement_type'],'issue');
    final details = jsonDecode(movement['data_json'] as String) as Map<String,dynamic>;
    expect(details['route_id'],routeId);
    expect(details['segment_id'],segmentId);
    final segment = (await infrastructure.cableRouteSegments(routeId:routeId,
      actorId:admin.id,username:admin.username)).single;
    expect(segment['stock_item_id'],'route-cat6');
    expect(segment['stock_movement_number'],movement['movement_number']);
    final route = (await infrastructure.cableRoutes(actorId:admin.id,username:admin.username)).singleWhere((row)=>row['id']==routeId);
    expect(route['issued_meters'],12.5);
    expect(route['issued_segment_count'],1);
  });

  test('removes a route segment, records recovered cable receipt, and prevents duplicate recovery', () async {
    final location = await createLocation();
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('warehouses', {'id':'route-remove-wh','code':'WH-REMOVE','name':'Recovered cable','warehouse_type':'main','is_active':1,'data_json':'{}','created_at':now,'updated_at':now});
    await db.insert('stock_items', {'id':'route-remove-cat6','item_code':'REMOVE-CAT6','name':'Cat6 cable','category':'كابلات شبكات','unit':'متر','track_serial':0,'minimum_quantity':0,'compatibility_json':'[]','data_json':'{}','is_active':1,'created_at':now,'updated_at':now});
    await db.insert('stock_balances', {'id':'route-remove-balance','warehouse_id':'route-remove-wh','item_id':'route-remove-cat6','quantity':100,'reserved_quantity':0,'updated_at':now});
    final routeId = await infrastructure.createCableRoute(code:'ROUTE-REMOVE-01',name:'Removal route',actorId:admin.id,username:admin.username);
    final segmentId = await infrastructure.addCableRouteSegment(routeId:routeId,sequenceNumber:1,cableNumber:'ROUTE-CAB-REMOVE-01',fromType:'device',fromId:'computer-1',fromPort:'NIC-REMOVE',toType:'outlet_jack',toId:location['jack']!,cableType:'Cat6',lengthMeters:12.5,lengthKind:'actual',stockItemId:'route-remove-cat6',stockWarehouseId:'route-remove-wh',actorId:admin.id,username:admin.username);
    await infrastructure.removeCableRouteSegment(segmentId:segmentId,reason:'إعادة تمديد المكتب',recoveredLengthMeters:7.5,recoveredStockItemId:'route-remove-cat6',recoveryWarehouseId:'route-remove-wh',actorId:admin.id,username:admin.username);
    final segment = (await infrastructure.cableRouteSegments(routeId:routeId,actorId:admin.id,username:admin.username)).single;
    expect(segment['status'],'removed');
    final balance = (await db.query('stock_balances',where:'id=?',whereArgs:['route-remove-balance'])).single;
    expect(balance['quantity'],95.0);
    final receipts = await db.query('stock_movements',where:"reference_number=? AND movement_type='receipt'",whereArgs:['ROUTE-CAB-REMOVE-01']);
    expect(receipts.length,1);
    expect(receipts.single['quantity'],7.5);
    final history = await db.query('network_cable_route_segment_history',where:'segment_id=?',whereArgs:[segmentId]);
    expect(history.length,1);
    expect(history.single['stock_movement_number'],receipts.single['movement_number']);
    final visibleHistory = await infrastructure.cableRouteSegmentHistory(segmentId:segmentId,actorId:admin.id,username:admin.username);
    expect(visibleHistory,hasLength(1));
    expect(visibleHistory.single['reason'],'إعادة تمديد المكتب');
    expect(visibleHistory.single['stock_movement_number'],receipts.single['movement_number']);
    final routeSummary = (await infrastructure.cableRoutes(actorId:admin.id,username:admin.username)).single;
    expect(routeSummary['active_segment_count'],0);
    expect(routeSummary['removed_segment_count'],1);
    expect(routeSummary['actual_meters'],0);
    expect(routeSummary['removed_meters'],12.5);
    await expectLater(infrastructure.removeCableRouteSegment(segmentId:segmentId,reason:'محاولة استرجاع مكرر',recoveredLengthMeters:7.5,recoveredStockItemId:'route-remove-cat6',recoveryWarehouseId:'route-remove-wh',actorId:admin.id,username:admin.username),throwsA(isA<StateError>()));
    expect((await db.query('stock_movements',where:"reference_number=? AND movement_type='receipt'",whereArgs:['ROUTE-CAB-REMOVE-01'])).length,1);
  });

  test('rolls back route segment and stock issue when cable stock is insufficient', () async {
    final location = await createLocation();
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('warehouses', {'id':'route-empty-wh','code':'WH-EMPTY','name':'Empty stock',
      'warehouse_type':'main','is_active':1,'data_json':'{}','created_at':now,'updated_at':now});
    await db.insert('stock_items', {'id':'route-empty-cat6','item_code':'EMPTY-CAT6','name':'Cat6 cable',
      'category':'كابلات شبكات','unit':'متر','track_serial':0,'minimum_quantity':0,
      'compatibility_json':'[]','data_json':'{}','is_active':1,'created_at':now,'updated_at':now});
    await db.insert('stock_balances', {'id':'route-empty-balance','warehouse_id':'route-empty-wh',
      'item_id':'route-empty-cat6','quantity':4,'reserved_quantity':1,'updated_at':now});
    final routeId = await infrastructure.createCableRoute(code:'ROUTE-STOCK-02',name:'Insufficient stock route',
      actorId:admin.id,username:admin.username);
    await expectLater(infrastructure.addCableRouteSegment(routeId:routeId,sequenceNumber:1,
      cableNumber:'ROUTE-CAB-STOCK-02',fromType:'device',fromId:'computer-1',fromPort:'NIC4',
      toType:'outlet_jack',toId:location['jack']!,cableType:'Cat6',lengthMeters:5,lengthKind:'actual',
      stockItemId:'route-empty-cat6',stockWarehouseId:'route-empty-wh',
      actorId:admin.id,username:admin.username),throwsA(isA<StateError>()));
    expect((await db.query('network_cable_route_segments',where:'route_id=?',whereArgs:[routeId])),isEmpty);
    expect((await db.query('stock_balances',where:'id=?',whereArgs:['route-empty-balance'])).single['quantity'],4);
    expect((await db.query('stock_movements',where:'reference_number=?',whereArgs:['ROUTE-CAB-STOCK-02'])),isEmpty);
  });

  test('treats patch panel front and rear as separate sides but prevents reusing a device port', () async {
    final rackId = await infrastructure.createRack(code: 'RACK-SIDES', name: 'Side test rack',
      actorId: admin.id, username: admin.username);
    final panelId = await infrastructure.createPatchPanel(code: 'PP-SIDES', name: 'Side test panel',
      rackId: rackId, portsCount: 2, actorId: admin.id, username: admin.username);
    final ports = await infrastructure.patchPanelPorts(panelId: panelId, actorId: admin.id, username: admin.username);
    final routeId = await infrastructure.createCableRoute(code: 'ROUTE-SIDES', name: 'Front and rear test',
      actorId: admin.id, username: admin.username);
    final deviceId = (await infrastructure.devices(actorId: admin.id, username: admin.username)).first['id'].toString();
    await infrastructure.addCableRouteSegment(routeId: routeId, sequenceNumber: 1,
      cableNumber: 'SEG-SIDE-01', fromType: 'device', fromId: deviceId, fromPort: 'NIC1',
      toType: 'patch_panel_port', toId: ports[0]['id'].toString(), toPort: 'rear',
      cableType: 'Cat6', lengthMeters: 20, lengthKind: 'actual',
      actorId: admin.id, username: admin.username);
    await infrastructure.addCableRouteSegment(routeId: routeId, sequenceNumber: 2,
      cableNumber: 'SEG-SIDE-02', fromType: 'patch_panel_port', fromId: ports[0]['id'].toString(), fromPort: 'front',
      toType: 'device', toId: deviceId, toPort: 'NIC2',
      cableType: 'Cat6 patch cord', lengthMeters: 2, lengthKind: 'actual',
      actorId: admin.id, username: admin.username);
    await expectLater(infrastructure.addCableRouteSegment(routeId: routeId, sequenceNumber: 3,
      cableNumber: 'SEG-SIDE-03', fromType: 'device', fromId: deviceId, fromPort: 'NIC1',
      toType: 'patch_panel_port', toId: ports[1]['id'].toString(), toPort: 'rear',
      cableType: 'Cat6', lengthMeters: 10, lengthKind: 'estimated',
      actorId: admin.id, username: admin.username), throwsA(isA<StateError>()));
    final segments = await infrastructure.cableRouteSegments(routeId: routeId,
      actorId: admin.id, username: admin.username);
    expect(segments, hasLength(2));
    expect(segments.first['to_label'], contains('خلفي'));
    expect(segments.last['from_label'], contains('أمامي'));
  });

  test('rejects cable records with incompatible endpoints and non-positive lengths', () async {
    final location = await createLocation();
    await expectLater(
      infrastructure.createCable(
        cableNumber: 'CAB-0301',
        connectionType: 'outlet_to_switch',
        endpointAType: 'device', endpointAId: 'computer-1', endpointAPort: 'NIC1',
        endpointBType: 'switch_port', endpointBId: 'switch-1-port-1',
        cableType: 'Cat6', lengthMeters: 5, lengthKind: 'actual',
        usageType: 'lan', actorId: admin.id, username: admin.username,
      ),
      throwsArgumentError,
    );
    await expectLater(
      infrastructure.createCable(
        cableNumber: 'CAB-0302',
        connectionType: 'computer_to_outlet',
        endpointAType: 'device', endpointAId: 'computer-1', endpointAPort: 'NIC1',
        endpointBType: 'outlet_jack', endpointBId: location['jack']!,
        cableType: 'Cat6', lengthMeters: 0, lengthKind: 'actual',
        usageType: 'lan', actorId: admin.id, username: admin.username,
      ),
      throwsArgumentError,
    );
  });

  test('viewers can read but cannot add network locations', () async {
    final viewer = await LocalAuthService(database: database).createUser(
      username: 'infra.viewer',
      displayName: 'Read Only',
      password: 'Viewer-Password-123',
      role: 'viewer',
      actingAdministratorId: admin.id,
    );
    expect(await infrastructure.outlets(actorId: viewer.id, username: viewer.username), isEmpty);
    await expectLater(
      infrastructure.createBuilding(
        code: 'BLD-B', name: 'Restricted building',
        actorId: viewer.id, username: viewer.username,
      ),
      throwsA(isA<StateError>()),
    );
  });
}
