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

  test('software detection requires a product name, not only its publisher', () {
    expect(DeviceInventoryService.matchesInstalledProgram('Microsoft Word', 'Microsoft'), isFalse);
    expect(DeviceInventoryService.matchesInstalledProgram('Microsoft Word', 'Microsoft Word 2021'), isTrue);
    expect(DeviceInventoryService.matchesInstalledProgram('Visual Studio', 'Microsoft Visual Studio Code'), isFalse);
    expect(DeviceInventoryService.matchesInstalledProgram('Visual Studio Code', 'Microsoft Visual Studio Code'), isTrue);
    expect(DeviceInventoryService.matchesInstalledProgram('Microsoft Word', '  Microsoft   Word 2021  '), isTrue);
    expect(DeviceInventoryService.matchesInstalledProgram('Microsoft Excel', 'Microsoft\tExcel 365'), isTrue);
  });

  test('catalog includes common office programs', () {
    expect(DeviceInventoryService.knownPrograms, contains('Microsoft Word'));
    expect(DeviceInventoryService.knownPrograms, contains('Microsoft Excel'));
  });

  test('stores software metadata and linked documents locally', () async {
    await inventory.saveSoftware(deviceId: 'device-1', items: [
      {'name': 'Microsoft Word', 'installed': true, 'purpose': 'إنتاجية ومكتبية'},
      {'name': 'Microsoft Excel', 'installed': false, 'purpose': 'إنتاجية ومكتبية'},
    ]);
    final programs = await inventory.softwareFor('device-1');
    expect(programs, hasLength(2));
    expect(programs.singleWhere((p) => p['name'] == 'Microsoft Word')['installed'], 1);

    await inventory.saveDocument(
      deviceId: 'device-1',
      softwareName: 'Microsoft Word',
      documentName: 'قالب المراسلات الرسمي.docx',
      filePath: r'C:\Office\Templates\letter.docx',
      description: 'القالب المعتمد للمراسلات.',
      isPrimary: true,
    );
    await inventory.saveDocument(
      deviceId: 'device-1',
      softwareName: 'Microsoft Word',
      documentName: 'نسخة سابقة.docx',
      filePath: r'C:\Archive\letter-old.docx',
      isPrimary: false,
    );
    await inventory.saveDocument(
      deviceId: 'device-1',
      softwareName: 'Microsoft Word',
      documentName: 'القالب المعتمد الجديد.docx',
      filePath: r'D:\Shared\letter-current.docx',
      isPrimary: true,
    );

    final documents = await inventory.documentsFor('device-1', 'Microsoft Word');
    expect(documents, hasLength(3));
    expect(documents.where((d) => d['is_primary'] == 1), hasLength(1));
    expect(documents.first['document_name'], 'القالب المعتمد الجديد.docx');
    expect(documents.first['file_path'], r'D:\Shared\letter-current.docx');
  });

  test('keeps exactly one primary document and promotes an alternative after deletion', () async {
    await inventory.saveDocument(
      deviceId: 'device-1',
      softwareName: 'Microsoft Excel',
      documentName: 'النسخة الأولى.xlsx',
      filePath: r'C:\Docs\first.xlsx',
      isPrimary: false,
    );
    var documents = await inventory.documentsFor('device-1', 'Microsoft Excel');
    expect(documents.single['is_primary'], 1);

    await inventory.saveDocument(
      deviceId: 'device-1',
      softwareName: 'Microsoft Excel',
      documentName: 'نسخة بديلة.xlsx',
      filePath: r'C:\Docs\alternative.xlsx',
      isPrimary: false,
    );
    documents = await inventory.documentsFor('device-1', 'Microsoft Excel');
    expect(documents.where((d) => d['is_primary'] == 1), hasLength(1));

    await inventory.deleteDocument(documents.first['id'].toString());
    documents = await inventory.documentsFor('device-1', 'Microsoft Excel');
    expect(documents, hasLength(1));
    expect(documents.single['is_primary'], 1);
    expect(documents.single['document_name'], 'نسخة بديلة.xlsx');
  });


  test('rejects the same document path even with Windows case and separator differences', () async {
    await inventory.saveDocument(
      deviceId: 'device-1',
      softwareName: 'Microsoft Word',
      documentName: 'دليل المستخدم.pdf',
      filePath: r'C:\Office\Docs\Guide.pdf',
      isPrimary: true,
    );

    await expectLater(
      inventory.saveDocument(
        deviceId: 'device-1',
        softwareName: 'Microsoft Word',
        documentName: 'نسخة مكررة.pdf',
        filePath: 'c:/office/docs/guide.pdf',
        isPrimary: false,
      ),
      throwsA(isA<StateError>()),
    );

    final documents = await inventory.documentsFor('device-1', 'Microsoft Word');
    expect(documents, hasLength(1));
    expect(documents.single['document_name'], 'دليل المستخدم.pdf');
  });


  test('normalizes UNC network paths without losing the network prefix', () async {
    await inventory.saveDocument(
      deviceId: 'device-1',
      softwareName: 'Microsoft Word',
      documentName: 'دليل الشبكة.pdf',
      filePath: r'\\SERVER\Shared\Docs\Guide.pdf',
      isPrimary: true,
    );

    await expectLater(
      inventory.saveDocument(
        deviceId: 'device-1',
        softwareName: 'Microsoft Word',
        documentName: 'نسخة شبكة مكررة.pdf',
        filePath: '//server/shared/docs/guide.pdf',
        isPrimary: false,
      ),
      throwsA(isA<StateError>()),
    );

    final documents = await inventory.documentsFor('device-1', 'Microsoft Word');
    expect(documents, hasLength(1));
    expect(documents.single['document_name'], 'دليل الشبكة.pdf');
  });

  test('a duplicate attempt cannot replace the primary document', () async {
    await inventory.saveDocument(
      deviceId: 'device-1',
      softwareName: 'Microsoft Word',
      documentName: 'الدليل الأساسي.pdf',
      filePath: r'C:\\Office\\Docs\\Guide.pdf',
      isPrimary: true,
    );

    await expectLater(
      inventory.saveDocument(
        deviceId: 'device-1',
        softwareName: 'Microsoft Word',
        documentName: 'محاولة تكرار.pdf',
        filePath: 'c:/office/docs/guide.pdf',
        isPrimary: true,
      ),
      throwsA(isA<StateError>()),
    );

    final documents = await inventory.documentsFor('device-1', 'Microsoft Word');
    expect(documents, hasLength(1));
    expect(documents.single['document_name'], 'الدليل الأساسي.pdf');
    expect(documents.single['is_primary'], 1);
  });

  test('the same path may be registered for a different program', () async {
    const sharedPath = r'C:\\Office\\Docs\\Guide.pdf';
    await inventory.saveDocument(
      deviceId: 'device-1',
      softwareName: 'Microsoft Word',
      documentName: 'دليل Word.pdf',
      filePath: sharedPath,
      isPrimary: true,
    );
    await inventory.saveDocument(
      deviceId: 'device-1',
      softwareName: 'Microsoft Excel',
      documentName: 'دليل Excel.pdf',
      filePath: sharedPath,
      isPrimary: true,
    );

    expect(await inventory.documentsFor('device-1', 'Microsoft Word'), hasLength(1));
    expect(await inventory.documentsFor('device-1', 'Microsoft Excel'), hasLength(1));
  });

}
