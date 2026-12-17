import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/screens/local_workspace_screen.dart';

void main() {
  group('role-based workspace navigation', () {
    test('director sees audit, approvals, user administration and operator tools',
        () {
      final titles = localWorkspaceTabsForRole('director')
          .map((tab) => tab.title)
          .toList();

      expect(titles, containsAll([
        'سجل التدقيق',
        'طلبات الموافقة',
        'إدارة المستخدمين',
        'المكونات الداخلية للأصول',
        'المستودعات والمخزون',
      ]));
      expect(titles, hasLength(19));
    });

    test('technician sees operational tools but no director-only screens', () {
      final titles = localWorkspaceTabsForRole('technician')
          .map((tab) => tab.title)
          .toList();

      expect(titles, containsAll([
        'الأصول والأجهزة',
        'إدارة العهدة',
        'الصيانة',
        'المكونات الداخلية للأصول',
        'المستودعات والمخزون',
        'دليل الموظفين',
      ]));
      expect(titles, isNot(contains('سجل التدقيق')));
      expect(titles, isNot(contains('طلبات الموافقة')));
      expect(titles, isNot(contains('إدارة المستخدمين')));
      expect(titles, hasLength(16));
    });

    test('viewer sees shared read-only screens without privileged modules', () {
      final titles = localWorkspaceTabsForRole('viewer')
          .map((tab) => tab.title)
          .toList();

      expect(titles, containsAll([
        'الرئيسية',
        'الأصول والأجهزة',
        'العهد',
        'الحركات',
        'التقارير',
        'دليل الموظفين',
        'المساعدة',
      ]));
      expect(titles, isNot(contains('سجل التدقيق')));
      expect(titles, isNot(contains('طلبات الموافقة')));
      expect(titles, isNot(contains('إدارة المستخدمين')));
      expect(titles, isNot(contains('المكونات الداخلية للأصول')));
      expect(titles, isNot(contains('المستودعات والمخزون')));
      expect(titles, hasLength(14));
    });

    test('unknown role receives no privileged navigation entries', () {
      final titles = localWorkspaceTabsForRole('unknown')
          .map((tab) => tab.title)
          .toList();

      expect(titles, isNot(contains('إدارة المستخدمين')));
      expect(titles, isNot(contains('المكونات الداخلية للأصول')));
      expect(titles, isNot(contains('المستودعات والمخزون')));
      expect(titles, hasLength(14));
    });
  });
}
