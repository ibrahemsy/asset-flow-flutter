import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/excel_service.dart';
import 'package:asset_flow_flutter/models/models.dart';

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


  test('device export and import round-trip preserves supported asset identity and details', () {
    final original = Device(
      id: 'device-roundtrip-001',
      name: 'حاسوب محمول للاختبار',
      category: DeviceCategory.laptop,
      manufacturer: 'Lenovo',
      model: 'ThinkPad T14',
      serialNumber: 'SN-DEVICE-ROUND-001',
      barcode: 'BC-DEVICE-ROUND-001',
      assetNumber: 'ASSET-001',
      cpu: 'Core i7',
      ram: '16 GB',
      storage: '512 GB SSD',
      purchaseDate: '2026-01-15',
      supplier: 'المورد أ',
      condition: DeviceCondition.good,
      status: DeviceStatus.assignedEmployee,
      location: 'المكتب 4',
      assignedEmployee: 'الموظف أ',
      deliveryDate: '2026-02-01',
      caseType: 'Tower',
      networkCables: 'Cat6',
      ipAddress: '192.168.10.20',
      macAddress: '00:11:22:33:44:55',
      portsCount: 2,
      portMappings: [
        NetworkPortMapping(
          portNumber: '1',
          pointNumber: 'P-01',
          officeLocation: 'المكتب 4',
          connectedDevice: 'حاسوب مكتبي',
          notes: 'منفذ أساسي',
        ),
      ],
      assignedStationOrDept: 'قسم تقنية المعلومات',
      warrantyEnd: '2028-01-15',
      isVerified: true,
      verifiedBy: 'مدقق الأصول',
      notes: 'ملاحظات جهاز اختبار',
      attachments: [
        DeviceAttachment(
          id: 'attachment-roundtrip-001',
          name: 'صورة الجهاز.png',
          type: 'image',
          dataUrl: 'data:image/png;base64,${List<String>.filled(60000, 'A').join()}',
          uploadedAt: '2026-01-15T08:30:00',
        ),
      ],
      createdAt: '2026-01-15T08:00:00',
      updatedAt: '2026-02-01T09:00:00',
    );

    final bytes = ExcelService().buildDevicesWorkbookBytes([original]);
    final imported = ExcelService().importDevicesFromBytes(bytes);

    expect(imported.success, isTrue);
    expect(imported.items, hasLength(1));
    final device = imported.items.single;
    expect(device.id, original.id);
    expect(device.name, original.name);
    expect(device.category, original.category);
    expect(device.manufacturer, original.manufacturer);
    expect(device.model, original.model);
    expect(device.serialNumber, original.serialNumber);
    expect(device.barcode, original.barcode);
    expect(device.assetNumber, original.assetNumber);
    expect(device.cpu, original.cpu);
    expect(device.ram, original.ram);
    expect(device.storage, original.storage);
    expect(device.purchaseDate, original.purchaseDate);
    expect(device.supplier, original.supplier);
    expect(device.condition, original.condition);
    expect(device.status, original.status);
    expect(device.location, original.location);
    expect(device.assignedEmployee, original.assignedEmployee);
    expect(device.deliveryDate, original.deliveryDate);
    expect(device.caseType, original.caseType);
    expect(device.networkCables, original.networkCables);
    expect(device.ipAddress, original.ipAddress);
    expect(device.macAddress, original.macAddress);
    expect(device.portsCount, original.portsCount);
    expect(device.portMappings, hasLength(1));
    expect(device.portMappings!.single.portNumber, '1');
    expect(device.portMappings!.single.pointNumber, 'P-01');
    expect(device.portMappings!.single.officeLocation, 'المكتب 4');
    expect(device.portMappings!.single.connectedDevice, 'حاسوب مكتبي');
    expect(device.portMappings!.single.notes, 'منفذ أساسي');
    expect(device.assignedStationOrDept, original.assignedStationOrDept);
    expect(device.warrantyEnd, original.warrantyEnd);
    expect(device.isVerified, original.isVerified);
    expect(device.verifiedBy, original.verifiedBy);
    expect(device.createdAt, original.createdAt);
    expect(device.updatedAt, original.updatedAt);
    expect(device.notes, original.notes);
    expect(device.attachments, hasLength(1));
    expect(device.attachments.single.id, original.attachments.single.id);
    expect(device.attachments.single.name, original.attachments.single.name);
    expect(device.attachments.single.type, original.attachments.single.type);
    expect(device.attachments.single.uploadedAt, original.attachments.single.uploadedAt);
    expect(device.attachments.single.dataUrl, original.attachments.single.dataUrl);
  });

  group('device attachment import validation', () {
    Uint8List buildWorkbookWithAttachmentRows(List<List<String>> attachmentRows) {
      final workbook = Excel.createExcel();
      final devices = workbook['سجل الأجهزة'];
      workbook.delete('Sheet1');
      final deviceHeaders = ['معرّف السجل', 'اسم الجهاز', 'الرقم التسلسلي'];
      for (var column = 0; column < deviceHeaders.length; column++) {
        devices.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
            TextCellValue(deviceHeaders[column]);
      }
      final deviceValues = ['device-attachment-validation', 'حاسوب', 'SN-ATTACH'];
      for (var column = 0; column < deviceValues.length; column++) {
        devices.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 1)).value =
            TextCellValue(deviceValues[column]);
      }
      final attachments = workbook['مرفقات الأجهزة'];
      final headers = ['معرّف الجهاز', 'معرّف المرفق', 'اسم الملف', 'نوع الملف',
        'تاريخ الرفع', 'رقم الجزء', 'عدد الأجزاء', 'بيانات المرفق'];
      for (var column = 0; column < headers.length; column++) {
        attachments.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
            TextCellValue(headers[column]);
      }
      for (var row = 0; row < attachmentRows.length; row++) {
        for (var column = 0; column < attachmentRows[row].length; column++) {
          attachments.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row + 1)).value =
              TextCellValue(attachmentRows[row][column]);
        }
      }
      return Uint8List.fromList(workbook.encode()!);
    }

    test('rejects missing attachment chunks', () {
      final result = ExcelService().importDevicesFromBytes(buildWorkbookWithAttachmentRows([
        ['device-attachment-validation', 'attachment-1', 'photo.png', 'image',
          '2026-12-07', '1', '2', 'first-part'],
      ]));
      expect(result.success, isFalse);
      expect(result.message, contains('أجزاء مفقودة'));
    });

    test('rejects duplicate attachment chunk numbers', () {
      final row = ['device-attachment-validation', 'attachment-1', 'photo.png', 'image',
        '2026-12-07', '1', '2', 'part'];
      final result = ExcelService().importDevicesFromBytes(buildWorkbookWithAttachmentRows([
        row, row,
      ]));
      expect(result.success, isFalse);
      expect(result.message, contains('مكررة أو متعارضة'));
    });
  });

  test('movement export and import round-trip preserves linked device identity', () {
    final original = Movement(
      id: 'movement-roundtrip-001',
      referenceNumber: 'MV-ROUND-001',
      type: MovementType.handover,
      deviceId: 'device-roundtrip-001',
      deviceName: 'حاسوب مرتبط',
      serialNumber: 'SN-ROUND-001',
      barcode: 'BC-ROUND-001',
      fromEntity: 'المستودع',
      toEntity: 'المكتب 4',
      executorName: 'الموظف أ',
      date: '2026-12-07',
      reason: 'تسليم',
      notes: 'اختبار استعادة الربط',
      createdAt: '2026-12-07T10:00:00',
    );

    final bytes = ExcelService().buildMovementsWorkbookBytes([original]);
    final imported = ExcelService().importMovementsFromBytes(bytes);

    expect(imported.success, isTrue);
    expect(imported.items, hasLength(1));
    expect(imported.items.single.id, original.id);
    expect(imported.items.single.deviceId, original.deviceId);
    expect(imported.items.single.referenceNumber, original.referenceNumber);
    expect(imported.items.single.serialNumber, original.serialNumber);
    expect(imported.items.single.barcode, original.barcode);
  });

  group('Excel import for movement and maintenance records', () {
    test('maintenance export and import round-trip preserves ticket and device identity', () {
      final original = MaintenanceTicket(
        id: 'ticket-roundtrip-001',
        ticketNumber: 'MT-ROUND-001',
        deviceId: 'device-ticket-001',
        deviceName: 'حاسوب صيانة',
        serialNumber: 'SN-TICKET-001',
        barcode: 'BC-TICKET-001',
        faultDescription: 'تعذر الإقلاع',
        stationOrDept: 'المكتب 2',
        reportDate: '2026-12-07',
        priority: TicketPriority.high,
        assignedTech: 'الفني أ',
        actionsTaken: 'فحص وحدة الطاقة',
        sparePartsUsed: 'مزود طاقة',
        resolutionDate: '2026-12-07',
        status: TicketStatus.repaired,
        createdAt: '2026-12-07T11:00:00',
      );

      final bytes = ExcelService().buildMaintenanceWorkbookBytes([original]);
      final imported = ExcelService().importTicketsFromBytes(bytes);

      expect(imported.success, isTrue);
      expect(imported.items, hasLength(1));
      expect(imported.items.single.id, original.id);
      expect(imported.items.single.ticketNumber, original.ticketNumber);
      expect(imported.items.single.deviceId, original.deviceId);
      expect(imported.items.single.serialNumber, original.serialNumber);
      expect(imported.items.single.barcode, original.barcode);
      expect(imported.items.single.faultDescription, original.faultDescription);
      expect(imported.items.single.stationOrDept, original.stationOrDept);
      expect(imported.items.single.reportDate, original.reportDate);
      expect(imported.items.single.priority, original.priority);
      expect(imported.items.single.assignedTech, original.assignedTech);
      expect(imported.items.single.actionsTaken, original.actionsTaken);
      expect(imported.items.single.sparePartsUsed, original.sparePartsUsed);
      expect(imported.items.single.resolutionDate, original.resolutionDate);
      expect(imported.items.single.status, original.status);
      expect(imported.items.single.createdAt, original.createdAt);
    });

    test('preserves the linked device ID from movement Excel rows', () {
      final workbook = Excel.createExcel();
      final sheet = workbook['الحركات'];
      workbook.delete('Sheet1');
      final headers = ['معرّف السجل', 'معرّف الجهاز', 'رقم السند', 'النوع', 'الجهاز'];
      final values = ['movement-linked-001', 'device-linked-001', 'MV-LINK-001', 'تسليم جهاز لموظف', 'حاسوب'];
      for (var i = 0; i < headers.length; i++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value = TextCellValue(headers[i]);
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 1)).value = TextCellValue(values[i]);
      }

      final result = ExcelService().importMovementsFromBytes(
        Uint8List.fromList(workbook.encode()!),
      );

      expect(result.success, isTrue);
      expect(result.items.single.id, 'movement-linked-001');
      expect(result.items.single.deviceId, 'device-linked-001');
    });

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

  group('Excel import for phone directory and telecom networks', () {
    test('preserves phone ID and maps exported phone columns', () {
      final workbook = Excel.createExcel();
      final sheet = workbook['دليل الهواتف'];
      workbook.delete('Sheet1');
      final headers = ['معرّف السجل', 'الرقم', 'الموظف', 'القسم', 'المكتب', 'منفذ PBX', 'رقم النقطة', 'الحالة', 'ملاحظات'];
      final values = ['phone-001', '1001', 'موظف أ', 'الاتصالات', 'الطابق 2', 'PBX-01', 'P-10', 'نشط', 'اختبار'];
      for (var i = 0; i < headers.length; i++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value = TextCellValue(headers[i]);
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 1)).value = TextCellValue(values[i]);
      }
      final result = ExcelService().importPhonesFromBytes(Uint8List.fromList(workbook.encode()!));
      expect(result.success, isTrue);
      expect(result.items.single.id, 'phone-001');
      expect(result.items.single.phoneNumber, '1001');
      expect(result.items.single.pbxPortNumber, 'PBX-01');
    });

    test('preserves network ID and maps exported network columns', () {
      final workbook = Excel.createExcel();
      final sheet = workbook['الشبكات'];
      workbook.delete('Sheet1');
      final headers = ['معرّف السجل', 'الاسم', 'النوع', 'نطاق IP', 'البوابة', 'عرض النطاق', 'التردد', 'الموقع', 'الحالة', 'ملاحظات'];
      final values = ['network-001', 'الشبكة الداخلية', 'LAN', '192.168.1.0/24', '192.168.1.1', '1Gbps', '2.4GHz', 'الطابق 1', 'نشط', 'اختبار'];
      for (var i = 0; i < headers.length; i++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value = TextCellValue(headers[i]);
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 1)).value = TextCellValue(values[i]);
      }
      final result = ExcelService().importNetworksFromBytes(Uint8List.fromList(workbook.encode()!));
      expect(result.success, isTrue);
      expect(result.items.single.id, 'network-001');
      expect(result.items.single.name, 'الشبكة الداخلية');
      expect(result.items.single.ipRange, '192.168.1.0/24');
    });
  });

  test('groups switch port rows and preserves switch and device references', () {
    final workbook = Excel.createExcel();
    final sheet = workbook['السويتشات والمنافذ'];
    workbook.delete('Sheet1');
    final headers = ['معرّف السجل', 'رقم السويتش', 'اسم السويتش', 'الموديل', 'الموقع / الطابق', 'عدد المنافذ', 'حالة السويتش', 'رقم المنفذ', 'رقم النقطة', 'المكتب / الموقع', 'معرّف الجهاز', 'اسم الجهاز', 'الرقم التسلسلي', 'IP', 'نوع الاتصال', 'وصف الجهاز', 'ملاحظات المنفذ'];
    final rows = [
      ['switch-001', 'SW-01', 'Core Switch', 'Model X', 'الطابق 1', '24', 'active', '1', 'P-01', 'المكتب 1', 'device-001', 'حاسوب 1', 'SN-1', '192.168.1.10', 'شبكة داخلية / خادم داخلي', 'محطة عمل مكتبية', 'منفذ أساسي'],
      ['switch-001', 'SW-01', 'Core Switch', 'Model X', 'الطابق 1', '24', 'active', '2', 'P-02', 'المكتب 2', 'device-002', 'حاسوب 2', 'SN-2', '192.168.1.11', 'إنترنت خارجي', 'جهاز مراقبة', ''],
    ];
    for (var column = 0; column < headers.length; column++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value = TextCellValue(headers[column]);
    }
    for (var row = 0; row < rows.length; row++) {
      for (var column = 0; column < rows[row].length; column++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row + 1)).value = TextCellValue(rows[row][column]);
      }
    }
    final result = ExcelService().importNetworkSwitchesFromBytes(Uint8List.fromList(workbook.encode()!));
    expect(result.success, isTrue);
    expect(result.items, hasLength(1));
    expect(result.items.single['id'], 'switch-001');
    expect(result.items.single['portMappings'], hasLength(2));
    final mappings = result.items.single['portMappings'] as List<Map<String, dynamic>>;
    expect(mappings.first['deviceId'], 'device-001');
    expect(mappings.first['serialNumber'], 'SN-1');
    expect(mappings.first['ipAddress'], '192.168.1.10');
    expect(mappings.first['deviceDescription'], 'محطة عمل مكتبية');
    expect(mappings.last['serialNumber'], 'SN-2');
    expect(mappings.last['ipAddress'], '192.168.1.11');
    expect(mappings.last['deviceDescription'], 'جهاز مراقبة');
    expect(mappings.last['connectionType'], 'external');
  });

  test('imports legacy snake_case serial, IP and description fields for switch ports', () {
    final workbook = Excel.createExcel();
    final sheet = workbook['السويتشات والمنافذ'];
    workbook.delete('Sheet1');
    final headers = [
      'record id', 'switch number', 'switch name', 'ports count',
      'port number', 'serial_number', 'ip_address', 'device_description',
    ];
    final values = [
      'switch-legacy', 'SW-LEGACY', 'Legacy switch', '8',
      '3', 'LEGACY-SN', '10.0.0.3', 'Legacy workstation',
    ];
    for (var column = 0; column < headers.length; column++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value = TextCellValue(headers[column]);
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 1)).value = TextCellValue(values[column]);
    }
    final result = ExcelService().importNetworkSwitchesFromBytes(
      Uint8List.fromList(workbook.encode()!),
    );
    expect(result.success, isTrue);
    final mapping = (result.items.single['portMappings'] as List).single as Map;
    expect(mapping['serialNumber'], 'LEGACY-SN');
    expect(mapping['ipAddress'], '10.0.0.3');
    expect(mapping['deviceDescription'], 'Legacy workstation');
  });

  group('Excel import sheet selection safety', () {

    test('does not treat the first sheet as devices when the named sheet is missing', () {
      final workbook = Excel.createExcel();
      workbook['الحركات'];
      workbook['ملاحظات'];
      final result = ExcelService().importDevicesFromBytes(
        Uint8List.fromList(workbook.encode()!),
      );
      expect(result.success, isFalse);
      expect(result.items, isEmpty);
    });

    test('does not treat the first sheet as custody cards when the named sheet is missing', () {
      final workbook = Excel.createExcel();
      workbook['الأجهزة'];
      workbook['تفاصيل مواد العهدة'];
      final result = ExcelService().importCustodyCardsFromBytes(
        Uint8List.fromList(workbook.encode()!),
      );
      expect(result.success, isFalse);
      expect(result.items, isEmpty);
    });
    test('does not treat the first sheet as movements when the named sheet is missing', () {
      final workbook = Excel.createExcel();
      final first = workbook['الأجهزة'];
      first.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).value = TextCellValue('رقم السند');
      first.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1)).value = TextCellValue('MV-FAKE');
      workbook['ملاحظات'];
      final result = ExcelService().importMovementsFromBytes(Uint8List.fromList(workbook.encode()!));
      expect(result.success, isFalse);
      expect(result.items, isEmpty);
    });

    test('does not treat the first sheet as maintenance when the named sheet is missing', () {
      final workbook = Excel.createExcel();
      workbook['الأجهزة'];
      workbook['ملاحظات'];
      final result = ExcelService().importTicketsFromBytes(Uint8List.fromList(workbook.encode()!));
      expect(result.success, isFalse);
      expect(result.items, isEmpty);
    });

    test('does not treat the first sheet as phone directory when the named sheet is missing', () {
      final workbook = Excel.createExcel();
      workbook['الأجهزة'];
      workbook['ملاحظات'];
      final result = ExcelService().importPhonesFromBytes(Uint8List.fromList(workbook.encode()!));
      expect(result.success, isFalse);
      expect(result.items, isEmpty);
    });

    test('does not treat the first sheet as networks when the named sheet is missing', () {
      final workbook = Excel.createExcel();
      workbook['الأجهزة'];
      workbook['ملاحظات'];
      final result = ExcelService().importNetworksFromBytes(Uint8List.fromList(workbook.encode()!));
      expect(result.success, isFalse);
      expect(result.items, isEmpty);
    });
  });

  group('Audit history Excel export', () {
    test('exports all audit fields and retains one row per event', () {
      final logs = [
        AuditLog(
          id: 'audit-001',
          action: 'حذف سند حركة',
          entity: 'movement',
          entityId: 'movement-001',
          userName: 'مستخدم محلي',
          userEmail: '',
          timestamp: '2026-12-06T08:30:00.000Z',
          details: 'حذف سند الحركة MV-001',
        ),
        AuditLog(
          id: 'audit-002',
          action: 'تعديل جهاز',
          entity: 'device',
          entityId: 'device-002',
          userName: 'مستخدم محلي',
          userEmail: '',
          timestamp: '2026-12-06T08:31:00.000Z',
          details: 'تحديث بيانات الجهاز',
        ),
      ];

      final bytes = ExcelService().buildAuditLogsWorkbookBytes(logs);
      final workbook = Excel.decodeBytes(bytes);
      final sheet = workbook.tables['سجل التدقيق'];

      expect(sheet, isNotNull);
      expect(sheet!.maxRows, 3);
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1)).value.toString(), contains('audit-001'));
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 1)).value.toString(), contains('حذف سند حركة'));
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 2)).value.toString(), contains('device-002'));
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 7, rowIndex: 2)).value.toString(), contains('تحديث بيانات الجهاز'));
    });

    test('exports a valid workbook when the audit history is empty', () {
      final bytes = ExcelService().buildAuditLogsWorkbookBytes([]);
      final workbook = Excel.decodeBytes(bytes);
      expect(workbook.tables['سجل التدقيق'], isNotNull);
      expect(workbook.tables['سجل التدقيق']!.maxRows, 1);
    });
  });



  group('Excel import malformed workbook handling', () {
    test('rejects empty and non-Excel byte streams without throwing', () {
      final service = ExcelService();
      final malformedInputs = <Uint8List>[
        Uint8List(0),
        Uint8List.fromList('This is not an Excel workbook'.codeUnits),
      ];

      for (final bytes in malformedInputs) {
        final results = <ImportResult<dynamic>>[
          service.importDevicesFromBytes(bytes),
          service.importCustodyCardsFromBytes(bytes),
          service.importMovementsFromBytes(bytes),
          service.importTicketsFromBytes(bytes),
          service.importPhonesFromBytes(bytes),
          service.importNetworksFromBytes(bytes),
          service.importNetworkSwitchesFromBytes(bytes),
        ];

        for (final result in results) {
          expect(result.success, isFalse);
          expect(result.items, isEmpty);
          expect(result.message, isNotEmpty);
        }
      }
    });
  });

  group('Excel device category round-trip', () {
    test('preserves every Arabic device category label on import', () {
      for (final category in DeviceCategory.values) {
        final workbook = Excel.createExcel();
        final sheet = workbook['الأجهزة'];
        workbook.delete('Sheet1');
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).value =
            TextCellValue('اسم الجهاز');
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 0)).value =
            TextCellValue('التصنيف');
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1)).value =
            TextCellValue('جهاز ' + category.name);
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 1)).value =
            TextCellValue(category.labelAr);

        final result = ExcelService().importDevicesFromBytes(
          Uint8List.fromList(workbook.encode()!),
        );

        expect(result.success, isTrue, reason: category.name);
        expect(
          result.items.single.category,
          category,
          reason: 'يجب الحفاظ على تصنيف ' + category.labelAr,
        );
      }
    });
  });


  test('custody export and import round-trip preserves card, item and linked device identity', () {
    final originalItem = CustodyCardItem(
      id: 'custody-item-roundtrip-001',
      no: 1,
      name: 'حاسوب محمول',
      description: 'حاسوب عهدة مرتبط بسجل الأجهزة',
      unit: 'قطعة',
      quantity: 1,
      serialNumber: 'SN-CUSTODY-001',
      barcode: 'BC-CUSTODY-001',
      itemCode: 'IT-001',
      receiptDetails: 'استلام كامل',
      receiptDate: '2026-12-07',
      returnDetails: '',
      custodyNumber: 'C-ROUND-001',
      returnDate: '',
      balance: 1,
      notes: 'مادة اختبار',
      deviceId: 'device-custody-001',
      imageUrls: ['data:image/png;base64,${List<String>.filled(35000, 'B').join()}'],
    );
    final original = CustodyCard(
      id: 'custody-card-roundtrip-001',
      cardNumber: 'C-ROUND-001',
      employeeName: 'موظف اختبار',
      nationalId: 'NID-001',
      jobTitle: 'مهندس',
      directorate: 'المديرية العامة',
      workCenter: 'مركز العمل',
      department: 'تقنية المعلومات',
      division: 'الشبكات',
      officeOrCenter: 'المكتب 1',
      creationDate: '2026-12-07',
      items: [originalItem],
      employeeSignature: 'توقيع الموظف',
      deliveryOfficerSignature: 'توقيع المسلم',
      deptHeadSignature: 'توقيع الرئيس',
      warehouseKeeperSignature: 'توقيع أمين المستودع',
      adminEndorsement: 'مصادق',
      endorsementDate: '2026-12-07',
      status: 'active',
      notes: 'ملاحظات البطاقة',
      createdAt: '2026-12-07T09:00:00',
      updatedAt: '2026-12-07T09:30:00',
      createdBy: 'admin-test-001',
    );

    final bytes = ExcelService().buildCustodyCardsWorkbookBytes([original]);
    final imported = ExcelService().importCustodyCardsFromBytes(bytes);

    expect(imported.success, isTrue);
    expect(imported.items, hasLength(1));
    final card = imported.items.single;
    expect(card.id, original.id);
    expect(card.cardNumber, original.cardNumber);
    expect(card.employeeName, original.employeeName);
    expect(card.nationalId, original.nationalId);
    expect(card.jobTitle, original.jobTitle);
    expect(card.directorate, original.directorate);
    expect(card.department, original.department);
    expect(card.division, original.division);
    expect(card.officeOrCenter, original.officeOrCenter);
    expect(card.workCenter, original.workCenter);
    expect(card.creationDate, original.creationDate);
    expect(card.employeeSignature, original.employeeSignature);
    expect(card.deliveryOfficerSignature, original.deliveryOfficerSignature);
    expect(card.deptHeadSignature, original.deptHeadSignature);
    expect(card.warehouseKeeperSignature, original.warehouseKeeperSignature);
    expect(card.adminEndorsement, original.adminEndorsement);
    expect(card.endorsementDate, original.endorsementDate);
    expect(card.notes, original.notes);
    expect(card.createdAt, original.createdAt);
    expect(card.updatedAt, original.updatedAt);
    expect(card.createdBy, original.createdBy);
    expect(card.items, hasLength(1));
    final item = card.items.single;
    expect(item.id, originalItem.id);
    expect(item.no, originalItem.no);
    expect(item.name, originalItem.name);
    expect(item.description, originalItem.description);
    expect(item.unit, originalItem.unit);
    expect(item.quantity, originalItem.quantity);
    expect(item.serialNumber, originalItem.serialNumber);
    expect(item.barcode, originalItem.barcode);
    expect(item.itemCode, originalItem.itemCode);
    expect(item.receiptDetails, originalItem.receiptDetails);
    expect(item.receiptDate, originalItem.receiptDate);
    expect(item.returnDetails, originalItem.returnDetails);
    expect(item.returnDate, originalItem.returnDate);
    expect(item.balance, originalItem.balance);
    expect(item.notes, originalItem.notes);
    expect(item.deviceId, originalItem.deviceId);
    expect(item.imageUrls, originalItem.imageUrls);
  });


  group('Phone and network standalone Excel round-trip', () {
    test('preserves phone directory IDs, PBX details and inactive status', () {
      final original = PhoneDirectoryEntry(
        id: 'phone-roundtrip-001',
        phoneNumber: '+44 20 7946 0958',
        employeeName: 'موظف الشبكات',
        department: 'تقنية المعلومات',
        officeLocation: 'الطابق الثاني',
        pbxPortNumber: 'PBX-204',
        pointNumber: 'P-204',
        status: 'inactive',
        notes: 'هاتف احتياطي',
      );

      final bytes = ExcelService().buildPhonesWorkbookBytes([original]);
      final imported = ExcelService().importPhonesFromBytes(bytes);

      expect(imported.success, isTrue);
      expect(imported.items, hasLength(1));
      final phone = imported.items.single;
      expect(phone.id, original.id);
      expect(phone.phoneNumber, original.phoneNumber);
      expect(phone.employeeName, original.employeeName);
      expect(phone.department, original.department);
      expect(phone.officeLocation, original.officeLocation);
      expect(phone.pbxPortNumber, original.pbxPortNumber);
      expect(phone.pointNumber, original.pointNumber);
      expect(phone.status, original.status);
      expect(phone.notes, original.notes);
    });

    test('preserves network IDs, optional addressing fields and degraded status', () {
      final original = TelecomNetworkInfo(
        id: 'network-roundtrip-001',
        name: 'شبكة المختبر',
        type: 'LAN',
        ipRange: '192.168.40.0/24',
        gateway: '192.168.40.1',
        bandwidth: '1 Gbps',
        frequency: '5 GHz',
        location: 'الطابق الثالث',
        status: 'degraded',
        notes: 'اختبار جودة الاتصال',
      );

      final bytes = ExcelService().buildNetworksWorkbookBytes([original]);
      final imported = ExcelService().importNetworksFromBytes(bytes);

      expect(imported.success, isTrue);
      expect(imported.items, hasLength(1));
      final network = imported.items.single;
      expect(network.id, original.id);
      expect(network.name, original.name);
      expect(network.type, original.type);
      expect(network.ipRange, original.ipRange);
      expect(network.gateway, original.gateway);
      expect(network.bandwidth, original.bandwidth);
      expect(network.frequency, original.frequency);
      expect(network.location, original.location);
      expect(network.status, original.status);
      expect(network.notes, original.notes);
    });

    test('creates valid standalone workbooks for empty phone and network lists', () {
      final service = ExcelService();
      final phones = Excel.decodeBytes(service.buildPhonesWorkbookBytes([]));
      final networks = Excel.decodeBytes(service.buildNetworksWorkbookBytes([]));

      expect(phones.tables['دليل الهواتف'], isNotNull);
      expect(phones.tables['دليل الهواتف']!.maxRows, 1);
      expect(networks.tables['الشبكات'], isNotNull);
      expect(networks.tables['الشبكات']!.maxRows, 1);
    });
  });


  group('Network switch Excel export round-trip', () {
    test('exports and reimports switch identities, ports, and device references', () {
      final original = [
        {
          'id': 'switch-export-001',
          'switchNumber': 'SW-EXPORT-01',
          'name': 'سويتش الطابق الأول',
          'model': 'Cisco C9200',
          'location': 'الطابق الأول',
          'portsCount': 24,
          'status': 'active',
          'portMappings': [
            {
              'portNumber': '01',
              'pointNumber': 'P-101',
              'officeLocation': 'مكتب الشبكات',
              'deviceId': 'device-export-101',
              'connectedDevice': 'حاسوب الإدارة',
              'serialNumber': 'SN-EXPORT-101',
              'ipAddress': '10.10.1.10',
              'connectionType': 'internal',
              'deviceDescription': 'حاسوب مكتبي',
              'notes': 'منفذ أساسي',
            },
            {
              'portNumber': '02',
              'pointNumber': 'P-102',
              'officeLocation': 'مكتب المدير',
              'deviceId': 'device-export-102',
              'connectedDevice': 'حاسوب المدير',
              'serialNumber': 'SN-EXPORT-102',
              'ipAddress': '10.10.1.11',
              'connectionType': 'external',
              'deviceDescription': 'حاسوب محمول',
              'notes': 'اتصال إنترنت',
            },
          ],
        },
        {
          'id': 'switch-export-002',
          'switchNumber': 'SW-EXPORT-02',
          'name': 'سويتش الطابق الثاني',
          'model': 'HP 1920',
          'location': 'الطابق الثاني',
          'portsCount': 16,
          'status': 'active',
          'portMappings': <Map<String, dynamic>>[],
        },
      ];

      final bytes = ExcelService().buildNetworkSwitchesWorkbookBytes(original);
      final imported = ExcelService().importNetworkSwitchesFromBytes(bytes);

      expect(imported.success, isTrue);
      expect(imported.items, hasLength(2));
      final first = imported.items.firstWhere((item) => item['id'] == 'switch-export-001');
      expect(first['switchNumber'], 'SW-EXPORT-01');
      expect(first['model'], 'Cisco C9200');
      expect(first['location'], 'الطابق الأول');
      expect(first['portsCount'], 24);
      final ports = first['portMappings'] as List<Map<String, dynamic>>;
      expect(ports, hasLength(2));
      expect(ports[0]['deviceId'], 'device-export-101');
      expect(ports[0]['serialNumber'], 'SN-EXPORT-101');
      expect(ports[0]['ipAddress'], '10.10.1.10');
      expect(ports[0]['connectionType'], 'internal');
      expect(ports[0]['notes'], 'منفذ أساسي');
      expect(ports[1]['deviceId'], 'device-export-102');
      expect(ports[1]['connectionType'], 'external');

      final second = imported.items.firstWhere((item) => item['id'] == 'switch-export-002');
      expect(second['portsCount'], 16);
      expect(second['portMappings'], isEmpty);
    });

    test('exports legacy snake_case switch ports even when current alias is empty', () {
      final bytes = ExcelService().buildNetworkSwitchesWorkbookBytes([
        {
          'id': 'legacy-switch-001',
          'switch_number': 'SW-LEGACY-01',
          'name': 'سويتش قديم',
          'model': 'Cisco 2960',
          'location': 'الطابق الثالث',
          'ports_count': 24,
          'portMappings': <Map<String, dynamic>>[],
          'port_mappings': [
            {
              'port_number': '7',
              'point_number': 'P-307',
              'office_location': 'مكتب الاتصالات',
              'device_id': 'legacy-device-7',
              'connected_device': 'حاسوب قديم',
              'serial_number': 'SN-LEGACY-7',
              'ip_address': '10.30.0.7',
              'connection_type': 'external',
              'device_description': 'حاسوب مكتبي',
              'port_notes': 'رابط قديم محفوظ',
            },
          ],
        },
      ]);
      final sheet = Excel.decodeBytes(bytes).tables['السويتشات والمنافذ']!;

      expect(sheet.maxRows, 2);
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 1)).value.toString(), 'SW-LEGACY-01');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: 1)).value.toString(), 'الطابق الثالث');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 7, rowIndex: 1)).value.toString(), '7');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: 1)).value.toString(), 'P-307');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 9, rowIndex: 1)).value.toString(), 'مكتب الاتصالات');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 10, rowIndex: 1)).value.toString(), 'legacy-device-7');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 11, rowIndex: 1)).value.toString(), 'حاسوب قديم');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 12, rowIndex: 1)).value.toString(), 'SN-LEGACY-7');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 1)).value.toString(), '10.30.0.7');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 14, rowIndex: 1)).value.toString(), 'إنترنت خارجي');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 15, rowIndex: 1)).value.toString(), 'حاسوب مكتبي');
      expect(sheet.cell(CellIndex.indexByColumnRow(columnIndex: 16, rowIndex: 1)).value.toString(), 'رابط قديم محفوظ');
    });

    test('creates a valid standalone workbook when there are no switches', () {
      final workbook = Excel.decodeBytes(
        ExcelService().buildNetworkSwitchesWorkbookBytes([]),
      );
      expect(workbook.tables['السويتشات والمنافذ'], isNotNull);
      expect(workbook.tables['السويتشات والمنافذ']!.maxRows, 1);
    });
  });

  group('Network switch and port import integrity', () {
    test('groups multiple port rows under the same switch and preserves links', () {
      final workbook = Excel.createExcel();
      workbook.delete('Sheet1');
      final sheet = workbook['السويتشات والمنافذ'];
      final headers = [
        'معرّف السجل', 'رقم السويتش', 'اسم السويتش', 'الموديل',
        'الموقع / الطابق', 'عدد المنافذ', 'حالة السويتش', 'رقم المنفذ',
        'رقم النقطة', 'المكتب / الموقع', 'معرّف الجهاز', 'اسم الجهاز',
        'الرقم التسلسلي', 'IP', 'نوع الاتصال', 'وصف الجهاز', 'ملاحظات المنفذ',
      ];
      for (var column = 0; column < headers.length; column++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
            TextCellValue(headers[column]);
      }

      final rows = [
        [
          'switch-stable-01', 'SW-01', 'سويتش الطابق الأول', 'Cisco C9200',
          'الطابق الأول', '24', 'active', '01', 'P-101', 'مكتب الشبكات',
          'device-101', 'حاسوب الإدارة', 'SN-101', '10.10.1.10',
          'داخلي', 'حاسوب مكتبي', 'منفذ الإدارة',
        ],
        [
          'switch-stable-01', 'SW-01', 'سويتش الطابق الأول', 'Cisco C9200',
          'الطابق الأول', '24', 'active', '02', 'P-102', 'مكتب المدير',
          'device-102', 'حاسوب المدير', 'SN-102', '10.10.1.11',
          'خارجي', 'حاسوب مكتبي', 'منفذ المدير',
        ],
        [
          'switch-stable-02', 'SW-02', 'سويتش الطابق الثاني', 'HP 1920',
          'الطابق الثاني', '16', 'active', '01', 'P-201', 'المكتب الفني',
          'device-201', 'حاسوب فني', 'SN-201', '10.10.2.10',
          'داخلي', 'حاسوب مكتبي', 'منفذ فني',
        ],
      ];
      for (var row = 0; row < rows.length; row++) {
        for (var column = 0; column < rows[row].length; column++) {
          sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row + 1)).value =
              TextCellValue(rows[row][column]);
        }
      }

      final result = ExcelService().importNetworkSwitchesFromBytes(
        Uint8List.fromList(workbook.encode()!),
      );

      expect(result.success, isTrue);
      expect(result.items, hasLength(2));

      final first = result.items.firstWhere((item) => item['id'] == 'switch-stable-01');
      expect(first['switchNumber'], 'SW-01');
      expect(first['model'], 'Cisco C9200');
      expect(first['location'], 'الطابق الأول');
      expect(first['portsCount'], 24);
      final firstPorts = first['portMappings'] as List<Map<String, dynamic>>;
      expect(firstPorts, hasLength(2));
      expect(firstPorts[0]['portNumber'], '01');
      expect(firstPorts[0]['deviceId'], 'device-101');
      expect(firstPorts[0]['serialNumber'], 'SN-101');
      expect(firstPorts[0]['ipAddress'], '10.10.1.10');
      expect(firstPorts[0]['connectionType'], 'internal');
      expect(firstPorts[1]['portNumber'], '02');
      expect(firstPorts[1]['deviceId'], 'device-102');
      expect(firstPorts[1]['connectionType'], 'external');

      final second = result.items.firstWhere((item) => item['id'] == 'switch-stable-02');
      expect(second['portMappings'], hasLength(1));
      expect((second['portMappings'] as List<Map<String, dynamic>>).single['pointNumber'], 'P-201');
    });

    test('rejects a workbook without the switch and ports sheet', () {
      final workbook = Excel.createExcel();
      final bytes = Uint8List.fromList(workbook.encode()!);
      final result = ExcelService().importNetworkSwitchesFromBytes(bytes);

      expect(result.success, isFalse);
      expect(result.items, isEmpty);
    });
  });

}
