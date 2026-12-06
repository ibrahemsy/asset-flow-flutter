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


    test('keeps custody card and item IDs when importing exported sheets', () {
      final workbook = Excel.createExcel();
      final cards = workbook['بطاقات العهدة'];
      cards.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).value =
          TextCellValue('معرّف السجل');
      cards.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 0)).value =
          TextCellValue('رقم البطاقة');
      cards.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: 0)).value =
          TextCellValue('اسم الموظف');
      cards.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1)).value =
          TextCellValue('custody-stable-001');
      cards.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 1)).value =
          TextCellValue('C-001');
      cards.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: 1)).value =
          TextCellValue('موظف الاختبار');

      final items = workbook['تفاصيل مواد العهدة'];
      final itemHeaders = ['معرّف المادة', 'رقم البطاقة', 'اسم المادة', 'الكمية'];
      for (var column = 0; column < itemHeaders.length; column++) {
        items.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
            TextCellValue(itemHeaders[column]);
      }
      final itemValues = ['custody-item-stable-001', 'C-001', 'حاسوب', '1'];
      for (var column = 0; column < itemValues.length; column++) {
        items.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 1)).value =
            TextCellValue(itemValues[column]);
      }

      final result = ExcelService().importCustodyCardsFromBytes(
        Uint8List.fromList(workbook.encode()!),
      );

      expect(result.success, isTrue);
      expect(result.items.single.id, 'custody-stable-001');
      expect(result.items.single.items.single.id, 'custody-item-stable-001');
    });

    test('generates an ID for legacy device sheets without an ID column', () {
      final workbook = Excel.createExcel();
      final sheet = workbook['الأجهزة'];
      workbook.delete('Sheet1');
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).value =
          TextCellValue('اسم الجهاز');
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 0)).value =
          TextCellValue('الرقم التسلسلي');
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1)).value =
          TextCellValue('طابعة');
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 1)).value =
          TextCellValue('PRN-001');

      final bytes = Uint8List.fromList(workbook.encode()!);
      final result = ExcelService().importDevicesFromBytes(bytes);

      expect(result.success, isTrue);
      expect(result.items.single.id, isNotEmpty);
    });
  });

  group('Excel import for movement and maintenance records', () {
    test('preserves movement ID and maps exported movement columns', () {
      final workbook = Excel.createExcel();
      final sheet = workbook['الحركات'];
      workbook.delete('Sheet1');
      final headers = ['معرّف السجل', 'رقم السند', 'النوع', 'الجهاز', 'الرقم التسلسلي', 'الباركود', 'من', 'إلى', 'المنفذ', 'التاريخ', 'السبب', 'ملاحظات'];
      final values = ['movement-001', 'MV-001', 'تسليم جهاز لموظف', 'حاسوب', 'SN-1', 'BC-1', 'المستودع', 'المكتب 2', 'الموظف أ', '2026-12-01', 'توزيع', 'ملاحظة'];
      for (var i = 0; i < headers.length; i++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value = TextCellValue(headers[i]);
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 1)).value = TextCellValue(values[i]);
      }
      final result = ExcelService().importMovementsFromBytes(Uint8List.fromList(workbook.encode()!));
      expect(result.success, isTrue);
      expect(result.items.single.id, 'movement-001');
      expect(result.items.single.referenceNumber, 'MV-001');
      expect(result.items.single.deviceName, 'حاسوب');
      expect(result.items.single.toEntity, 'المكتب 2');
    });

    test('preserves maintenance ticket ID and maps exported ticket columns', () {
      final workbook = Excel.createExcel();
      final sheet = workbook['الصيانة'];
      workbook.delete('Sheet1');
      final headers = ['معرّف السجل', 'رقم البلاغ', 'معرّف الجهاز', 'الجهاز', 'الرقم التسلسلي', 'الباركود', 'وصف العطل', 'القسم / المكتب', 'تاريخ البلاغ', 'الأولوية', 'الفني المكلف', 'الإجراءات المتخذة', 'قطع الغيار', 'تاريخ الإصلاح', 'الحالة', 'تاريخ الإنشاء'];
      final values = ['ticket-001', 'TK-001', 'device-1', 'طابعة', 'PR-1', 'BC-2', 'انحشار ورق', 'المكتب 3', '2026-12-02', 'حرجة', 'فني 1', 'تنظيف', 'بكرة', '', 'قيد المعالجة', '2026-12-02'];
      for (var i = 0; i < headers.length; i++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value = TextCellValue(headers[i]);
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 1)).value = TextCellValue(values[i]);
      }
      final result = ExcelService().importTicketsFromBytes(Uint8List.fromList(workbook.encode()!));
      expect(result.success, isTrue);
      expect(result.items.single.id, 'ticket-001');
      expect(result.items.single.ticketNumber, 'TK-001');
      expect(result.items.single.faultDescription, 'انحشار ورق');
      expect(result.items.single.priority.name, 'critical');
      expect(result.items.single.status.name, 'inProgress');
    });
  });
}
