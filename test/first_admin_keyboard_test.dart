import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/screens/local_first_admin_screen.dart';

void main() {
  testWidgets('first administrator fields accept keyboard input and Enter navigation', (tester) async {
    await tester.view.setPhysicalSize(const Size(1280,900));
    await tester.view.setDevicePixelRatio(1);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:LocalFirstAdminScreen(onCreated:(_){ })));
    final fields=find.byType(TextFormField);
    expect(fields,findsNWidgets(4));
    await tester.enterText(fields.at(0),'اسم المدير');
    expect(tester.widget<TextFormField>(fields.at(0)).controller!.text,'اسم المدير');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    await tester.enterText(fields.at(1),'admin.test');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    await tester.enterText(fields.at(2),'StrongPass123!');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    await tester.enterText(fields.at(3),'StrongPass123!');
    expect(tester.widget<TextFormField>(fields.at(1)).controller!.text,'admin.test');
    expect(tester.widget<TextFormField>(fields.at(2)).controller!.text,'StrongPass123!');
    expect(tester.widget<TextFormField>(fields.at(3)).controller!.text,'StrongPass123!');
  });
}
