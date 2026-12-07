import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/app_theme.dart';

void main() {
  testWidgets('themed text fields accept keyboard input and keep visible selection styling', (tester) async {
    final controller = TextEditingController();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: TextField(
            controller: controller,
            decoration: const InputDecoration(labelText: 'اختبار الكتابة'),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'Asset Flow 123');
    await tester.pump();

    expect(controller.text, 'Asset Flow 123');
    expect(AppTheme.lightTheme.textSelectionTheme.cursorColor, AppTheme.primary);
    expect(AppTheme.lightTheme.inputDecorationTheme.fillColor, Colors.white);

    controller.dispose();
  });
}
