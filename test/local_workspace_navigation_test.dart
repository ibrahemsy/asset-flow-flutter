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
        'إعدادات النظام',
      ]));
      expect(titles, contains('نقاط الشبكة والكابلات'));
      expect(titles, hasLength(21));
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
      expect(titles, isNot(contains('إعدادات النظام')));
      expect(titles, contains('نقاط الشبكة والكابلات'));
      expect(titles, hasLength(17));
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
      expect(titles, isNot(contains('إعدادات النظام')));
      expect(titles, hasLength(15));
    });

    test('unknown role receives no privileged navigation entries', () {
      final titles = localWorkspaceTabsForRole('unknown')
          .map((tab) => tab.title)
          .toList();

      expect(titles, isNot(contains('إدارة المستخدمين')));
      expect(titles, isNot(contains('المكونات الداخلية للأصول')));
      expect(titles, isNot(contains('المستودعات والمخزون')));
      expect(titles, hasLength(15));
    });
  });

  group('employee detail identity matching', () {
    test('same-name employees only see assets and custody movements linked by ID', () {
      const devices = <Map<String, Object?>>[
        {'id': 'device-1', 'assigned_employee': 'أحمد', 'assigned_employee_id': 'employee-1'},
        {'id': 'device-2', 'assigned_employee': 'أحمد', 'assigned_employee_id': 'employee-2'},
        {'id': 'legacy-device', 'assigned_employee': 'أحمد'},
      ];
      expect(
        employeeAssignedDevicesForId(devices, 'employee-1').map((row) => row['id']),
        ['device-1'],
      );
      expect(
        employeeAssignedDevicesForId(devices, 'employee-2').map((row) => row['id']),
        ['device-2'],
      );

      const movements = <Map<String, Object?>>[
        {'id': 'handover-1', 'data_json': '{"employee":"أحمد","employee_id":"employee-1"}'},
        {'id': 'handover-2', 'data_json': '{"employee":"أحمد","employee_id":"employee-2"}'},
        {'id': 'transfer', 'data_json': '{"from":"أحمد","from_employee_id":"employee-2","to":"أحمد","to_employee_id":"employee-1"}'},
        {'id': 'replacement', 'data_json': '{"employee":"أحمد","employee_id":"employee-1"}'},
        {'id': 'legacy-name-only', 'data_json': '{"employee":"أحمد"}'},
      ];
      expect(
        employeeCustodyMovementsForId(movements, 'employee-1').map((row) => row['id']),
        ['handover-1', 'transfer', 'replacement'],
      );
      expect(
        employeeCustodyMovementsForId(movements, 'employee-2').map((row) => row['id']),
        ['handover-2', 'transfer'],
      );
      expect(employeeAssignedDevicesForId(devices, ''), isEmpty);
      expect(employeeCustodyMovementsForId(movements, ''), isEmpty);
    });
  });
}
