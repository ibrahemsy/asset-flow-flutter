import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/screens/local_workspace_screen.dart';

void main() {
  group('asset type metadata templates', () {
    test('provides dedicated fields for common equipment types', () {
      expect(assetFieldsForType('حاسوب'), containsAll(['processor', 'ram', 'storage_capacity']));
      expect(assetFieldsForType('حاسوب محمول'), containsAll(['processor', 'ram', 'storage_capacity']));
      expect(assetFieldsForType('شاشة حاسوب'), containsAll(['monitor_size', 'monitor_resolution']));
      expect(assetFieldsForType('Projector'), containsAll(['projector_technology', 'projector_brightness']));
      expect(assetFieldsForType('نقطة وصول لاسلكية'), containsAll(['router_wireless', 'ip_address']));
      expect(assetFieldsForType('شاشة'), containsAll(['monitor_size', 'monitor_resolution']));
      expect(assetFieldsForType('طابعة'), containsAll(['printer_type', 'printer_ink_system']));
      expect(assetFieldsForType('سويتش'), containsAll(['switch_ports', 'switch_vlan']));
      expect(assetFieldsForType('UPS'), containsAll(['ups_capacity', 'ups_battery_count']));
      expect(assetFieldsForType('جهاز علمي / قياس'), containsAll(['measurement_accuracy', 'calibration_due']));
    });

    test('detail cards show only common and selected-type fields', () {
      final computer = visibleAssetMetadataKeysForType('حاسوب');
      expect(computer, containsAll(['asset_type', 'manufacturer', 'processor', 'ram']));
      expect(computer, isNot(contains('keyboard_manufacturer')));
      expect(computer, isNot(contains('mouse_model')));
      expect(computer, isNot(contains('accessories')));

      final other = visibleAssetMetadataKeysForType('جهاز آخر');
      expect(other, contains('asset_type_other'));
    });

    test('numeric metadata fields are identified for numeric keyboards and validation', () {
      expect(isNumericAssetMetadataField('cpu_cores'), isTrue);
      expect(isNumericAssetMetadataField('switch_ports'), isTrue);
      expect(isNumericAssetMetadataField('manufacturer'), isFalse);
    });

    test('unknown types do not expose unrelated technical fields', () {
      expect(assetFieldsForType('أثاث'), isEmpty);
      expect(assetFieldsForType('نوع غير معروف'), isEmpty);
    });

    test('switching an asset type removes incompatible old type metadata', () {
      final migrated = metadataCompatibleWithAssetType({
        'asset_type': 'جهاز آخر',
        'asset_type_other': 'جهاز قديم',
        'manufacturer': 'Vendor',
        'processor': 'CPU',
        'ram': '16 GB',
        'printer_type': 'Laser',
        'printer_ink_system': 'Toner',
        'legacy_custom_value': 'keep',
      }, 'طابعة');

      expect(migrated['asset_type'], 'طابعة');
      expect(migrated['manufacturer'], 'Vendor');
      expect(migrated['asset_type_other'], isNull);
      expect(migrated['printer_type'], 'Laser');
      expect(migrated['printer_ink_system'], 'Toner');
      expect(migrated, isNot(contains('processor')));
      expect(migrated, isNot(contains('ram')));
      expect(migrated['legacy_custom_value'], 'keep');
    });
  });
}
