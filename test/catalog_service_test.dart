import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/catalog_service.dart';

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
}
