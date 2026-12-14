import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:asset_flow_flutter/services/device_inventory_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';

void main() {
  late Directory temp;
  late LocalDatabase database;
  late DeviceInventoryService inventory;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('asset_flow_inventory_test_');
    database = LocalDatabase.forTesting('${temp.path}/inventory.sqlite3');
    inventory = DeviceInventoryService(database: database);
    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('devices', {
      'id': 'device-1', 'name': 'حاسوب اختبار', 'asset_number': 'INV-001',
      'barcode': null, 'serial_number': null, 'category': 'حاسوب',
      'status': 'متاح', 'location': 'المكتب', 'assigned_employee': null,
      'data_json': '{}', 'created_at': now, 'updated_at': now,
    });
  });

  tearDown(() async {
    await database.close();
    await temp.delete(recursive: true);
  });

  test('stores installed software metadata against the selected device', () async {
    final count = await inventory.saveSoftware(deviceId: 'device-1', items: [
      {'name': 'LibreOffice', 'publisher': 'The Document Foundation',
       'version': '25.2', 'install_date': '20261201',
       'install_location': r'C:\Program Files\LibreOffice',
       'purpose': 'إنتاجية ومكتبية'},
    ]);
    expect(count, 1);
    final rows = await inventory.softwareFor('device-1');
    expect(rows, hasLength(1));
    expect(rows.single['name'], 'LibreOffice');
    expect(rows.single['purpose'], 'إنتاجية ومكتبية');
  });

  test('indexes file metadata only within a chosen directory', () async {
    final root = Directory('${temp.path}/documents');
    await root.create();
    final sample = File('${root.path}/report.txt');
    await sample.writeAsString('private document contents');
    final count = await inventory.scanFolder(
      deviceId: 'device-1',
      rootPath: root.path,
    );
    expect(count, 1);
    final rows = await inventory.filesFor('device-1');
    expect(rows, hasLength(1));
    expect(rows.single['file_name'], 'report.txt');
    expect(rows.single['size_bytes'], greaterThan(0));
    expect(rows.single['full_path'], sample.path);
    // The database stores metadata and never stores the file body.
    expect(rows.single.containsKey('contents'), isFalse);
  });

  test('file search filters by name and extension', () async {
    final root = Directory('${temp.path}/search');
    await root.create();
    await File('${root.path}/report.pdf').writeAsBytes([1, 2, 3]);
    await File('${root.path}/photo.jpg').writeAsBytes([4, 5, 6]);
    await inventory.scanFolder(deviceId: 'device-1', rootPath: root.path);
    expect(await inventory.filesFor('device-1', query: 'pdf'), hasLength(1));
    expect(await inventory.filesFor('device-1', query: 'photo'), hasLength(1));
  });
}
