import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/screens/help_screen.dart';

void main() {
  testWidgets('the real help screen renders the local workstation guide', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: HelpScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('دليل الاستخدام'), findsOneWidget);
    expect(find.text('نظام إدارة الأصول والعهدة'), findsOneWidget);
    expect(find.text('كيف تبدأ؟'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.text('وضع الاستخدام المشترك'),
      350,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('وضع الاستخدام المشترك'), findsOneWidget);
    expect(
      find.textContaining('لا توجد حسابات أو كلمات مرور أو أدوار منفصلة'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
