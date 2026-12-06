import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/excel_service.dart';

void main() {
  group('Excel import identity preservation', () {
    test('keeps the stable record ID when importing an exported device sheet', () {
      final workbook = Excel.createExcel();
      final sheet = workbook['سجل الأجهزة'];
      workbook.delete('Sheet1');
      final headers = ['معرّف السجل', 'اسم الجهاز', 'الرقم التسلسلي'];
      for (var column = 0; column < headers.length; column++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
            TextCellValue(headers[column]);
      }
      final values = ['device-stable-001', 'حاسوب مكتبي', 'SN-STABLE-001'];
      for (var column = 0; column < values.length; column++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 1)).value =
            TextCellValue(values[column]);
      }

      final bytes = Uint8List.fromList(workbook.encode()!);
      final result = ExcelService().importDevicesFromBytes(bytes);

      expect(result.success, isTrue);
      expect(result.items, hasLength(1));
      expect(result.items.single.id, 'device-stable-001');
      expect(result.items.single.serialNumber, 'SN-STABLE-001');
    });

    test('generates an ID for legacy device sheets without an ID column', () {
      final workbook = Excel.createExcel();
      final sheet = workbook['الأجهزة'];
      workbook.delete('Sheet1');
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).value =
          const TextCellValue('اسم الجهاز');
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 0)).value =
          const TextCellValue('الرقم التسلسلي');
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1)).value =
          const TextCellValue('طابعة');
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 1)).value =
          const TextCellValue('PRN-001');

      final bytes = Uint8List.fromList(workbook.encode()!);
      final result = ExcelService().importDevicesFromBytes(bytes);

      expect(result.success, isTrue);
      expect(result.items.single.id, isNotEmpty);
    });
  });
}
