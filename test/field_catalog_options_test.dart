import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/field_catalog_options.dart';

void main() {
  group('AssetFlowFieldOptions', () {
    test('provides expanded asset types without offering furniture', () {
      expect(AssetFlowFieldOptions.assetTypes, contains('حاسوب محمول'));
      expect(AssetFlowFieldOptions.assetTypes, contains('بطارية لابتوب'));
      expect(AssetFlowFieldOptions.assetTypes, contains('نقطة وصول لاسلكية'));
      expect(AssetFlowFieldOptions.assetTypes, isNot(contains('أثاث')));
    });

    test('provides broad manufacturer choices', () {
      expect(AssetFlowFieldOptions.manufacturers, containsAll(['Dell', 'HP', 'Lenovo', 'Cisco', 'Samsung']));
    });

    test('filters model suggestions by asset type', () {
      expect(AssetFlowFieldOptions.modelsForAssetType('حاسوب محمول'), contains('Dell Latitude'));
      expect(AssetFlowFieldOptions.modelsForAssetType('طابعة'), contains('HP LaserJet'));
      expect(AssetFlowFieldOptions.modelsForAssetType('سويتش'), contains('Cisco Catalyst'));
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
    });
  });
}
