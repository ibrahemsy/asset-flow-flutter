import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/local_custody_document_html.dart';

void main() {
  group('buildCustodyPrintableHtml', () {
    test('includes all custody metadata and device detail columns', () {
      final html = buildCustodyPrintableHtml(
        document: {
          'document_number': 'HND-2026-0001',
          'document_date': '2026-12-12',
          'employee_from': 'المخزن',
          'employee_to': 'أحمد',
          'issued_by': 'مدير النظام',
          'status': 'completed',
          'notes': 'تسليم كامل',
        },
        documentTypeLabel: 'تسليم عهدة',
        items: [
          {
            'device_name': 'حاسوب محمول',
            'asset_number': 'AST-001',
            'serial_number': 'SN-001',
            'barcode': 'BC-001',
            'action': 'handed_over',
            'condition': 'سليم',
            'accessories': 'شاحن وحقيبة',
            'notes': 'جهاز جديد',
          },
        ],
      );

      expect(html, contains('HND-2026-0001'));
      expect(html, contains('أحمد'));
      expect(html, contains('BC-001'));
      expect(html, contains('شاحن وحقيبة'));
      expect(html, contains('جهاز جديد'));
      expect(html, contains('توقيع المسلم'));
      expect(html, contains('توقيع المستلم'));
      expect(html, contains('توقيع المسؤول المنفذ'));
      expect(html, contains('حفظ PDF'));
    });

    test('prints registered accessories with identifiers and movement history', () {
      final html = buildCustodyPrintableHtml(
        document: {'document_number':'REP-2026-0002','notes':'استبدال جهاز وملحقاته'},
        documentTypeLabel: 'استبدال عهدة',
        items: const [],
        accessories: [
          {
            'accessory_name':'فأرة لاسلكية',
            'accessory_number':'ACC-001',
            'category':'ملحقات حاسوب',
            'manufacturer':'Example',
            'model':'M-1',
            'serial_number':'ACC-SN-1',
            'movement_type':'custody_replacement',
            'reason':'نقل الملحق مع الجهاز البديل',
          },
        ],
      );
      expect(html, contains('الملحقات المسجلة تفصيلياً'));
      expect(html, contains('فأرة لاسلكية'));
      expect(html, contains('ACC-001'));
      expect(html, contains('ACC-SN-1'));
      expect(html, contains('custody_replacement'));
      expect(html, contains('نقل الملحق مع الجهاز البديل'));
      expect(html, contains('توقيع المسلم'));
      expect(html, contains('توقيع المستلم'));
      expect(html, contains('توقيع المسؤول المنفذ'));
    });

    test('escapes user-controlled content to prevent HTML injection', () {
      final html = buildCustodyPrintableHtml(
        document: {
          'document_number': '<script>alert(1)</script>',
          'notes': '<img src=x onerror=alert(1)>',
        },
        documentTypeLabel: 'تسليم',
        items: [
          {'device_name': '<b>Injected</b>', 'accessories': 'A & B'},
        ],
      );

      expect(html, isNot(contains('<script>alert(1)</script>')));
      expect(html, isNot(contains('<img src=x onerror=alert(1)>')));
      expect(html, contains('&lt;script&gt;'));
      expect(html, contains('&lt;b&gt;Injected&lt;&#47;b&gt;'));
      expect(html, contains('A &amp; B'));
    });

    test('renders an explicit empty-items row', () {
      final html = buildCustodyPrintableHtml(
        document: const {},
        documentTypeLabel: 'إرجاع',
        items: const [],
      );

      expect(html, contains('لا توجد أجهزة مرتبطة بهذا المحضر.'));
      expect(html, contains('colspan="8"'));
    });
  });
}
