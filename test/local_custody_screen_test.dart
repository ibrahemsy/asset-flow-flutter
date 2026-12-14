import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/screens/local_custody_screen.dart';
import 'package:asset_flow_flutter/services/local_auth_service.dart';
import 'package:asset_flow_flutter/services/local_custody_service.dart';
import 'package:asset_flow_flutter/services/local_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late LocalDatabase database;
  late LocalAuthService auth;
  late LocalCustodyService custody;
  late LocalUser director;
  late LocalUser viewer;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('asset_flow_custody_ui_');
    database = LocalDatabase.forTesting('${temp.path}/custody-ui.sqlite3');
    auth = LocalAuthService(database: database);
    custody = LocalCustodyService(database: database);
    director = await auth.createFirstAdministrator(
      username: 'ui.director',
      displayName: 'مدير اختبار الواجهات',
      password: 'StrongPass123!',
    );
    viewer = await auth.createUser(
      username: 'ui.viewer',
      displayName: 'مستخدم عرض',
      password: 'ViewerPass123!',
      role: 'viewer',
      actingAdministratorId: director.id,
    );

    final db = await database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    for (final employee in [
      {'id': 'employee-ahmad', 'employee_number': 'EMP-UI-01', 'full_name': 'أحمد'},
      {'id': 'employee-sara', 'employee_number': 'EMP-UI-02', 'full_name': 'سارة'},
    ]) {
      await db.insert('employees', {
        ...employee,
        'department': 'تقنية المعلومات',
        'job_title': 'موظف',
        'status': 'active',
        'data_json': '{}',
        'created_at': now,
        'updated_at': now,
      });
    }
    for (final device in [
      {'id': 'device-1', 'name': 'حاسوب 1', 'asset_number': 'UI-001', 'status': 'متاح', 'assigned_employee': null},
      {'id': 'device-2', 'name': 'حاسوب 2', 'asset_number': 'UI-002', 'status': 'متاح', 'assigned_employee': null},
    ]) {
      await db.insert('devices', {
        ...device,
        'barcode': null,
        'serial_number': null,
        'category': 'حاسوب',
        'location': 'المكتب',
        'data_json': '{}',
        'created_at': now,
        'updated_at': now,
      });
    }
  });

  tearDown(() async {
    await database.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<void> pumpBounded(WidgetTester tester) async {
    // Never use pumpAndSettle on this screen: the page reload indicator is
    // intentionally indeterminate while SQLite work is in flight.
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openScreen(WidgetTester tester, LocalUser user) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: LocalCustodyScreen(user: user, service: custody),
    ));
    // The screen may keep an indeterminate progress animation alive while
    // its asynchronous SQLite reload completes. Pump bounded frames instead
    // of waiting for every animation in the whole tree to become idle.
    // Wait for the actual screen actions, not just the first spinner frame:
    // the initial SQLite query can complete after the first scheduled frame.
    // SQLite FFI performs real asynchronous work; allow it to complete
    // outside the widget test's fake-async clock before pumping the result.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    for (var attempt = 0; attempt < 10; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.text('تسليم عهدة').evaluate().isNotEmpty ||
          find.textContaining('صلاحية عرض المحاضر فقط').evaluate().isNotEmpty,
      isTrue,
      reason: 'Custody screen did not finish loading.',
    );
    await tester.pump();
  }

  Future<void> selectDropdownItem(
    WidgetTester tester, {
    required int dropdownIndex,
    required String item,
  }) async {
    final dropdowns = find.byWidgetPredicate(
      (widget) => widget is DropdownButtonFormField,
    );
    // Wait for the SQLite-backed dialog to mount, alternating real async time
    // outside the test clock with frame delivery until its dropdown is present.
    for (var attempt = 0; attempt < 30; attempt++) {
      if (dropdowns.evaluate().length > dropdownIndex) break;
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(dropdowns, findsAtLeastNWidgets(dropdownIndex + 1));
    await tester.tap(dropdowns.at(dropdownIndex));
    await pumpBounded(tester);
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  Future<void> selectDevice(WidgetTester tester, String deviceName) async {
    final tile = find.ancestor(
      of: find.text(deviceName),
      matching: find.byType(CheckboxListTile),
    ).first;
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  Future<void> submitDialog(WidgetTester tester, String button) async {
    await tester.ensureVisible(find.text(button).last);
    await tester.tap(find.text(button).last);
    await tester.pumpAndSettle();
  }

  testWidgets('director can complete handover, transfer, return and replacement from UI',
      (tester) async {
    await openScreen(tester, director);

    // Hand over two devices in one operation and attach different accessories.
    await tester.ensureVisible(find.text('تسليم عهدة'));
    await tester.tap(find.text('تسليم عهدة'));
    await tester.pumpAndSettle();
    await selectDropdownItem(tester, dropdownIndex: 0, item: 'أحمد');
    await selectDevice(tester, 'حاسوب 1');
    await selectDevice(tester, 'حاسوب 2');
    final accessoryFields = find.byType(TextField);
    expect(accessoryFields, findsNWidgets(3)); // two device accessories + notes
    await tester.enterText(accessoryFields.at(0), 'شاحن وحقيبة');
    await tester.enterText(accessoryFields.at(1), 'فأرة ولوحة مفاتيح');
    await submitDialog(tester, 'إنشاء المحضر');

    var rows = await custody.devices();
    expect(rows.firstWhere((d) => d['id'] == 'device-1')['assigned_employee'], 'أحمد');
    expect(rows.firstWhere((d) => d['id'] == 'device-2')['assigned_employee'], 'أحمد');
    var documents = await custody.documents();
    expect(documents, hasLength(1));
    var items = await custody.documentItems(documents.first['id'].toString());
    expect(items, hasLength(2));
    expect(items.firstWhere((i) => i['device_id'] == 'device-1')['accessories'], 'شاحن وحقيبة');
    expect(items.firstWhere((i) => i['device_id'] == 'device-2')['accessories'], 'فأرة ولوحة مفاتيح');

    // Transfer the first device to another active employee.
    await tester.ensureVisible(find.text('نقل عهدة'));
    await tester.tap(find.text('نقل عهدة'));
    await tester.pumpAndSettle();
    await selectDropdownItem(tester, dropdownIndex: 0, item: 'أحمد');
    await selectDropdownItem(tester, dropdownIndex: 1, item: 'سارة');
    await selectDevice(tester, 'حاسوب 1');
    await submitDialog(tester, 'إنشاء المحضر');
    rows = await custody.devices();
    expect(rows.firstWhere((d) => d['id'] == 'device-1')['assigned_employee'], 'سارة');

    // Return the transferred device.
    await tester.ensureVisible(find.text('إرجاع أجهزة'));
    await tester.tap(find.text('إرجاع أجهزة'));
    await tester.pumpAndSettle();
    await selectDropdownItem(tester, dropdownIndex: 0, item: 'سارة');
    await selectDevice(tester, 'حاسوب 1');
    await submitDialog(tester, 'إنشاء المحضر');
    rows = await custody.devices();
    expect(rows.firstWhere((d) => d['id'] == 'device-1')['assigned_employee'], isNull);
    expect(rows.firstWhere((d) => d['id'] == 'device-1')['status'], 'متاح');

    // Replace the second device with the now-available first device.
    await tester.ensureVisible(find.text('استبدال جهاز'));
    await tester.tap(find.text('استبدال جهاز'));
    await tester.pumpAndSettle();
    await selectDropdownItem(tester, dropdownIndex: 0, item: 'حاسوب 2 — أحمد');
    await selectDropdownItem(tester, dropdownIndex: 1, item: 'حاسوب 1 — UI-001');
    await tester.enterText(find.byType(TextField).at(0), 'ملحقات قديمة');
    await tester.enterText(find.byType(TextField).at(1), 'ملحقات بديلة');
    await submitDialog(tester, 'تنفيذ الاستبدال');

    rows = await custody.devices();
    expect(rows.firstWhere((d) => d['id'] == 'device-2')['assigned_employee'], isNull);
    expect(rows.firstWhere((d) => d['id'] == 'device-2')['status'], 'متاح');
    expect(rows.firstWhere((d) => d['id'] == 'device-1')['assigned_employee'], 'أحمد');
    documents = await custody.documents();
    expect(documents, hasLength(4));

    // Open a saved custody document and verify the printable signature section.
    await tester.tap(find.byTooltip('عرض المحضر وتصديره').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('توقيع المسلم'), findsOneWidget);
    expect(find.textContaining('توقيع المستلم'), findsOneWidget);
  });

  testWidgets('viewer sees custody records but cannot activate write operations',
      (tester) async {
    await openScreen(tester, viewer);
    expect(find.text('تسليم عهدة'), findsOneWidget);
    for (final label in ['تسليم عهدة', 'إرجاع أجهزة', 'نقل عهدة', 'استبدال جهاز']) {
      final button = find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
      ).first;
      expect((tester.widget(button) as ButtonStyleButton).onPressed, isNull);
    }
  });

  testWidgets('handover form blocks submission without a device selection',
      (tester) async {
    await openScreen(tester, director);
    final handoverButton = find.ancestor(
      of: find.text('تسليم عهدة'),
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    ).first;
    await tester.tap(handoverButton);
    await tester.pumpAndSettle();
    await selectDropdownItem(tester, dropdownIndex: 0, item: 'أحمد');
    await submitDialog(tester, 'إنشاء المحضر');
    expect(find.text('اختر جهازاً واحداً على الأقل.'), findsOneWidget);
    expect(await custody.documents(), isEmpty);
  });
}
