import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/field_hints.dart';

void main() {
  group('assetFlowFieldHint', () {
    test('returns concrete examples for common asset fields', () {
      expect(assetFlowFieldHint('اسم الأصل'), contains('مثال:'));
      expect(assetFlowFieldHint('رقم موديل القطعة'), contains('طراز القطعة'));
      expect(assetFlowFieldHint('الرقم التسلسلي'), contains('إن توفر'));
    });

    test('explains network identifiers and ports', () {
      expect(assetFlowFieldHint('اسم الشبكة أو VLAN (اختياري)'), contains('VLAN 20'));
      expect(assetFlowFieldHint('رقم منفذ RJ45'), contains('01 أو 02'));
    });

    test('provides a useful fallback for dynamic labels', () {
      expect(assetFlowFieldHint('اسم الفني'), contains('اسم الفني'));
      expect(assetFlowFieldHint('   '), 'أدخل القيمة المطلوبة هنا');
    });

    test('normalizes whitespace before looking up a field hint', () {
      expect(
        assetFlowFieldHint('  رقم   موديل القطعة  '),
        assetFlowFieldHint('رقم موديل القطعة'),
      );
    });
  });
}
