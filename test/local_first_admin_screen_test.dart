import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:asset_flow_flutter/screens/local_first_admin_screen.dart';

void main() {
  testWidgets('first administrator form moves focus with Enter', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LocalFirstAdminScreen(onCreated: (_) {}),
      ),
    );
    await tester.pump();

    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(6));
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'first-admin-display-name');

    await tester.enterText(fields.at(0), 'مدير النظام');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'first-admin-username');

    await tester.enterText(fields.at(1), 'localadmin');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'first-admin-password');

    await tester.enterText(fields.at(2), 'StrongPass123');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'first-admin-confirm-password');

    await tester.enterText(fields.at(3), 'StrongPass123');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'first-admin-backup-password');

    await tester.enterText(fields.at(4), 'BackupPass123!');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'first-admin-confirm-backup-password');

    await tester.enterText(fields.at(5), 'DifferentBackup123!');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('تأكيد كلمة المرور الاحتياطية غير مطابق.'), findsOneWidget);
  });
}
