import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/screens/welcome_screen.dart';

void main() {
  testWidgets('institutional welcome displays ownership and advances to login',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: WelcomeScreen(destination: Scaffold(body: Text('Login destination'))),
      ),
    );

    await tester.pump(const Duration(milliseconds: 900));

    expect(find.text('وزارة الطوارئ وإدارة الكوارث'), findsOneWidget);
    expect(find.text('المركز الوطني للأرصاد الجوية'), findsOneWidget);
    expect(find.text('دائرة الاتصالات وتقانة المعلومات'), findsOneWidget);
    expect(find.text('نظام إدارة الأصول والعهدة'), findsOneWidget);
    expect(find.textContaining('إبراهيم زينب'), findsOneWidget);
    expect(find.text('Login destination'), findsNothing);

    await tester.pump(const Duration(milliseconds: 1800));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Login destination'), findsOneWidget);
  });
}
