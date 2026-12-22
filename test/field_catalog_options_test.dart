import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/field_catalog_options.dart';

void main() {
  group('AssetFlowFieldOptions', () {
    test('provides expanded asset types without offering furniture', () {
      expect(AssetFlowFieldOptions.assetTypes, contains('حاسوب محمول'));
      expect(AssetFlowFieldOptions.assetTypes, contains('بطارية لابتوب'));
      expect(AssetFlowFieldOptions.assetTypes, contains('نقطة وصول لاسلكية'));
      expect(AssetFlowFieldOptions.assetTypes, isNot(contains('أثاث')));
      expect(AssetFlowFieldOptions.componentTypes, contains('BIOS/UEFI'));
    });

    test('provides broad manufacturer choices', () {
      expect(AssetFlowFieldOptions.manufacturers, containsAll(['Dell', 'HP', 'Lenovo', 'Cisco', 'Samsung', 'Fluke', 'Dahua']));
    });

    test('filters model suggestions by asset type', () {
      expect(AssetFlowFieldOptions.modelsForAssetType('حاسوب محمول'), contains('Dell Latitude'));
      expect(AssetFlowFieldOptions.modelsForAssetType('طابعة'), contains('HP LaserJet'));
      expect(AssetFlowFieldOptions.modelsForAssetType('سويتش'), contains('Cisco Catalyst 9300'));
      expect(AssetFlowFieldOptions.modelsForAssetType('راوتر'), contains('MikroTik CCR2004'));
      expect(AssetFlowFieldOptions.modelsForAssetType('نقطة وصول لاسلكية'), contains('Ubiquiti UniFi U6-Pro'));
      expect(AssetFlowFieldOptions.modelsForAssetType('مودم'), contains('Huawei EchoLife HG8245'));
      expect(AssetFlowFieldOptions.modelsForAssetType('NAS'), contains('Synology DiskStation DS923+'));
      expect(AssetFlowFieldOptions.modelsForAssetType('جدار ناري Firewall'), contains('Fortinet FortiGate 60F'));
      expect(AssetFlowFieldOptions.modelsForAssetType('سويتش'), isNot(contains('Fortinet FortiGate 60F')));
      expect(AssetFlowFieldOptions.modelsForAssetType('راوتر'), isNot(contains('Fortinet FortiGate 40F')));
      expect(AssetFlowFieldOptions.modelsForAssetType('جدار ناري Firewall'), contains('Fortinet FortiGate 60F'));
      expect(AssetFlowFieldOptions.modelsForAssetType('خزانة اتصالات Rack'), contains('APC NetShelter SX 42U'));
    });

    test('filters device and component models by the selected manufacturer', () {
      final dellModels = AssetFlowFieldOptions.modelsForAssetType(
        'حاسوب محمول',
        manufacturer: 'Dell',
      );
      expect(dellModels, contains('Dell Latitude 5440'));
      expect(dellModels, isNot(contains('HP ProBook 450 G10')));

      final kingstonMemory = AssetFlowFieldOptions.suggestionsForField(
        'component_model',
        componentType: 'RAM',
        manufacturer: 'Kingston',
      );
      expect(kingstonMemory, contains('Kingston Fury DDR5'));
      expect(kingstonMemory, isNot(contains('Corsair Vengeance DDR5')));

      expect(
        AssetFlowFieldOptions.catalogKeyForField(
          'model',
          assetType: 'حاسوب محمول',
          manufacturer: 'Dell',
        ),
        'models.asset.حاسوب محمول.Dell',
      );
    });

    test('filters component models by component type', () {
      expect(
        AssetFlowFieldOptions.suggestionsForField('component_model', componentType: 'RAM'),
        contains('Kingston Fury DDR5'),
      );
      expect(
        AssetFlowFieldOptions.suggestionsForField('component_model', componentType: 'CPU'),
        contains('Intel Core i7'),
      );
    });

    test('exposes additional inventory and network types', () {
      expect(AssetFlowFieldOptions.inventoryCategories, contains('معدات شبكات'));
      expect(AssetFlowFieldOptions.units, contains('متر'));
      expect(AssetFlowFieldOptions.cableTypes, containsAll(['Cat6', 'Single-Mode Fiber OS2']));
      expect(AssetFlowFieldOptions.networkTypes, contains('شبكة ضيوف'));
      expect(AssetFlowFieldOptions.networkUsageTypes, contains('أجهزة إنترنت الأشياء IoT'));
      expect(AssetFlowFieldOptions.suggestionsForField('rack_type'), contains('Wall Mount'));
      expect(AssetFlowFieldOptions.suggestionsForField('patch_panel_category'), contains('Cat6A'));
    });

    test('uses separate locally persisted catalog keys by model family', () {
      expect(
        AssetFlowFieldOptions.catalogKeyForField('model', assetType: 'حاسوب محمول'),
        'models.asset.حاسوب محمول',
      );
      expect(
        AssetFlowFieldOptions.catalogKeyForField('component_model', componentType: 'RAM'),
        'models.component.RAM',
      );
      expect(AssetFlowFieldOptions.catalogKeyForField('manufacturer'), 'manufacturers');
      expect(
        AssetFlowFieldOptions.catalogKeyForField('part_number', componentType: 'RAM'),
        'part_numbers.component.RAM',
      );
      expect(
        AssetFlowFieldOptions.catalogKeyForField('network_usage_type'),
        'network_usage_types',
      );
    });
  });
}
