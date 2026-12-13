import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/utils/safe_csv.dart';

void main() {
  test('quotes ordinary Arabic and commas using CSV escaping', () {
    expect(encodeSafeCsvCell('حاسوب، مكتب'), '"حاسوب، مكتب"');
    expect(encodeSafeCsvCell('اسم "الأصل"'), '"اسم ""الأصل"""');
  });

  test('neutralizes spreadsheet formula prefixes', () {
    for (final value in ['=1+1', '+SUM(A1:A2)', '-2+3', '@SUM(A1)', '  =cmd']) {
      expect(encodeSafeCsvCell(value).startsWith('"\''), isTrue, reason: value);
    }
  });

  test('keeps safe numeric and date-like values unchanged', () {
    expect(encodeSafeCsvCell('2026-12-12'), '"2026-12-12"');
    expect(encodeSafeCsvCell('12345'), '"12345"');
  });
}
