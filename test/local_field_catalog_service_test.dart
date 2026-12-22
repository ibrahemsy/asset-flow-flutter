import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_database.dart';
import 'package:asset_flow_flutter/services/local_field_catalog_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temporaryDirectory;
  late LocalDatabase database;
  late LocalFieldCatalogService catalog;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp('asset_flow_field_catalog_');
    database = LocalDatabase.forTesting('${temporaryDirectory.path}/catalog.sqlite3');
    catalog = LocalFieldCatalogService(database: database);
  });

  tearDown(() async {
    await database.close();
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('stores user-entered values locally and returns them in later suggestions', () async {
    await catalog.remember('manufacturers', 'Example Devices');
    expect(await catalog.values('manufacturers'), ['Example Devices']);
  });

  test('deduplicates values case-insensitively and ignores empty input', () async {
    await catalog.rememberAll({
      'manufacturers': 'Dell',
      'models.asset.حاسوب محمول': 'Latitude 5440',
    });
    await catalog.rememberAll({
      'manufacturers': 'dell',
      'models.asset.حاسوب محمول': 'Latitude 5440',
    });
    await catalog.remember('models.asset.حاسوب محمول', '  ');

    expect(await catalog.values('manufacturers'), ['Dell']);
    expect(await catalog.values('models.asset.حاسوب محمول'), ['Latitude 5440']);
  });

  test('keeps custom model and part-number catalogs separate by component type', () async {
    await catalog.rememberAll({
      'models.component.RAM': 'Kingston KVR32',
      'part_numbers.component.RAM': 'KVR32N22S8/16',
      'models.component.SSD': 'Samsung 990 PRO',
      'part_numbers.component.SSD': 'MZ-V9P1T0',
    });

    expect(await catalog.values('models.component.RAM'), ['Kingston KVR32']);
    expect(await catalog.values('part_numbers.component.RAM'), ['KVR32N22S8/16']);
    expect(await catalog.values('models.component.SSD'), ['Samsung 990 PRO']);
    expect(await catalog.values('part_numbers.component.SSD'), ['MZ-V9P1T0']);
  });
}
