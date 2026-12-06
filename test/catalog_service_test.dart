import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/catalog_service.dart';
import 'package:asset_flow_flutter/utils/catalog_value_normalizer.dart';

void main() {
  final catalog = CatalogService();

  setUp(() {
    catalog.itemNames
      ..clear()
      ..addAll(['حاسوب مكتبي', 'طابعة ليزر', 'مبدّل شبكة', 'ماسح ضوئي']);
  });

  test('suggests saved custody item names without case sensitivity', () {
    expect(catalog.suggestItemNames('طابعة'), ['طابعة ليزر']);
  });

  test('returns sorted suggestions when the query is empty', () {
    expect(catalog.suggestItemNames(''), [
      'حاسوب مكتبي',
      'طابعة ليزر',
      'ماسح ضوئي',
      'مبدّل شبكة',
    ]);
  });

  test('returns no suggestions for an unmatched item name', () {
    expect(catalog.suggestItemNames('خادم غير مسجل'), isEmpty);
  });

  group('Catalog value normalization', () {
    test('trims new values and preserves their original spelling', () {
      final values = <String>{'HP'};
      expect(addCatalogValueIfAbsent(values, '  Cisco  '), isTrue);
      expect(values, {'HP', 'Cisco'});
    });

    test('rejects case-insensitive duplicates without replacing the first spelling', () {
      final values = <String>{'LaserJet Pro M404'};
      expect(addCatalogValueIfAbsent(values, '  laserjet pro m404 '), isFalse);
      expect(values, {'LaserJet Pro M404'});
    });

    test('ignores empty and whitespace-only catalog values', () {
      final values = <String>{'Dell'};
      expect(addCatalogValueIfAbsent(values, ''), isFalse);
      expect(addCatalogValueIfAbsent(values, '   '), isFalse);
      expect(values, {'Dell'});
    });

    test('allows distinct values that only share a prefix', () {
      final values = <String>{'OptiPlex 7090'};
      expect(addCatalogValueIfAbsent(values, 'OptiPlex 7010'), isTrue);
      expect(values, {'OptiPlex 7090', 'OptiPlex 7010'});
    });
  });

}
