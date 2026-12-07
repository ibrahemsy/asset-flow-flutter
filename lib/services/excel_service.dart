import 'dart:convert';
import 'dart:typed_data';
import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';

class ExcelService {
  static final ExcelService _instance = ExcelService._internal();
  factory ExcelService() => _instance;
  ExcelService._internal();

  // ============================================================
  // تصدير Excel
  // ============================================================

  /// تصدير قائمة أجهزة إلى ملف Excel
  Uint8List buildDevicesWorkbookBytes(List<Device> devices) {
    final excel = Excel.createExcel();
    final sheet = excel['سجل الأجهزة'];
    excel.delete('Sheet1');

    // العنوان
    final headers = [
      'معرّف السجل',
      'م',
      'اسم الجهاز',
      'التصنيف',
      'الشركة المصنعة',
      'الطراز',
      'الرقم التسلسلي',
      'الباركود',
      'رقم العهدة / المالي',
      'المعالج CPU',
      'الذاكرة RAM',
      'التخزين Storage',
      'الحالة الفنية',
      'حالة التواجد',
      'الموقع / القسم',
      'الموظف المسؤول',
      'تاريخ الشراء',
      'المورد',
      'تاريخ التسليم',
      'ملاحظات',
      'نوع الهيكل',
      'كابلات الشبكة',
      'عنوان IP',
      'عنوان MAC',
      'عدد المنافذ',
      'تعيين المنافذ JSON',
      'القسم / المحطة المسند إليها',
      'نهاية الضمان',
      'تم التحقق',
      'تم التحقق بواسطة',
      'تاريخ الإنشاء',
      'تاريخ آخر تحديث',
    ];
    for (var i = 0; i < headers.length; i++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value = TextCellValue(headers[i]);
    }

    for (var i = 0; i < devices.length; i++) {
      final d = devices[i];
      final row = i + 1;
      final values = [
        d.id,
        i + 1,
        d.name,
        d.category.labelAr,
        d.manufacturer,
        d.model,
        d.serialNumber,
        d.barcode,
        d.assetNumber,
        d.cpu ?? '',
        d.ram ?? '',
        d.storage ?? '',
        d.condition.labelAr,
        d.status.labelAr,
        d.location,
        d.assignedEmployee ?? '',
        d.purchaseDate,
        d.supplier,
        d.deliveryDate ?? '',
        d.notes ?? '',
        d.caseType ?? '',
        d.networkCables ?? '',
        d.ipAddress ?? '',
        d.macAddress ?? '',
        d.portsCount?.toString() ?? '',
        jsonEncode(d.portMappings?.map((mapping) => mapping.toMap()).toList() ?? []),
        d.assignedStationOrDept ?? '',
        d.warrantyEnd ?? '',
        d.isVerified == null ? '' : (d.isVerified! ? 'true' : 'false'),
        d.verifiedBy ?? '',
        d.createdAt,
        d.updatedAt,
      ];
      for (var c = 0; c < values.length; c++) {
        final v = values[c];
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: row)).value =
            v is int ? IntCellValue(v) : TextCellValue(v.toString());
      }
    }

    // المرفقات تحفظ في ورقة منفصلة ومقسمة إلى أجزاء لتفادي حد طول خلية Excel.
    final attachmentSheet = excel['مرفقات الأجهزة'];
    final attachmentHeaders = [
      'معرّف الجهاز', 'معرّف المرفق', 'اسم الملف', 'نوع الملف',
      'تاريخ الرفع', 'رقم الجزء', 'عدد الأجزاء', 'بيانات المرفق',
    ];
    for (var column = 0; column < attachmentHeaders.length; column++) {
      attachmentSheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
          TextCellValue(attachmentHeaders[column]);
    }
    var attachmentRow = 1;
    const attachmentChunkSize = 28000;
    for (final device in devices) {
      for (final attachment in device.attachments) {
        final data = attachment.dataUrl;
        final chunkCount = data.isEmpty ? 1 : (data.length / attachmentChunkSize).ceil();
        for (var chunkIndex = 0; chunkIndex < chunkCount; chunkIndex++) {
          final start = chunkIndex * attachmentChunkSize;
          final end = (start + attachmentChunkSize).clamp(0, data.length);
          final chunk = data.isEmpty ? '' : data.substring(start, end);
          final values = [
            device.id, attachment.id, attachment.name, attachment.type,
            attachment.uploadedAt, (chunkIndex + 1).toString(),
            chunkCount.toString(), chunk,
          ];
          for (var column = 0; column < values.length; column++) {
            attachmentSheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: attachmentRow)).value =
                TextCellValue(values[column]);
          }
          attachmentRow++;
        }
      }
    }

    final bytes = excel.encode();
    if (bytes == null) throw StateError('تعذر إنشاء ملف الأجهزة');
    return Uint8List.fromList(bytes);
  }

  /// تصدير الأجهزة من مصنف تم بناؤه واختباره في الذاكرة.
  Future<String?> exportDevices(List<Device> devices, {String? filename}) async {
    final bytes = buildDevicesWorkbookBytes(devices);
    return _saveAndShare(
      Excel.decodeBytes(bytes),
      filename ?? 'تقرير_الأجهزة_${_dateStamp()}.xlsx',
    );
  }

  /// بناء مصنف بطاقات العهدة في الذاكرة مع الحفاظ على روابط الأجهزة.
  Uint8List buildCustodyCardsWorkbookBytes(List<CustodyCard> cards) {
    final excel = Excel.createExcel();
    final sheet = excel['بطاقات العهدة'];
    excel.delete('Sheet1');

    final headers = [
      'معرّف السجل',
      'رقم البطاقة',
      'اسم الموظف',
      'رقم الهوية',
      'الصفة الوظيفية',
      'المديرية',
      'الدائرة',
      'الشعبة',
      'المكتب',
      'مركز العمل',
      'تاريخ الإنشاء',
      'عدد المواد',
      'الحالة',
      'المصادقة الإدارية',
      'تاريخ المصادقة',
      'توقيع الموظف',
      'توقيع مسؤول التسليم',
      'توقيع رئيس الدائرة',
      'توقيع أمين المستودع',
      'ملاحظات',
      'وقت إنشاء السجل',
      'تاريخ آخر تحديث',
      'أنشئ بواسطة',
    ];
    for (var i = 0; i < headers.length; i++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value = TextCellValue(headers[i]);
    }

    for (var i = 0; i < cards.length; i++) {
      final c = cards[i];
      final row = i + 1;
      final values = [
        c.id,
        c.cardNumber,
        c.employeeName,
        c.nationalId,
        c.jobTitle,
        c.directorate,
        c.department,
        c.division,
        c.officeOrCenter,
        c.workCenter,
        c.creationDate,
        c.items.length.toString(),
        c.status == 'active' ? 'نشطة' : (c.status == 'archived' ? 'مؤرشفة' : c.status),
        c.adminEndorsement,
        c.endorsementDate,
        c.employeeSignature,
        c.deliveryOfficerSignature,
        c.deptHeadSignature,
        c.warehouseKeeperSignature,
        c.notes ?? '',
        c.createdAt,
        c.updatedAt,
        c.createdBy ?? '',
      ];
      for (var col = 0; col < values.length; col++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row)).value =
            TextCellValue(values[col]);
      }
    }

    // ورقة تفاصيل المواد
    final itemsSheet = excel['تفاصيل مواد العهدة'];
    final itemHeaders = [
      'معرّف المادة',
      'رقم البطاقة',
      'اسم الموظف',
      'م',
      'اسم المادة',
      'الوصف',
      'الوحدة',
      'الكمية',
      'الرقم التسلسلي',
      'الباركود',
      'رمز المادة',
      'الرصيد',
      'تفاصيل الاستلام',
      'تاريخ الاستلام',
      'تفاصيل الإرجاع',
      'تاريخ الإرجاع',
      'ملاحظات',
      'معرّف الجهاز',
    ];
    for (var i = 0; i < itemHeaders.length; i++) {
      itemsSheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(itemHeaders[i]);
    }
    var itemRow = 1;
    for (final c in cards) {
      for (final item in c.items) {
        final values = [
          item.id,
          c.cardNumber,
          c.employeeName,
          item.no.toString(),
          item.name,
          item.description,
          item.unit,
          item.quantity.toString(),
          item.serialNumber,
          item.barcode,
          item.itemCode,
          item.balance.toString(),
          item.receiptDetails,
          item.receiptDate,
          item.returnDetails,
          item.returnDate,
          item.notes,
          item.deviceId ?? '',
        ];
        for (var col = 0; col < values.length; col++) {
          itemsSheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: itemRow)).value =
              TextCellValue(values[col]);
        }
        itemRow++;
      }
    }

    // صور مواد العهدة قد تكون data URLs كبيرة؛ تحفظ مجزأة في ورقة مستقلة.
    final imagesSheet = excel['صور مواد العهدة'];
    final imageHeaders = ['معرّف المادة', 'رقم الجزء', 'عدد الأجزاء', 'بيانات الصورة'];
    for (var column = 0; column < imageHeaders.length; column++) {
      imagesSheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
          TextCellValue(imageHeaders[column]);
    }
    var imageRow = 1;
    const imageChunkSize = 28000;
    for (final card in cards) {
      for (final item in card.items) {
        for (final imageUrl in item.imageUrls) {
          final chunkCount = imageUrl.isEmpty ? 1 : (imageUrl.length / imageChunkSize).ceil();
          for (var chunkIndex = 0; chunkIndex < chunkCount; chunkIndex++) {
            final start = chunkIndex * imageChunkSize;
            final end = (start + imageChunkSize).clamp(0, imageUrl.length);
            final values = [
              item.id, (chunkIndex + 1).toString(), chunkCount.toString(),
              imageUrl.isEmpty ? '' : imageUrl.substring(start, end),
            ];
            for (var column = 0; column < values.length; column++) {
              imagesSheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: imageRow)).value =
                  TextCellValue(values[column]);
            }
            imageRow++;
          }
        }
      }
    }

    final bytes = excel.encode();
    if (bytes == null) throw StateError('تعذر إنشاء ملف بطاقات العهدة');
    return Uint8List.fromList(bytes);
  }


  /// تصدير بطاقات العهدة مع الحفاظ على معرفات الأجهزة المرتبطة بموادها.
  Future<String?> exportCustodyCards(List<CustodyCard> cards, {String? filename}) async {
    final bytes = buildCustodyCardsWorkbookBytes(cards);
    return _saveAndShare(
      Excel.decodeBytes(bytes),
      filename ?? 'تقرير_بطاقات_العهدة_${_dateStamp()}.xlsx',
    );
  }

  /// إنشاء مصنف الحركات محلياً مع الحفاظ على معرف الجهاز المرتبط.
  Uint8List buildMovementsWorkbookBytes(List<Movement> movements) {
    final excel = Excel.createExcel();
    final sheet = excel['سجل الحركات'];
    excel.delete('Sheet1');

    final headers = [
      'معرّف السجل',
      'معرّف الجهاز',
      'رقم السند',
      'نوع الحركة',
      'اسم الجهاز',
      'الرقم التسلسلي',
      'الباركود',
      'من',
      'إلى',
      'المنفذ',
      'التاريخ',
      'السبب',
      'ملاحظات',
    ];
    for (var i = 0; i < headers.length; i++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(headers[i]);
    }

    for (var i = 0; i < movements.length; i++) {
      final movement = movements[i];
      final values = [
        movement.id,
        movement.deviceId,
        movement.referenceNumber,
        movement.type.labelAr,
        movement.deviceName,
        movement.serialNumber,
        movement.barcode ?? '',
        movement.fromEntity,
        movement.toEntity,
        movement.executorName,
        movement.date,
        movement.reason,
        movement.notes ?? '',
      ];
      for (var column = 0; column < values.length; column++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: i + 1)).value =
            TextCellValue(values[column]);
      }
    }

    final bytes = excel.encode();
    if (bytes == null) throw StateError('تعذر إنشاء ملف الحركات');
    return Uint8List.fromList(bytes);
  }

  /// تصدير الحركات مع الاحتفاظ بمعرف الجهاز حتى يمكن استيراد الربط لاحقاً.
  Future<String?> exportMovements(List<Movement> movements, {String? filename}) async {
    final bytes = buildMovementsWorkbookBytes(movements);
    return _saveAndShare(
      Excel.decodeBytes(bytes),
      filename ?? 'تقرير_الحركات_${_dateStamp()}.xlsx',
    );
  }

  /// بناء مصنف بلاغات الصيانة في الذاكرة لاختبار دورة التصدير والاستيراد.
  Uint8List buildMaintenanceWorkbookBytes(List<MaintenanceTicket> tickets) {
    final excel = Excel.createExcel();
    final sheet = excel['بلاغات الصيانة'];
    excel.delete('Sheet1');

    final headers = [
      'معرّف السجل', 'رقم البلاغ', 'معرّف الجهاز', 'اسم الجهاز',
      'الرقم التسلسلي', 'الباركود', 'وصف العطل', 'القسم / المكتب',
      'تاريخ البلاغ', 'الأولوية', 'الفني المكلف', 'الإجراءات المتخذة',
      'قطع الغيار', 'تاريخ الإصلاح', 'الحالة', 'تاريخ الإنشاء',
    ];
    for (var column = 0; column < headers.length; column++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
          TextCellValue(headers[column]);
    }

    for (var row = 0; row < tickets.length; row++) {
      final ticket = tickets[row];
      final values = [
        ticket.id, ticket.ticketNumber, ticket.deviceId ?? '', ticket.deviceName,
        ticket.serialNumber ?? '', ticket.barcode ?? '', ticket.faultDescription,
        ticket.stationOrDept, ticket.reportDate, ticket.priority.labelAr,
        ticket.assignedTech, ticket.actionsTaken, ticket.sparePartsUsed,
        ticket.resolutionDate ?? '', ticket.status.labelAr, ticket.createdAt,
      ];
      for (var column = 0; column < values.length; column++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row + 1)).value =
            TextCellValue(values[column]);
      }
    }

    final bytes = excel.encode();
    if (bytes == null) throw StateError('تعذر إنشاء ملف بلاغات الصيانة');
    return Uint8List.fromList(bytes);
  }

  /// تصدير بلاغات الصيانة
  Future<String?> exportTickets(List<MaintenanceTicket> tickets, {String? filename}) async {
    final bytes = buildMaintenanceWorkbookBytes(tickets);
    return _saveAndShare(
      Excel.decodeBytes(bytes),
      filename ?? 'تقرير_الصيانة_${_dateStamp()}.xlsx',
    );
  }

  /// بناء مصنف مستقل لدليل الهواتف مع الحفاظ على المعرّفات.
  Uint8List buildPhonesWorkbookBytes(List<PhoneDirectoryEntry> phones) {
    final excel = Excel.createExcel();
    final sheet = excel['دليل الهواتف'];
    excel.delete('Sheet1');
    final headers = [
      'معرّف السجل', 'الرقم', 'الموظف', 'القسم', 'المكتب',
      'منفذ PBX', 'رقم النقطة', 'الحالة', 'ملاحظات',
    ];
    for (var column = 0; column < headers.length; column++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
          TextCellValue(headers[column]);
    }
    for (var row = 0; row < phones.length; row++) {
      final phone = phones[row];
      final values = [
        phone.id, phone.phoneNumber, phone.employeeName, phone.department,
        phone.officeLocation, phone.pbxPortNumber, phone.pointNumber ?? '',
        phone.status, phone.notes ?? '',
      ];
      for (var column = 0; column < values.length; column++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row + 1)).value =
            TextCellValue(values[column]);
      }
    }
    final bytes = excel.encode();
    if (bytes == null) throw StateError('تعذر إنشاء ملف دليل الهواتف');
    return Uint8List.fromList(bytes);
  }

  /// بناء مصنف مستقل للشبكات مع الحفاظ على المعرّفات والحقول الاختيارية.
  Uint8List buildNetworksWorkbookBytes(List<TelecomNetworkInfo> networks) {
    final excel = Excel.createExcel();
    final sheet = excel['الشبكات'];
    excel.delete('Sheet1');
    final headers = [
      'معرّف السجل', 'الاسم', 'النوع', 'نطاق IP', 'البوابة',
      'عرض النطاق', 'التردد', 'الموقع', 'الحالة', 'ملاحظات',
    ];
    for (var column = 0; column < headers.length; column++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
          TextCellValue(headers[column]);
    }
    for (var row = 0; row < networks.length; row++) {
      final network = networks[row];
      final values = [
        network.id, network.name, network.type, network.ipRange ?? '',
        network.gateway ?? '', network.bandwidth ?? '', network.frequency ?? '',
        network.location, network.status, network.notes ?? '',
      ];
      for (var column = 0; column < values.length; column++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row + 1)).value =
            TextCellValue(values[column]);
      }
    }
    final bytes = excel.encode();
    if (bytes == null) throw StateError('تعذر إنشاء ملف الشبكات');
    return Uint8List.fromList(bytes);
  }

  /// تصدير دليل الهواتف إلى ملف مستقل.
  Future<String?> exportPhones(
    List<PhoneDirectoryEntry> phones, {
    String? filename,
  }) async {
    final bytes = buildPhonesWorkbookBytes(phones);
    return _saveAndShare(
      Excel.decodeBytes(bytes),
      filename ?? 'دليل_الهواتف_${_dateStamp()}.xlsx',
    );
  }

  /// تصدير سجل الشبكات إلى ملف مستقل.
  Future<String?> exportNetworks(
    List<TelecomNetworkInfo> networks, {
    String? filename,
  }) async {
    final bytes = buildNetworksWorkbookBytes(networks);
    return _saveAndShare(
      Excel.decodeBytes(bytes),
      filename ?? 'سجل_الشبكات_${_dateStamp()}.xlsx',
    );
  }

  /// بناء مصنف مستقل للسويتشات ومنافذها مع الحفاظ على معرفات الربط.
  Uint8List buildNetworkSwitchesWorkbookBytes(
    List<Map<String, dynamic>> networkSwitches, {
    List<Device> devices = const [],
  }) {
    final excel = Excel.createExcel();
    final sheet = excel['السويتشات والمنافذ'];
    excel.delete('Sheet1');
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
    final deviceById = {for (final device in devices) device.id: device};
    var row = 1;
    for (final networkSwitch in networkSwitches) {
      final currentMappings = networkSwitch['portMappings'];
      final legacyMappings = networkSwitch['port_mappings'];
      // Prefer a populated current list, but do not let an empty current
      // alias hide historical snake_case port assignments.
      final rawMappings = currentMappings is List && currentMappings.isNotEmpty
          ? currentMappings
          : legacyMappings is List && legacyMappings.isNotEmpty
              ? legacyMappings
              : currentMappings ?? legacyMappings;
      final mappings = (rawMappings as List?)
              ?.whereType<Map>()
              .map((entry) => Map<String, dynamic>.from(entry))
              .toList() ??
          <Map<String, dynamic>>[];
      final rows = mappings.isEmpty ? <Map<String, dynamic>>[{}] : mappings;
      for (final mapping in rows) {
        final linked = deviceById[(mapping['deviceId'] ?? mapping['device_id'])?.toString()];
        final connectionType = (mapping['connectionType'] ?? mapping['connection_type'])?.toString() ?? 'internal';
        final connectionLabel = connectionType == 'external'
            ? 'إنترنت خارجي'
            : connectionType == 'other'
                ? 'اتصال آخر'
                : 'شبكة داخلية / خادم داخلي';
        final values = [
          (networkSwitch['id'] ?? '').toString(),
          (networkSwitch['switchNumber'] ?? networkSwitch['switch_number'] ?? '').toString(),
          (networkSwitch['name'] ?? '').toString(),
          (networkSwitch['model'] ?? '').toString(),
          (networkSwitch['location'] ?? networkSwitch['floor'] ?? '').toString(),
          (networkSwitch['portsCount'] ?? networkSwitch['ports_count'] ?? '').toString(),
          (networkSwitch['status'] ?? 'active').toString(),
          (mapping['portNumber'] ?? mapping['port_number'] ?? '').toString(),
          (mapping['pointNumber'] ?? mapping['point_number'] ?? '').toString(),
          (mapping['officeLocation'] ?? mapping['office_location'] ?? '').toString(),
          (mapping['deviceId'] ?? mapping['device_id'] ?? '').toString(),
          linked?.name ?? (mapping['connectedDevice'] ?? mapping['connected_device'] ?? '').toString(),
          linked?.serialNumber ?? (mapping['serialNumber'] ?? mapping['serial_number'] ?? '').toString(),
          linked?.ipAddress ?? (mapping['ipAddress'] ?? mapping['ip_address'] ?? '').toString(),
          connectionLabel,
          (mapping['deviceDescription'] ?? mapping['device_description'] ?? mapping['connectedDevice'] ?? mapping['connected_device'] ?? '').toString(),
          (mapping['notes'] ?? mapping['port_notes'] ?? '').toString(),
        ];
        for (var column = 0; column < values.length; column++) {
          sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row)).value =
              TextCellValue(values[column]);
        }
        row++;
      }
    }
    final bytes = excel.encode();
    if (bytes == null) throw StateError('تعذر إنشاء ملف السويتشات والمنافذ');
    return Uint8List.fromList(bytes);
  }

  /// تصدير سجل السويتشات ومنافذها إلى ملف مستقل.
  Future<String?> exportNetworkSwitches(
    List<Map<String, dynamic>> networkSwitches, {
    List<Device> devices = const [],
    String? filename,
  }) async {
    final bytes = buildNetworkSwitchesWorkbookBytes(
      networkSwitches,
      devices: devices,
    );
    return _saveAndShare(
      Excel.decodeBytes(bytes),
      filename ?? 'تقرير_السويتشات_والمنافذ_${_dateStamp()}.xlsx',
    );
  }

  /// تصدير تقرير شامل (عدة أوراق)
  Future<String?> exportFullReport({
    required List<Device> devices,
    required List<CustodyCard> cards,
    required List<Movement> movements,
    required List<MaintenanceTicket> tickets,
    required List<PhoneDirectoryEntry> phones,
    required List<TelecomNetworkInfo> networks,
    required List<Map<String, dynamic>> networkSwitches,
  }) async {
    final excel = Excel.createExcel();
    excel.delete('Sheet1');

    // --- الأجهزة ---
    final devSheet = excel['الأجهزة'];
    final devHeaders = [
      'معرّف السجل', 'م', 'اسم الجهاز', 'التصنيف', 'الشركة', 'الطراز', 'الرقم التسلسلي',
      'الباركود', 'رقم العهدة', 'المعالج CPU', 'الذاكرة RAM', 'التخزين Storage',
      'الحالة الفنية', 'حالة التواجد', 'الموقع', 'الموظف', 'تاريخ الشراء',
      'المورد', 'تاريخ التسليم', 'ملاحظات', 'نوع الهيكل', 'كابلات الشبكة',
      'عنوان IP', 'عنوان MAC', 'عدد المنافذ', 'تعيين المنافذ JSON',
      'القسم / المحطة المسند إليها', 'نهاية الضمان', 'تم التحقق',
      'تم التحقق بواسطة', 'تاريخ الإنشاء', 'تاريخ آخر تحديث',
    ];
    for (var i = 0; i < devHeaders.length; i++) {
      devSheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(devHeaders[i]);
    }
    for (var i = 0; i < devices.length; i++) {
      final d = devices[i];
      final vals = [
        d.id, '${i + 1}', d.name, d.category.labelAr, d.manufacturer, d.model,
        d.serialNumber, d.barcode, d.assetNumber, d.cpu ?? '', d.ram ?? '',
        d.storage ?? '', d.condition.labelAr, d.status.labelAr, d.location,
        d.assignedEmployee ?? '', d.purchaseDate, d.supplier, d.deliveryDate ?? '',
        d.notes ?? '', d.caseType ?? '', d.networkCables ?? '', d.ipAddress ?? '',
        d.macAddress ?? '', d.portsCount?.toString() ?? '',
        jsonEncode(d.portMappings?.map((mapping) => mapping.toMap()).toList() ?? []),
        d.assignedStationOrDept ?? '', d.warrantyEnd ?? '',
        d.isVerified == null ? '' : (d.isVerified! ? 'true' : 'false'),
        d.verifiedBy ?? '', d.createdAt, d.updatedAt,
      ];
      for (var c = 0; c < vals.length; c++) {
        devSheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: i + 1)).value =
            TextCellValue(vals[c]);
      }
    }

    // --- العهدة ---
    final cardSheet = excel['بطاقات العهدة'];
    final cardHeaders = [
      'معرّف السجل', 'رقم البطاقة', 'اسم الموظف', 'رقم الهوية', 'الوظيفة', 'المديرية', 'الدائرة',
      'الشعبة', 'المكتب', 'مركز العمل', 'تاريخ الإنشاء', 'عدد المواد',
      'الحالة', 'المصادقة الإدارية', 'تاريخ المصادقة', 'توقيع الموظف',
      'توقيع مسؤول التسليم', 'توقيع رئيس الدائرة', 'توقيع أمين المستودع', 'ملاحظات',
    ];
    for (var i = 0; i < cardHeaders.length; i++) {
      cardSheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(cardHeaders[i]);
    }
    for (var i = 0; i < cards.length; i++) {
      final c = cards[i];
      final vals = [
        c.id, c.cardNumber, c.employeeName, c.nationalId, c.jobTitle, c.directorate, c.department,
        c.division, c.officeOrCenter, c.workCenter, c.creationDate,
        '${c.items.length}', c.status, c.adminEndorsement, c.endorsementDate,
        c.employeeSignature, c.deliveryOfficerSignature, c.deptHeadSignature,
        c.warehouseKeeperSignature, c.notes ?? '',
      ];
      for (var col = 0; col < vals.length; col++) {
        cardSheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: i + 1)).value =
            TextCellValue(vals[col]);
      }
    }

    // --- تفاصيل مواد العهدة ---
    final cardItemsSheet = excel['تفاصيل مواد العهدة'];
    final cardItemHeaders = [
      'معرّف المادة', 'رقم البطاقة', 'اسم الموظف', 'م', 'اسم المادة', 'الوصف', 'الوحدة',
      'الكمية', 'الرقم التسلسلي', 'الباركود', 'رمز المادة', 'الرصيد',
      'تفاصيل الاستلام', 'تاريخ الاستلام', 'تفاصيل الإرجاع', 'تاريخ الإرجاع',
      'ملاحظات',
    ];
    for (var i = 0; i < cardItemHeaders.length; i++) {
      cardItemsSheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(cardItemHeaders[i]);
    }
    var cardItemRow = 1;
    for (final card in cards) {
      for (final item in card.items) {
        final values = [
          item.id, card.cardNumber, card.employeeName, item.no.toString(), item.name,
          item.description, item.unit, item.quantity.toString(), item.serialNumber,
          item.barcode, item.itemCode, item.balance.toString(), item.receiptDetails,
          item.receiptDate, item.returnDetails, item.returnDate, item.notes,
        ];
        for (var col = 0; col < values.length; col++) {
          cardItemsSheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: cardItemRow)).value =
              TextCellValue(values[col]);
        }
        cardItemRow++;
      }
    }

    // --- الحركات ---
    final movSheet = excel['الحركات'];
    final movHeaders = ['معرّف السجل', 'معرّف الجهاز', 'رقم السند', 'النوع', 'الجهاز', 'الرقم التسلسلي', 'الباركود', 'من', 'إلى', 'المنفذ', 'التاريخ', 'السبب', 'ملاحظات'];
    for (var i = 0; i < movHeaders.length; i++) {
      movSheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(movHeaders[i]);
    }
    for (var i = 0; i < movements.length; i++) {
      final m = movements[i];
      final vals = [m.id, m.deviceId, m.referenceNumber, m.type.labelAr, m.deviceName, m.serialNumber, m.barcode ?? '', m.fromEntity, m.toEntity, m.executorName, m.date, m.reason, m.notes ?? ''];
      for (var c = 0; c < vals.length; c++) {
        movSheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: i + 1)).value =
            TextCellValue(vals[c]);
      }
    }

    // --- الصيانة ---
    final tktSheet = excel['الصيانة'];
    final tktHeaders = [
      'معرّف السجل', 'رقم البلاغ', 'معرّف الجهاز', 'الجهاز', 'الرقم التسلسلي', 'الباركود',
      'وصف العطل', 'القسم / المكتب', 'تاريخ البلاغ', 'الأولوية', 'الفني المكلف',
      'الإجراءات المتخذة', 'قطع الغيار', 'تاريخ الإصلاح', 'الحالة', 'تاريخ الإنشاء',
    ];
    for (var i = 0; i < tktHeaders.length; i++) {
      tktSheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(tktHeaders[i]);
    }
    for (var i = 0; i < tickets.length; i++) {
      final t = tickets[i];
      final vals = [
        t.id, t.ticketNumber, t.deviceId ?? '', t.deviceName, t.serialNumber ?? '',
        t.barcode ?? '', t.faultDescription, t.stationOrDept, t.reportDate,
        t.priority.labelAr, t.assignedTech, t.actionsTaken, t.sparePartsUsed,
        t.resolutionDate ?? '', t.status.labelAr, t.createdAt,
      ];
      for (var c = 0; c < vals.length; c++) {
        tktSheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: i + 1)).value =
            TextCellValue(vals[c]);
      }
    }

    // --- الهواتف ---
    final phoneSheet = excel['دليل الهواتف'];
    final phoneHeaders = ['معرّف السجل', 'الرقم', 'الموظف', 'القسم', 'المكتب', 'منفذ PBX', 'رقم النقطة', 'الحالة', 'ملاحظات'];
    for (var i = 0; i < phoneHeaders.length; i++) {
      phoneSheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(phoneHeaders[i]);
    }
    for (var i = 0; i < phones.length; i++) {
      final p = phones[i];
      final vals = [p.id, p.phoneNumber, p.employeeName, p.department, p.officeLocation,
        p.pbxPortNumber, p.pointNumber ?? '', p.status, p.notes ?? ''];
      for (var c = 0; c < vals.length; c++) {
        phoneSheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: i + 1)).value =
            TextCellValue(vals[c]);
      }
    }

    // --- الشبكات ---
    final netSheet = excel['الشبكات'];
    final netHeaders = ['معرّف السجل', 'الاسم', 'النوع', 'نطاق IP', 'البوابة', 'عرض النطاق', 'التردد', 'الموقع', 'الحالة', 'ملاحظات'];
    for (var i = 0; i < netHeaders.length; i++) {
      netSheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(netHeaders[i]);
    }
    for (var i = 0; i < networks.length; i++) {
      final n = networks[i];
      final vals = [n.id, n.name, n.type, n.ipRange ?? '', n.gateway ?? '', n.bandwidth ?? '',
        n.frequency ?? '', n.location, n.status, n.notes ?? ''];
      for (var c = 0; c < vals.length; c++) {
        netSheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: i + 1)).value =
            TextCellValue(vals[c]);
      }
    }

    // --- السويتشات وتوزيع المنافذ ---
    final switchSheet = excel['السويتشات والمنافذ'];
    final switchHeaders = [
      'معرّف السجل', 'رقم السويتش', 'اسم السويتش', 'الموديل', 'الموقع / الطابق',
      'عدد المنافذ', 'حالة السويتش', 'رقم المنفذ', 'رقم النقطة',
      'المكتب / الموقع', 'معرّف الجهاز', 'اسم الجهاز', 'الرقم التسلسلي',
      'IP', 'نوع الاتصال', 'وصف الجهاز', 'ملاحظات المنفذ',
    ];
    for (var i = 0; i < switchHeaders.length; i++) {
      switchSheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(switchHeaders[i]);
    }
    final deviceById = {for (final device in devices) device.id: device};
    var switchRow = 1;
    for (final networkSwitch in networkSwitches) {
      final mappings = (networkSwitch['portMappings'] as List?)
              ?.whereType<Map>()
              .map((entry) => Map<String, dynamic>.from(entry))
              .toList() ??
          <Map<String, dynamic>>[];
      final rows = mappings.isEmpty ? <Map<String, dynamic>>[{}] : mappings;
      for (final mapping in rows) {
        final linked = deviceById[mapping['deviceId']?.toString()];
        final connection = mapping['connectionType'] == 'external'
            ? 'إنترنت خارجي'
            : mapping['connectionType'] == 'other'
                ? 'اتصال آخر'
                : 'شبكة داخلية / خادم داخلي';
        final values = [
          (networkSwitch['id'] ?? '').toString(),
          (networkSwitch['switchNumber'] ?? networkSwitch['switch_number'] ?? '').toString(),
          (networkSwitch['name'] ?? '').toString(),
          (networkSwitch['model'] ?? '').toString(),
          (networkSwitch['location'] ?? '').toString(),
          (networkSwitch['portsCount'] ?? networkSwitch['ports_count'] ?? '').toString(),
          (networkSwitch['status'] ?? '').toString(),
          (mapping['portNumber'] ?? '').toString(),
          (mapping['pointNumber'] ?? '').toString(),
          (mapping['officeLocation'] ?? '').toString(),
          (mapping['deviceId'] ?? '').toString(),
          linked?.name ?? (mapping['connectedDevice'] ?? '').toString(),
          linked?.serialNumber ?? (mapping['serialNumber'] ?? mapping['serial_number'] ?? '').toString(),
          linked?.ipAddress ?? (mapping['ipAddress'] ?? mapping['ip_address'] ?? '').toString(),
          connection,
          (mapping['deviceDescription'] ?? mapping['device_description'] ?? mapping['connectedDevice'] ?? '').toString(),
          (mapping['notes'] ?? '').toString(),
        ];
        for (var col = 0; col < values.length; col++) {
          switchSheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: switchRow)).value =
              TextCellValue(values[col]);
        }
        switchRow++;
      }
    }

    // حفظ مرفقات الأجهزة أيضاً ضمن التقرير الشامل مع تقسيم البيانات الطويلة.
    final deviceAttachmentsSheet = excel['مرفقات الأجهزة'];
    final attachmentHeaders = [
      'معرّف الجهاز', 'معرّف المرفق', 'اسم الملف', 'نوع الملف',
      'تاريخ الرفع', 'رقم الجزء', 'عدد الأجزاء', 'بيانات المرفق',
    ];
    for (var column = 0; column < attachmentHeaders.length; column++) {
      deviceAttachmentsSheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value =
          TextCellValue(attachmentHeaders[column]);
    }
    var attachmentRow = 1;
    const attachmentChunkSize = 28000;
    for (final device in devices) {
      for (final attachment in device.attachments) {
        final data = attachment.dataUrl;
        final chunkCount = data.isEmpty ? 1 : (data.length / attachmentChunkSize).ceil();
        for (var chunkIndex = 0; chunkIndex < chunkCount; chunkIndex++) {
          final start = chunkIndex * attachmentChunkSize;
          final end = (start + attachmentChunkSize).clamp(0, data.length);
          final values = [
            device.id, attachment.id, attachment.name, attachment.type,
            attachment.uploadedAt, (chunkIndex + 1).toString(),
            chunkCount.toString(), data.isEmpty ? '' : data.substring(start, end),
          ];
          for (var column = 0; column < values.length; column++) {
            deviceAttachmentsSheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: attachmentRow)).value =
                TextCellValue(values[column]);
          }
          attachmentRow++;
        }
      }
    }

    return _saveAndShare(excel, 'تقرير_شامل_دائرة_الاتصالات_${_dateStamp()}.xlsx');
  }

  // ============================================================
  /// إنشاء مصنف سجل التدقيق محلياً لاختباره أو تصديره دون تعديل السجلات الأصلية.
  Uint8List buildAuditLogsWorkbookBytes(List<AuditLog> logs) {
    final excel = Excel.createExcel();
    final sheet = excel['سجل التدقيق'];
    excel.delete('Sheet1');
    final headers = ['معرّف السجل', 'العملية', 'نوع السجل', 'معرّف العنصر', 'المستخدم', 'البريد الإلكتروني', 'التاريخ والوقت', 'التفاصيل'];
    for (var column = 0; column < headers.length; column++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0)).value = TextCellValue(headers[column]);
    }
    for (var row = 0; row < logs.length; row++) {
      final log = logs[row];
      final values = [log.id, log.action, log.entity, log.entityId, log.userName, log.userEmail, log.timestamp, log.details];
      for (var column = 0; column < values.length; column++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row + 1)).value = TextCellValue(values[column]);
      }
    }
    final bytes = excel.encode();
    if (bytes == null) throw StateError('تعذر إنشاء ملف سجل التدقيق');
    return Uint8List.fromList(bytes);
  }

  Future<String?> exportAuditLogs(List<AuditLog> logs) async {
    final bytes = buildAuditLogsWorkbookBytes(logs);
    final workbook = Excel.decodeBytes(bytes);
    return _saveAndShare(workbook, 'سجل_التدقيق_${_dateStamp()}.xlsx');
  }

  List<NetworkPortMapping>? _parseDevicePortMappings(String raw) {
    if (raw.trim().isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('بيانات تعيين منافذ الجهاز ليست قائمة JSON صالحة');
    }
    return decoded.map((entry) {
      if (entry is! Map) {
        throw const FormatException('يوجد سجل منفذ غير صالح ضمن بيانات الجهاز');
      }
      return NetworkPortMapping.fromMap(Map<String, dynamic>.from(entry));
    }).toList();
  }

  bool? _parseOptionalBool(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'true':
      case '1':
      case 'yes':
      case 'نعم':
      case 'تم':
        return true;
      case 'false':
      case '0':
      case 'no':
      case 'لا':
      case 'لم يتم':
        return false;
      default:
        return null;
    }
  }

  // استيراد Excel
  // ============================================================

  /// اختيار ملف Excel واستيراد أجهزة منه
  Future<ImportResult<Device>> importDevicesFromFile() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'xls'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return ImportResult(success: false, message: 'لم يتم اختيار ملف', items: []);
    }

    final bytes = result.files.first.bytes;
    if (bytes == null) {
      return ImportResult(success: false, message: 'تعذر قراءة الملف', items: []);
    }

    return importDevicesFromBytes(bytes);
  }

  /// استيراد أجهزة من bytes
  ImportResult<Device> importDevicesFromBytes(Uint8List bytes) {
    try {
      final excel = Excel.decodeBytes(bytes);
      if (excel.tables.isEmpty) {
        return ImportResult(success: false, message: 'الملف فارغ أو غير صالح', items: []);
      }

      final sheet = excel.tables['سجل الأجهزة'] ?? excel.tables['الأجهزة'] ?? (excel.tables.length == 1 ? excel.tables.values.first : null);
      if (sheet == null) {
        return ImportResult(success: false, message: 'لم يتم العثور على ورقة الأجهزة في الملف متعدد الأوراق', items: []);
      }
      if (sheet.maxRows < 2) {
        return ImportResult(success: false, message: 'لا توجد بيانات في الملف', items: []);
      }

      // قراءة الصف الأول كعناوين
      final headerRow = sheet.rows.first;
      final headerMap = <String, int>{};
      for (var i = 0; i < headerRow.length; i++) {
        final val = _cellStr(headerRow[i]).trim().toLowerCase();
        if (val.isNotEmpty) headerMap[val] = i;
      }

      // البحث عن أعمدة معروفة (عربي أو إنجليزي)
      int? col(List<String> names) {
        for (final n in names) {
          if (headerMap.containsKey(n.toLowerCase())) return headerMap[n.toLowerCase()];
        }
        // بحث جزئي
        for (final entry in headerMap.entries) {
          for (final n in names) {
            if (entry.key.contains(n.toLowerCase()) || n.toLowerCase().contains(entry.key)) {
              return entry.value;
            }
          }
        }
        return null;
      }

      final idCol = col(['معرّف السجل', 'record id', 'id']);
      final nameCol = col(['اسم الجهاز', 'name', 'الجهاز', 'التجهيز']);
      final serialCol = col(['الرقم التسلسلي', 'serial', 'serialnumber', 'سيريال']);
      final manufacturerCol = col(['الشركة المصنعة', 'الشركة', 'manufacturer', 'المصنع']);
      final modelCol = col(['الطراز', 'model', 'الموديل']);
      final barcodeCol = col(['الباركود', 'barcode', 'qr']);
      final assetCol = col(['رقم العهدة', 'رقم العهدة / المالي', 'asset', 'assetnumber', 'المالي']);
      final locationCol = col(['الموقع', 'الموقع / القسم', 'location', 'مكان التواجد']);
      final employeeCol = col(['الموظف', 'الموظف المسؤول', 'الموظف المستلم', 'employee', 'assigned']);
      final notesCol = col(['ملاحظات', 'notes']);
      final categoryCol = col(['التصنيف', 'النوع', 'category', 'type']);
      final conditionCol = col(['الحالة الفنية', 'condition']);
      final statusCol = col(['حالة التواجد', 'status', 'الحالة']);
      final supplierCol = col(['المورد', 'supplier']);
      final purchaseCol = col(['تاريخ الشراء', 'تاريخ التوريد', 'purchase', 'purchasedate']);
      final cpuCol = col(['المعالج cpu', 'المعالج', 'cpu', 'processor']);
      final ramCol = col(['الذاكرة ram', 'الذاكرة', 'ram', 'memory']);
      final storageCol = col(['التخزين storage', 'التخزين', 'storage', 'disk']);
      final deliveryCol = col(['تاريخ التسليم', 'delivery date', 'deliverydate']);
      final caseTypeCol = col(['نوع الهيكل', 'case type', 'casetype']);
      final networkCablesCol = col(['كابلات الشبكة', 'network cables', 'networkcables']);
      final ipAddressCol = col(['عنوان ip', 'ip address', 'ipaddress']);
      final macAddressCol = col(['عنوان mac', 'mac address', 'macaddress']);
      final portsCountCol = col(['عدد المنافذ', 'ports count', 'portscount']);
      final portMappingsCol = col(['تعيين المنافذ json', 'port mappings json', 'portmappings']);
      final assignedStationCol = col(['القسم / المحطة المسند إليها', 'assigned station or department', 'assignedstationordept']);
      final warrantyEndCol = col(['نهاية الضمان', 'warranty end', 'warrantyend']);
      final verifiedCol = col(['تم التحقق', 'is verified', 'isverified']);
      final verifiedByCol = col(['تم التحقق بواسطة', 'verified by', 'verifiedby']);
      final createdAtCol = col(['تاريخ الإنشاء', 'created at', 'createdat']);
      final updatedAtCol = col(['تاريخ آخر تحديث', 'updated at', 'updatedat']);

      if (nameCol == null && serialCol == null) {
        return ImportResult(
          success: false,
          message: 'لم يتم العثور على أعمدة الاسم أو الرقم التسلسلي في الملف',
          items: [],
        );
      }

      final devices = <Device>[];
      final now = DateTime.now().toIso8601String();
      var skipped = 0;

      for (var r = 1; r < sheet.maxRows; r++) {
        final row = sheet.rows[r];
        if (row.isEmpty) continue;

        final name = nameCol != null ? _cellStr(row.length > nameCol ? row[nameCol] : null) : '';
        final serial = serialCol != null ? _cellStr(row.length > serialCol ? row[serialCol] : null) : '';

        if (name.isEmpty && serial.isEmpty) {
          skipped++;
          continue;
        }

        final categoryStr = categoryCol != null ? _cellStr(row.length > categoryCol ? row[categoryCol] : null) : '';
        final conditionStr = conditionCol != null ? _cellStr(row.length > conditionCol ? row[conditionCol] : null) : '';
        final statusStr = statusCol != null ? _cellStr(row.length > statusCol ? row[statusCol] : null) : '';

        final importedId = idCol == null
            ? ''
            : _cellStr(row.length > idCol ? row[idCol] : null).trim();
        devices.add(Device(
          id: importedId.isNotEmpty ? importedId : const Uuid().v4(),
          name: name.isEmpty ? 'جهاز مستورد ${r}' : name,
          category: _parseCategory(categoryStr),
          manufacturer: manufacturerCol != null ? _cellStr(row.length > manufacturerCol ? row[manufacturerCol] : null) : '',
          model: modelCol != null ? _cellStr(row.length > modelCol ? row[modelCol] : null) : '',
          serialNumber: serial.isEmpty ? 'IMP-${DateTime.now().millisecondsSinceEpoch}-$r' : serial,
          barcode: barcodeCol != null ? _cellStr(row.length > barcodeCol ? row[barcodeCol] : null) : '',
          assetNumber: assetCol != null ? _cellStr(row.length > assetCol ? row[assetCol] : null) : '',
          purchaseDate: purchaseCol != null ? _cellStr(row.length > purchaseCol ? row[purchaseCol] : null) : now.split('T').first,
          supplier: supplierCol != null ? _cellStr(row.length > supplierCol ? row[supplierCol] : null) : '',
          cpu: cpuCol != null ? _cellStr(row.length > cpuCol ? row[cpuCol] : null) : null,
          ram: ramCol != null ? _cellStr(row.length > ramCol ? row[ramCol] : null) : null,
          storage: storageCol != null ? _cellStr(row.length > storageCol ? row[storageCol] : null) : null,
          deliveryDate: deliveryCol != null ? _cellStr(row.length > deliveryCol ? row[deliveryCol] : null) : null,
          caseType: caseTypeCol != null ? _cellStr(row.length > caseTypeCol ? row[caseTypeCol] : null) : null,
          networkCables: networkCablesCol != null ? _cellStr(row.length > networkCablesCol ? row[networkCablesCol] : null) : null,
          ipAddress: ipAddressCol != null ? _cellStr(row.length > ipAddressCol ? row[ipAddressCol] : null) : null,
          macAddress: macAddressCol != null ? _cellStr(row.length > macAddressCol ? row[macAddressCol] : null) : null,
          portsCount: portsCountCol == null ? null : int.tryParse(_cellStr(row.length > portsCountCol ? row[portsCountCol] : null).trim()),
          portMappings: _parseDevicePortMappings(portMappingsCol == null ? '' : _cellStr(row.length > portMappingsCol ? row[portMappingsCol] : null)),
          assignedStationOrDept: assignedStationCol != null ? _cellStr(row.length > assignedStationCol ? row[assignedStationCol] : null) : null,
          warrantyEnd: warrantyEndCol != null ? _cellStr(row.length > warrantyEndCol ? row[warrantyEndCol] : null) : null,
          isVerified: verifiedCol == null ? null : _parseOptionalBool(_cellStr(row.length > verifiedCol ? row[verifiedCol] : null)),
          verifiedBy: verifiedByCol != null ? _cellStr(row.length > verifiedByCol ? row[verifiedByCol] : null) : null,
          condition: _parseCondition(conditionStr),
          status: _parseStatus(statusStr),
          location: locationCol != null ? _cellStr(row.length > locationCol ? row[locationCol] : null) : '',
          assignedEmployee: employeeCol != null ? _cellStr(row.length > employeeCol ? row[employeeCol] : null) : null,
          notes: notesCol != null ? _cellStr(row.length > notesCol ? row[notesCol] : null) : null,
          attachments: [],
          createdAt: createdAtCol != null && _cellStr(row.length > createdAtCol ? row[createdAtCol] : null).isNotEmpty ? _cellStr(row[createdAtCol]) : now,
          updatedAt: updatedAtCol != null && _cellStr(row.length > updatedAtCol ? row[updatedAtCol] : null).isNotEmpty ? _cellStr(row[updatedAtCol]) : now,
        ));
      }

      if (devices.isEmpty) {
        return ImportResult(success: false, message: 'لم يتم العثور على صفوف بيانات صالحة', items: []);
      }

      final attachmentSheet = excel.tables['مرفقات الأجهزة'];
      if (attachmentSheet != null && attachmentSheet.maxRows > 1) {
        final attachmentHeaders = <String, int>{};
        for (var column = 0; column < attachmentSheet.rows.first.length; column++) {
          final value = _cellStr(attachmentSheet.rows.first[column]).trim().toLowerCase();
          if (value.isNotEmpty) attachmentHeaders[value] = column;
        }
        int? attachmentCol(List<String> names) {
          for (final name in names) {
            final index = attachmentHeaders[name.toLowerCase()];
            if (index != null) return index;
          }
          return null;
        }
        String attachmentCell(List<Data?> row, int? column) =>
            column == null || column >= row.length ? '' : _cellStr(row[column]);
        final deviceIdCol = attachmentCol(['معرّف الجهاز', 'device id']);
        final attachmentIdCol = attachmentCol(['معرّف المرفق', 'attachment id']);
        final attachmentNameCol = attachmentCol(['اسم الملف', 'name']);
        final attachmentTypeCol = attachmentCol(['نوع الملف', 'type']);
        final uploadedAtCol = attachmentCol(['تاريخ الرفع', 'uploaded at']);
        final chunkIndexCol = attachmentCol(['رقم الجزء', 'chunk index']);
        final chunkCountCol = attachmentCol(['عدد الأجزاء', 'chunk count']);
        final dataCol = attachmentCol(['بيانات المرفق', 'data']);
        final chunks = <String, Map<int, String>>{};
        final metadata = <String, Map<String, String>>{};
        final expectedCounts = <String, int>{};
        for (var rowIndex = 1; rowIndex < attachmentSheet.maxRows; rowIndex++) {
          final row = attachmentSheet.rows[rowIndex];
          final deviceId = attachmentCell(row, deviceIdCol);
          final attachmentId = attachmentCell(row, attachmentIdCol);
          final key = '$deviceId::$attachmentId';
          final index = int.tryParse(attachmentCell(row, chunkIndexCol));
          final count = int.tryParse(attachmentCell(row, chunkCountCol));
          if (deviceId.isEmpty || attachmentId.isEmpty || index == null || count == null ||
              index < 1 || count < 1 || index > count || dataCol == null) {
            return ImportResult(success: false, message: 'بيانات مرفقات الأجهزة غير مكتملة أو غير صالحة عند الصف ${rowIndex + 1}', items: []);
          }
          final pieces = chunks.putIfAbsent(key, () => <int, String>{});
          if (pieces.containsKey(index) || (expectedCounts.containsKey(key) && expectedCounts[key] != count)) {
            return ImportResult(success: false, message: 'أجزاء مرفق الجهاز مكررة أو متعارضة عند الصف ${rowIndex + 1}', items: []);
          }
          pieces[index] = attachmentCell(row, dataCol);
          expectedCounts[key] = count;
          metadata[key] = {
            'id': attachmentId,
            'name': attachmentCell(row, attachmentNameCol),
            'type': attachmentCell(row, attachmentTypeCol),
            'uploadedAt': attachmentCell(row, uploadedAtCol),
          };
        }
        final attachmentsByDevice = <String, List<DeviceAttachment>>{};
        for (final entry in chunks.entries) {
          final expected = expectedCounts[entry.key]!;
          if (entry.value.length != expected ||
              List<int>.generate(expected, (i) => i + 1).any((i) => !entry.value.containsKey(i))) {
            return ImportResult(success: false, message: 'هناك أجزاء مفقودة من أحد مرفقات الأجهزة', items: []);
          }
          final parts = List<String>.generate(expected, (i) => entry.value[i + 1]!);
          final meta = metadata[entry.key]!;
          final deviceId = entry.key.substring(0, entry.key.lastIndexOf('::'));
          attachmentsByDevice.putIfAbsent(deviceId, () => []).add(DeviceAttachment(
            id: meta['id']!, name: meta['name']!, type: meta['type']!,
            uploadedAt: meta['uploadedAt']!, dataUrl: parts.join(),
          ));
        }
        for (var index = 0; index < devices.length; index++) {
          final device = devices[index];
          final attachments = attachmentsByDevice[device.id];
          if (attachments == null) continue;
          devices[index] = Device(
            id: device.id, name: device.name, category: device.category,
            manufacturer: device.manufacturer, model: device.model,
            serialNumber: device.serialNumber, barcode: device.barcode,
            assetNumber: device.assetNumber, cpu: device.cpu, ram: device.ram,
            storage: device.storage, caseType: device.caseType,
            networkCables: device.networkCables, ipAddress: device.ipAddress,
            macAddress: device.macAddress, portsCount: device.portsCount,
            portMappings: device.portMappings, purchaseDate: device.purchaseDate,
            supplier: device.supplier, condition: device.condition, status: device.status,
            location: device.location, assignedEmployee: device.assignedEmployee,
            assignedStationOrDept: device.assignedStationOrDept,
            deliveryDate: device.deliveryDate, warrantyEnd: device.warrantyEnd,
            isVerified: device.isVerified, verifiedBy: device.verifiedBy,
            notes: device.notes, attachments: attachments,
            createdAt: device.createdAt, updatedAt: device.updatedAt,
          );
        }
      }

      return ImportResult(
        success: true,
        message: 'تم استيراد ${devices.length} جهاز${skipped > 0 ? ' (تم تجاهل $skipped صف فارغ)' : ''}',
        items: devices,
      );
    } catch (e) {
      return ImportResult(success: false, message: 'خطأ في قراءة الملف: $e', items: []);
    }
  }

  /// استيراد بطاقات عهدة (بنية مبسطة)
  Future<ImportResult<CustodyCard>> importCustodyCardsFromFile() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'xls'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return ImportResult(success: false, message: 'لم يتم اختيار ملف', items: []);
    }
    final bytes = result.files.first.bytes;
    if (bytes == null) {
      return ImportResult(success: false, message: 'تعذر قراءة الملف', items: []);
    }
    return importCustodyCardsFromBytes(bytes);
  }

  /// استيراد بطاقات العهدة وموادها من ورقتي التصدير معاً.
  ImportResult<CustodyCard> importCustodyCardsFromBytes(Uint8List bytes) {
    try {
      final workbook = Excel.decodeBytes(bytes);
      if (workbook.tables.isEmpty) {
        return ImportResult(success: false, message: 'الملف فارغ أو غير صالح', items: []);
      }

      final cardSheet = workbook.tables['بطاقات العهدة'] ?? (workbook.tables.length == 1 ? workbook.tables.values.first : null);
      if (cardSheet == null) {
        return ImportResult(success: false, message: 'لم يتم العثور على ورقة بطاقات العهدة في الملف متعدد الأوراق', items: []);
      }
      if (cardSheet.maxRows < 2) {
        return ImportResult(success: false, message: 'لا توجد بيانات بطاقات عهدة', items: []);
      }

      Map<String, int> headersOf(Sheet sheet) {
        final result = <String, int>{};
        final headerRow = sheet.rows.first;
        for (var i = 0; i < headerRow.length; i++) {
          final value = _cellStr(headerRow[i]).trim().toLowerCase();
          if (value.isNotEmpty) result[value] = i;
        }
        return result;
      }

      int? findColumn(Map<String, int> headers, List<String> names) {
        for (final name in names) {
          final index = headers[name.toLowerCase()];
          if (index != null) return index;
        }
        for (final entry in headers.entries) {
          for (final name in names) {
            final normalized = name.toLowerCase();
            if (entry.key.length >= 3 && entry.key.contains(normalized)) {
              return entry.value;
            }
          }
        }
        return null;
      }

      String cell(List<Data?> row, int? index) =>
          index == null || index >= row.length ? '' : _cellStr(row[index]).trim();
      int number(String value, {int fallback = 0}) =>
          int.tryParse(value.replaceAll(',', '').trim()) ?? fallback;

      final cardHeaders = headersOf(cardSheet);
      final idCol = findColumn(cardHeaders, ['معرّف السجل', 'record id', 'id']);
      final cardNoCol = findColumn(cardHeaders, ['رقم البطاقة', 'cardnumber']);
      final nameCol = findColumn(cardHeaders, ['اسم الموظف', 'employee name', 'الاسم']);
      final jobCol = findColumn(cardHeaders, ['الصفة الوظيفية', 'الوظيفة', 'jobtitle']);
      final directorateCol = findColumn(cardHeaders, ['المديرية', 'directorate']);
      final deptCol = findColumn(cardHeaders, ['الدائرة', 'department']);
      final divisionCol = findColumn(cardHeaders, ['الشعبة', 'division']);
      final officeCol = findColumn(cardHeaders, ['المكتب', 'office']);
      final workCenterCol = findColumn(cardHeaders, ['مركز العمل', 'work center']);
      final dateCol = findColumn(cardHeaders, ['تاريخ الإنشاء', 'creationdate', 'التاريخ']);
      final statusCol = findColumn(cardHeaders, ['الحالة', 'status']);
      final nationalIdCol = findColumn(cardHeaders, ['رقم الهوية', 'الرقم الوطني', 'nationalid']);
      final endorsementCol = findColumn(cardHeaders, ['المصادقة الإدارية', 'admin endorsement']);
      final endorsementDateCol = findColumn(cardHeaders, ['تاريخ المصادقة', 'endorsement date']);
      final employeeSignatureCol = findColumn(cardHeaders, ['توقيع الموظف', 'employee signature']);
      final deliverySignatureCol = findColumn(cardHeaders, ['توقيع مسؤول التسليم', 'delivery officer signature']);
      final deptHeadSignatureCol = findColumn(cardHeaders, ['توقيع رئيس الدائرة', 'department head signature']);
      final warehouseSignatureCol = findColumn(cardHeaders, ['توقيع أمين المستودع', 'warehouse keeper signature']);
      final cardNotesCol = findColumn(cardHeaders, ['ملاحظات', 'notes']);
      final cardCreatedAtCol = findColumn(cardHeaders, ['وقت إنشاء السجل', 'created at', 'createdat']);
      final cardUpdatedAtCol = findColumn(cardHeaders, ['تاريخ آخر تحديث', 'updated at', 'updatedat']);
      final cardCreatedByCol = findColumn(cardHeaders, ['أنشئ بواسطة', 'created by', 'createdby']);

      final itemImages = <String, List<String>>{};
      final imageSheet = workbook.tables['صور مواد العهدة'];
      if (imageSheet != null && imageSheet.maxRows > 1) {
        final imageHeaders = headersOf(imageSheet);
        final imageItemIdCol = findColumn(imageHeaders, ['معرّف المادة', 'item id', 'itemid']);
        final imagePartCol = findColumn(imageHeaders, ['رقم الجزء', 'chunk index', 'chunkindex']);
        final imageCountCol = findColumn(imageHeaders, ['عدد الأجزاء', 'chunk count', 'chunkcount']);
        final imageDataCol = findColumn(imageHeaders, ['بيانات الصورة', 'image data', 'data']);
        final chunksByImage = <String, Map<int, String>>{};
        final countsByImage = <String, int>{};
        for (var rowIndex = 1; rowIndex < imageSheet.maxRows; rowIndex++) {
          final row = imageSheet.rows[rowIndex];
          final itemId = cell(row, imageItemIdCol);
          if (itemId.isEmpty) continue;
          final part = number(cell(row, imagePartCol));
          final count = number(cell(row, imageCountCol));
          if (part < 1 || count < 1 || part > count || imageDataCol == null) {
            throw const FormatException('بيانات أجزاء صور مواد العهدة غير صالحة');
          }
          final previousCount = countsByImage[itemId];
          if (previousCount != null && previousCount != count) {
            throw const FormatException('عدد أجزاء صورة المادة متعارض');
          }
          countsByImage[itemId] = count;
          final chunks = chunksByImage.putIfAbsent(itemId, () => <int, String>{});
          if (chunks.containsKey(part)) {
            throw const FormatException('أجزاء صورة المادة مكررة');
          }
          chunks[part] = cell(row, imageDataCol);
        }
        for (final entry in chunksByImage.entries) {
          final expected = countsByImage[entry.key]!;
          if (entry.value.length != expected ||
              List<int>.generate(expected, (index) => index + 1).any((part) => !entry.value.containsKey(part))) {
            throw const FormatException('توجد أجزاء مفقودة من صور مواد العهدة');
          }
          itemImages[entry.key] = [
            List<String>.generate(expected, (index) => entry.value[index + 1]!).join(),
          ];
        }
      }

      final itemsByCard = <String, List<CustodyCardItem>>{};
      Sheet? itemsSheet = workbook.tables['تفاصيل مواد العهدة'];
      if (itemsSheet == null) {
        for (final entry in workbook.tables.entries) {
          if (entry.key.contains('تفاصيل')) {
            itemsSheet = entry.value;
            break;
          }
        }
      }
      if (itemsSheet != null && itemsSheet.maxRows > 1) {
        final itemHeaders = headersOf(itemsSheet);
        final itemIdCol = findColumn(itemHeaders, ['معرّف المادة', 'item id', 'id']);
        final itemCardCol = findColumn(itemHeaders, ['رقم البطاقة', 'cardnumber']);
        final itemNoCol = findColumn(itemHeaders, ['م', 'رقم المادة', 'no']);
        final itemNameCol = findColumn(itemHeaders, ['اسم المادة', 'المادة', 'name']);
        final descriptionCol = findColumn(itemHeaders, ['الوصف', 'description']);
        final unitCol = findColumn(itemHeaders, ['الوحدة', 'unit']);
        final quantityCol = findColumn(itemHeaders, ['الكمية', 'quantity']);
        final serialCol = findColumn(itemHeaders, ['الرقم التسلسلي', 'serial']);
        final barcodeCol = findColumn(itemHeaders, ['الباركود', 'barcode']);
        final itemCodeCol = findColumn(itemHeaders, ['رمز المادة', 'itemcode']);
        final balanceCol = findColumn(itemHeaders, ['الرصيد', 'balance']);
        final receiptDetailsCol = findColumn(itemHeaders, ['تفاصيل الاستلام', 'receipt details']);
        final receiptDateCol = findColumn(itemHeaders, ['تاريخ الاستلام', 'receipt date']);
        final returnDetailsCol = findColumn(itemHeaders, ['تفاصيل الإرجاع', 'return details']);
        final returnDateCol = findColumn(itemHeaders, ['تاريخ الإرجاع', 'return date']);
        final notesCol = findColumn(itemHeaders, ['ملاحظات', 'notes']);
        final deviceIdCol = findColumn(itemHeaders, ['معرّف الجهاز', 'device id', 'deviceid']);

        for (var rowIndex = 1; rowIndex < itemsSheet.maxRows; rowIndex++) {
          final row = itemsSheet.rows[rowIndex];
          final cardNo = cell(row, itemCardCol);
          final itemName = cell(row, itemNameCol);
          if (cardNo.isEmpty || itemName.isEmpty) continue;
          final quantity = number(cell(row, quantityCol), fallback: 1);
          final item = CustodyCardItem(
            id: cell(row, itemIdCol).isNotEmpty ? cell(row, itemIdCol) : const Uuid().v4(),
            no: number(cell(row, itemNoCol), fallback: (itemsByCard[cardNo]?.length ?? 0) + 1),
            name: itemName,
            description: cell(row, descriptionCol),
            unit: cell(row, unitCol),
            quantity: quantity,
            serialNumber: cell(row, serialCol),
            barcode: cell(row, barcodeCol),
            itemCode: cell(row, itemCodeCol),
            receiptDetails: cell(row, receiptDetailsCol),
            receiptDate: cell(row, receiptDateCol),
            returnDetails: cell(row, returnDetailsCol),
            custodyNumber: cardNo,
            returnDate: cell(row, returnDateCol),
            balance: number(cell(row, balanceCol), fallback: quantity),
            notes: cell(row, notesCol),
            deviceId: cell(row, deviceIdCol).isEmpty ? null : cell(row, deviceIdCol),
            imageUrls: itemImages[cell(row, itemIdCol)] ?? const [],
          );
          itemsByCard.putIfAbsent(cardNo, () => []).add(item);
        }
      }

      final now = DateTime.now().toIso8601String();
      final cards = <CustodyCard>[];
      for (var rowIndex = 1; rowIndex < cardSheet.maxRows; rowIndex++) {
        final row = cardSheet.rows[rowIndex];
        final cardNo = cell(row, cardNoCol);
        final employeeName = cell(row, nameCol);
        if (cardNo.isEmpty && employeeName.isEmpty) continue;
        final statusText = cell(row, statusCol).toLowerCase();
        final cardNumber = cardNo.isEmpty
            ? 'C-${DateTime.now().millisecondsSinceEpoch}-$rowIndex'
            : cardNo;
        cards.add(CustodyCard(
          id: cell(row, idCol).isNotEmpty ? cell(row, idCol) : const Uuid().v4(),
          cardNumber: cardNumber,
          employeeName: employeeName.isEmpty ? 'موظف مستورد' : employeeName,
          nationalId: cell(row, nationalIdCol),
          jobTitle: cell(row, jobCol),
          directorate: cell(row, directorateCol),
          workCenter: cell(row, workCenterCol),
          department: cell(row, deptCol),
          division: cell(row, divisionCol),
          officeOrCenter: cell(row, officeCol),
          creationDate: cell(row, dateCol).isEmpty
              ? now.split('T').first
              : cell(row, dateCol),
          items: itemsByCard[cardNumber] ?? const [],
          employeeSignature: cell(row, employeeSignatureCol),
          deliveryOfficerSignature: cell(row, deliverySignatureCol),
          deptHeadSignature: cell(row, deptHeadSignatureCol),
          warehouseKeeperSignature: cell(row, warehouseSignatureCol),
          adminEndorsement: cell(row, endorsementCol),
          endorsementDate: cell(row, endorsementDateCol),
          notes: cell(row, cardNotesCol).isEmpty ? null : cell(row, cardNotesCol),
          status: statusText.contains('مؤرش') || statusText.contains('archiv')
              ? 'archived'
              : (statusText.contains('pending') || statusText.contains('اعتماد')
                  ? 'pending'
                  : 'active'),
          createdAt: cell(row, cardCreatedAtCol).isEmpty ? now : cell(row, cardCreatedAtCol),
          updatedAt: cell(row, cardUpdatedAtCol).isEmpty ? now : cell(row, cardUpdatedAtCol),
          createdBy: cell(row, cardCreatedByCol).isEmpty ? null : cell(row, cardCreatedByCol),
        ));
      }

      if (cards.isEmpty) {
        return ImportResult(success: false, message: 'لم يتم العثور على بيانات بطاقات عهدة', items: []);
      }
      final importedItems = cards.fold<int>(0, (total, card) => total + card.items.length);
      return ImportResult(
        success: true,
        message: 'تم استيراد ${cards.length} بطاقة و${importedItems} مادة',
        items: cards,
      );
    } catch (e) {
      return ImportResult(success: false, message: 'خطأ في قراءة ملف العهدة: $e', items: []);
    }
  }


  /// استيراد سندات الحركة من ملف التصدير الشامل أو ملف الحركات.
  ImportResult<Movement> importMovementsFromBytes(Uint8List bytes) {
    try {
      final workbook = Excel.decodeBytes(bytes);
      if (workbook.tables.isEmpty) {
        return ImportResult(success: false, message: 'الملف فارغ أو غير صالح', items: []);
      }
      final sheet = workbook.tables['الحركات'] ?? workbook.tables['سجل الحركات'] ?? (workbook.tables.length == 1 ? workbook.tables.values.first : null);
      if (sheet == null) return ImportResult(success: false, message: 'لم يتم العثور على ورقة الحركات في الملف متعدد الأوراق', items: []);
      if (sheet.maxRows < 2) {
        return ImportResult(success: false, message: 'لا توجد بيانات حركات', items: []);
      }
      final headers = <String, int>{};
      for (var i = 0; i < sheet.rows.first.length; i++) {
        final value = _cellStr(sheet.rows.first[i]).trim().toLowerCase();
        if (value.isNotEmpty) headers[value] = i;
      }
      int? col(List<String> names) {
        for (final name in names) {
          final index = headers[name.toLowerCase()];
          if (index != null) return index;
        }
        for (final entry in headers.entries) {
          for (final name in names) {
            if (entry.key.length >= 3 && entry.key.contains(name.toLowerCase())) return entry.value;
          }
        }
        return null;
      }
      String cell(List<Data?> row, List<String> names) {
        final index = col(names);
        return index == null || index >= row.length ? '' : _cellStr(row[index]).trim();
      }
      final idCol = col(['معرّف السجل', 'record id', 'id']);
      final items = <Movement>[];
      final now = DateTime.now().toIso8601String();
      for (var i = 1; i < sheet.maxRows; i++) {
        final row = sheet.rows[i];
        final reference = cell(row, ['رقم السند', 'reference number', 'referencenumber']);
        final device = cell(row, ['الجهاز', 'اسم الجهاز', 'device name']);
        if (reference.isEmpty && device.isEmpty) continue;
        final typeText = cell(row, ['النوع', 'نوع الحركة', 'type']).toLowerCase();
        var type = MovementType.handover;
        if (typeText.contains('إعادة') || typeText.contains('return')) type = MovementType.returnDevice;
        else if (typeText.contains('موظف') || typeText.contains('transferemployee')) type = MovementType.transferEmployee;
        else if (typeText.contains('قسم') || typeText.contains('department')) type = MovementType.transferDept;
        else if (typeText.contains('استبدال') || typeText.contains('replacement')) type = MovementType.replacement;
        else if (typeText.contains('خدمة') || typeText.contains('decommission')) type = MovementType.decommission;
        else if (typeText.contains('إدخال') || typeText.contains('intake')) type = MovementType.newIntake;
        items.add(Movement(
          id: idCol == null || idCol >= row.length || _cellStr(row[idCol]).trim().isEmpty
              ? const Uuid().v4() : _cellStr(row[idCol]).trim(),
          referenceNumber: reference,
          type: type,
          deviceId: cell(row, ['معرّف الجهاز', 'device id', 'deviceid']),
          deviceName: device,
          serialNumber: cell(row, ['الرقم التسلسلي', 'serial number', 'serialnumber', 'serial_number']),
          barcode: cell(row, ['الباركود', 'barcode']),
          fromEntity: cell(row, ['من', 'from']),
          toEntity: cell(row, ['إلى', 'الى', 'to']),
          executorName: cell(row, ['المنفذ', 'executor']),
          date: cell(row, ['التاريخ', 'date']).isEmpty ? now.split('T').first : cell(row, ['التاريخ', 'date']),
          reason: cell(row, ['السبب', 'reason']),
          notes: cell(row, ['ملاحظات', 'notes']),
          createdAt: now,
        ));
      }
      if (items.isEmpty) return ImportResult(success: false, message: 'لم يتم العثور على سندات صالحة', items: []);
      return ImportResult(success: true, message: 'تمت قراءة ${items.length} سند حركة', items: items);
    } catch (error) {
      return ImportResult(success: false, message: 'تعذر قراءة ملف الحركات: $error', items: []);
    }
  }

  /// استيراد بلاغات الصيانة من ملف التصدير الشامل أو ملف الصيانة.
  ImportResult<MaintenanceTicket> importTicketsFromBytes(Uint8List bytes) {
    try {
      final workbook = Excel.decodeBytes(bytes);
      if (workbook.tables.isEmpty) {
        return ImportResult(success: false, message: 'الملف فارغ أو غير صالح', items: []);
      }
      final sheet = workbook.tables['الصيانة'] ?? workbook.tables['بلاغات الصيانة'] ?? (workbook.tables.length == 1 ? workbook.tables.values.first : null);
      if (sheet == null) return ImportResult(success: false, message: 'لم يتم العثور على ورقة الصيانة في الملف متعدد الأوراق', items: []);
      if (sheet.maxRows < 2) {
        return ImportResult(success: false, message: 'لا توجد بيانات صيانة', items: []);
      }
      final headers = <String, int>{};
      for (var i = 0; i < sheet.rows.first.length; i++) {
        final value = _cellStr(sheet.rows.first[i]).trim().toLowerCase();
        if (value.isNotEmpty) headers[value] = i;
      }
      int? col(List<String> names) {
        for (final name in names) {
          final index = headers[name.toLowerCase()];
          if (index != null) return index;
        }
        for (final entry in headers.entries) {
          for (final name in names) {
            if (entry.key.length >= 3 && entry.key.contains(name.toLowerCase())) return entry.value;
          }
        }
        return null;
      }
      String cell(List<Data?> row, List<String> names) {
        final index = col(names);
        return index == null || index >= row.length ? '' : _cellStr(row[index]).trim();
      }
      final idCol = col(['معرّف السجل', 'record id', 'id']);
      final items = <MaintenanceTicket>[];
      final now = DateTime.now().toIso8601String();
      for (var i = 1; i < sheet.maxRows; i++) {
        final row = sheet.rows[i];
        final number = cell(row, ['رقم البلاغ', 'ticket number', 'ticketnumber']);
        final device = cell(row, ['الجهاز', 'اسم الجهاز', 'device name']);
        if (number.isEmpty && device.isEmpty) continue;
        final priorityText = cell(row, ['الأولوية', 'priority']).toLowerCase();
        final statusText = cell(row, ['الحالة', 'status']).toLowerCase();
        final priority = priorityText.contains('حرج') || priorityText.contains('critical')
            ? TicketPriority.critical
            : priorityText.contains('عال') || priorityText.contains('high')
                ? TicketPriority.high
                : priorityText.contains('منخفض') || priorityText.contains('low')
                    ? TicketPriority.low : TicketPriority.normal;
        final status = statusText.contains('مغلق') || statusText.contains('closed')
            ? TicketStatus.closed
            : statusText.contains('إصلاح') || statusText.contains('repaired')
                ? TicketStatus.repaired
                : statusText.contains('قطع') || statusText.contains('spare')
                    ? TicketStatus.waitingSpareParts
                    : statusText.contains('معالج') || statusText.contains('progress')
                        ? TicketStatus.inProgress : TicketStatus.newTicket;
        items.add(MaintenanceTicket(
          id: idCol == null || idCol >= row.length || _cellStr(row[idCol]).trim().isEmpty
              ? const Uuid().v4() : _cellStr(row[idCol]).trim(),
          ticketNumber: number,
          deviceId: cell(row, ['معرّف الجهاز', 'device id', 'deviceid']),
          deviceName: device,
          serialNumber: cell(row, ['الرقم التسلسلي', 'serial number', 'serialnumber']),
          barcode: cell(row, ['الباركود', 'barcode']),
          faultDescription: cell(row, ['وصف العطل', 'fault description', 'faultdescription']),
          stationOrDept: cell(row, ['القسم / المكتب', 'القسم', 'department']),
          reportDate: cell(row, ['تاريخ البلاغ', 'report date', 'reportdate']).isEmpty
              ? now.split('T').first : cell(row, ['تاريخ البلاغ', 'report date', 'reportdate']),
          priority: priority,
          assignedTech: cell(row, ['الفني المكلف', 'assigned tech', 'assignedtech']),
          actionsTaken: cell(row, ['الإجراءات المتخذة', 'actions taken', 'actionstaken']),
          sparePartsUsed: cell(row, ['قطع الغيار', 'spare parts', 'sparepartsused']),
          resolutionDate: cell(row, ['تاريخ الإصلاح', 'resolution date', 'resolutiondate']),
          status: status,
          createdAt: cell(row, ['تاريخ الإنشاء', 'created at', 'createdat']).isEmpty
              ? now : cell(row, ['تاريخ الإنشاء', 'created at', 'createdat']),
        ));
      }
      if (items.isEmpty) return ImportResult(success: false, message: 'لم يتم العثور على بلاغات صيانة صالحة', items: []);
      return ImportResult(success: true, message: 'تمت قراءة ${items.length} بلاغ صيانة', items: items);
    } catch (error) {
      return ImportResult(success: false, message: 'تعذر قراءة ملف الصيانة: $error', items: []);
    }
  }


  ImportResult<PhoneDirectoryEntry> importPhonesFromBytes(Uint8List bytes) {
    try {
      final workbook = Excel.decodeBytes(bytes);
      if (workbook.tables.isEmpty) return ImportResult(success: false, message: 'الملف فارغ أو غير صالح', items: []);
      final sheet = workbook.tables['دليل الهواتف'] ?? (workbook.tables.length == 1 ? workbook.tables.values.first : null);
      if (sheet == null) return ImportResult(success: false, message: 'لم يتم العثور على ورقة دليل الهواتف في الملف متعدد الأوراق', items: []);
      if (sheet.maxRows < 2) return ImportResult(success: false, message: 'لا توجد بيانات دليل هواتف', items: []);
      final headers = <String, int>{};
      for (var i = 0; i < sheet.rows.first.length; i++) {
        final value = _cellStr(sheet.rows.first[i]).trim().toLowerCase();
        if (value.isNotEmpty) headers[value] = i;
      }
      int? col(List<String> names) {
        for (final name in names) { final index = headers[name.toLowerCase()]; if (index != null) return index; }
        for (final entry in headers.entries) { for (final name in names) { if (entry.key.length >= 3 && entry.key.contains(name.toLowerCase())) return entry.value; } }
        return null;
      }
      String cell(List<Data?> row, List<String> names) { final index = col(names); return index == null || index >= row.length ? '' : _cellStr(row[index]).trim(); }
      final idCol = col(['معرّف السجل', 'record id', 'id']);
      final items = <PhoneDirectoryEntry>[];
      for (var i = 1; i < sheet.maxRows; i++) {
        final row = sheet.rows[i];
        final phone = cell(row, ['الرقم', 'رقم الهاتف', 'phone', 'phonenumber']);
        final employee = cell(row, ['الموظف', 'اسم الموظف', 'employee']);
        if (phone.isEmpty && employee.isEmpty) continue;
        final rawStatus = cell(row, ['الحالة', 'status']).toLowerCase();
        items.add(PhoneDirectoryEntry(
          id: idCol == null || idCol >= row.length || _cellStr(row[idCol]).trim().isEmpty ? const Uuid().v4() : _cellStr(row[idCol]).trim(),
          phoneNumber: phone,
          employeeName: employee,
          department: cell(row, ['القسم', 'department']),
          officeLocation: cell(row, ['المكتب', 'office']),
          pbxPortNumber: cell(row, ['منفذ pbx', 'pbx port', 'pbxportnumber']),
          pointNumber: cell(row, ['رقم النقطة', 'point number']),
          status: rawStatus.contains('غير') || rawStatus.contains('inactive') ? 'inactive' : 'active',
          notes: cell(row, ['ملاحظات', 'notes']),
        ));
      }
      if (items.isEmpty) return ImportResult(success: false, message: 'لم يتم العثور على أرقام هواتف صالحة', items: []);
      return ImportResult(success: true, message: 'تمت قراءة ${items.length} رقم هاتف', items: items);
    } catch (error) { return ImportResult(success: false, message: 'تعذر قراءة دليل الهواتف: $error', items: []); }
  }

  ImportResult<TelecomNetworkInfo> importNetworksFromBytes(Uint8List bytes) {
    try {
      final workbook = Excel.decodeBytes(bytes);
      if (workbook.tables.isEmpty) return ImportResult(success: false, message: 'الملف فارغ أو غير صالح', items: []);
      final sheet = workbook.tables['الشبكات'] ?? (workbook.tables.length == 1 ? workbook.tables.values.first : null);
      if (sheet == null) return ImportResult(success: false, message: 'لم يتم العثور على ورقة الشبكات في الملف متعدد الأوراق', items: []);
      if (sheet.maxRows < 2) return ImportResult(success: false, message: 'لا توجد بيانات شبكات', items: []);
      final headers = <String, int>{};
      for (var i = 0; i < sheet.rows.first.length; i++) {
        final value = _cellStr(sheet.rows.first[i]).trim().toLowerCase();
        if (value.isNotEmpty) headers[value] = i;
      }
      int? col(List<String> names) {
        for (final name in names) { final index = headers[name.toLowerCase()]; if (index != null) return index; }
        for (final entry in headers.entries) { for (final name in names) { if (entry.key.length >= 3 && entry.key.contains(name.toLowerCase())) return entry.value; } }
        return null;
      }
      String cell(List<Data?> row, List<String> names) { final index = col(names); return index == null || index >= row.length ? '' : _cellStr(row[index]).trim(); }
      final idCol = col(['معرّف السجل', 'record id', 'id']);
      final items = <TelecomNetworkInfo>[];
      for (var i = 1; i < sheet.maxRows; i++) {
        final row = sheet.rows[i];
        final name = cell(row, ['الاسم', 'اسم الشبكة', 'name']);
        if (name.isEmpty) continue;
        final rawStatus = cell(row, ['الحالة', 'status']).toLowerCase();
        items.add(TelecomNetworkInfo(
          id: idCol == null || idCol >= row.length || _cellStr(row[idCol]).trim().isEmpty ? const Uuid().v4() : _cellStr(row[idCol]).trim(),
          name: name,
          type: cell(row, ['النوع', 'type']),
          ipRange: cell(row, ['نطاق ip', 'ip range', 'iprange']),
          gateway: cell(row, ['البوابة', 'gateway']),
          bandwidth: cell(row, ['عرض النطاق', 'bandwidth']),
          frequency: cell(row, ['التردد', 'frequency']),
          location: cell(row, ['الموقع', 'location']),
          status: rawStatus.contains('غير') || rawStatus.contains('inactive') ? 'inactive' : rawStatus.contains('متدهور') || rawStatus.contains('degraded') ? 'degraded' : 'active',
          notes: cell(row, ['ملاحظات', 'notes']),
        ));
      }
      if (items.isEmpty) return ImportResult(success: false, message: 'لم يتم العثور على شبكات صالحة', items: []);
      return ImportResult(success: true, message: 'تمت قراءة ${items.length} شبكة', items: items);
    } catch (error) { return ImportResult(success: false, message: 'تعذر قراءة بيانات الشبكات: $error', items: []); }
  }


  ImportResult<Map<String, dynamic>> importNetworkSwitchesFromBytes(Uint8List bytes) {
    try {
      final workbook = Excel.decodeBytes(bytes);
      if (workbook.tables.isEmpty) return ImportResult(success: false, message: 'الملف فارغ أو غير صالح', items: []);
      final sheet = workbook.tables['السويتشات والمنافذ'];
      if (sheet == null || sheet.maxRows < 2) return ImportResult(success: false, message: 'لم يتم العثور على ورقة السويتشات والمنافذ', items: []);
      final headers = <String, int>{};
      for (var i = 0; i < sheet.rows.first.length; i++) {
        final value = _cellStr(sheet.rows.first[i]).trim().toLowerCase();
        if (value.isNotEmpty) headers[value] = i;
      }
      int? col(List<String> names) {
        for (final name in names) { final index = headers[name.toLowerCase()]; if (index != null) return index; }
        for (final entry in headers.entries) { for (final name in names) { if (entry.key.length >= 3 && entry.key.contains(name.toLowerCase())) return entry.value; } }
        return null;
      }
      String cell(List<Data?> row, List<String> names) { final index = col(names); return index == null || index >= row.length ? '' : _cellStr(row[index]).trim(); }
      final grouped = <String, Map<String, dynamic>>{};
      for (var i = 1; i < sheet.maxRows; i++) {
        final row = sheet.rows[i];
        final id = cell(row, ['معرّف السجل', 'record id', 'id']);
        final number = cell(row, ['رقم السويتش', 'switch number', 'switchnumber']);
        final name = cell(row, ['اسم السويتش', 'switch name', 'name']);
        if (id.isEmpty && number.isEmpty && name.isEmpty) continue;
        final key = id.isNotEmpty ? id : number.toLowerCase();
        if (key.isEmpty) continue;
        final record = grouped.putIfAbsent(key, () => {
          'id': id.isNotEmpty ? id : const Uuid().v4(),
          'switchNumber': number,
          'name': name,
          'model': cell(row, ['الموديل', 'model']),
          'location': cell(row, ['الموقع / الطابق', 'الموقع', 'location']),
          'portsCount': int.tryParse(cell(row, ['عدد المنافذ', 'ports count', 'portscount'])) ?? 0,
          'status': cell(row, ['حالة السويتش', 'status']).isEmpty ? 'active' : cell(row, ['حالة السويتش', 'status']),
          'portMappings': <Map<String, dynamic>>[],
        });
        final port = cell(row, ['رقم المنفذ', 'port number', 'portnumber']);
        final point = cell(row, ['رقم النقطة', 'point number']);
        final office = cell(row, ['المكتب / الموقع', 'المكتب', 'office location']);
        final deviceId = cell(row, ['معرّف الجهاز', 'device id', 'deviceid']);
        final deviceName = cell(row, ['اسم الجهاز', 'device name']);
        final serialNumber = cell(row, ['الرقم التسلسلي', 'serial number', 'serialnumber', 'serial_number']);
        final ipAddress = cell(row, ['ip', 'عنوان ip', 'عنوان الجهاز', 'ip address', 'ipaddress', 'ip_address']);
        final deviceDescription = cell(row, ['وصف الجهاز', 'device description', 'devicedescription', 'description', 'device_description']);
        final connectionText = cell(row, ['نوع الاتصال', 'connection type']).toLowerCase();
        final connectionType = connectionText.contains('خارجي') || connectionText.contains('external')
            ? 'external'
            : connectionText.contains('آخر') || connectionText.contains('other') ? 'other' : 'internal';
        final notes = cell(row, ['ملاحظات المنفذ', 'notes']);
        if (port.isNotEmpty || point.isNotEmpty || office.isNotEmpty ||
            deviceId.isNotEmpty || deviceName.isNotEmpty || serialNumber.isNotEmpty ||
            ipAddress.isNotEmpty || deviceDescription.isNotEmpty || notes.isNotEmpty) {
          (record['portMappings'] as List<Map<String, dynamic>>).add({
            'portNumber': port,
            'pointNumber': point,
            'officeLocation': office,
            'deviceId': deviceId,
            'connectedDevice': deviceName,
            'serialNumber': serialNumber,
            'ipAddress': ipAddress,
            'deviceDescription': deviceDescription,
            'connectionType': connectionType,
            'notes': notes,
          });
        }
      }
      final items = grouped.values.toList();
      if (items.isEmpty) return ImportResult(success: false, message: 'لم يتم العثور على سويتشات صالحة', items: []);
      return ImportResult(success: true, message: 'تمت قراءة ${items.length} سويتش مع توزيع المنافذ', items: items);
    } catch (error) {
      return ImportResult(success: false, message: 'تعذر قراءة بيانات السويتشات: $error', items: []);
    }
  }

  // ============================================================
  // Helpers
  // ============================================================

  String _cellStr(Data? cell) {
    if (cell == null || cell.value == null) return '';
    final v = cell.value;
    if (v is TextCellValue) return v.value.text ?? '';
    if (v is IntCellValue) return v.value.toString();
    if (v is DoubleCellValue) return v.value.toString();
    if (v is DateCellValue) {
      return '${v.year}-${v.month.toString().padLeft(2, '0')}-${v.day.toString().padLeft(2, '0')}';
    }
    return v.toString();
  }

  DeviceCategory _parseCategory(String s) {
    final lower = s.trim().toLowerCase();

    // Match the more specific Arabic labels before broad terms such as
    // "لاسلكي", otherwise wireless-radio equipment is misclassified as AP.
    if (lower.contains('اتصالات لاسلكية') ||
        lower.contains('wirelessradio') ||
        lower.contains('wireless radio')) {
      return DeviceCategory.wirelessRadio;
    }
    if (lower.contains('معدات شبكات واتصالات') ||
        lower.contains('telecomgear') ||
        lower.contains('telecom gear')) {
      return DeviceCategory.telecomGear;
    }
    if (lower.contains('ملحقات حاسوب') ||
        lower.contains('peripherals') ||
        lower.contains('computer accessories')) {
      return DeviceCategory.peripherals;
    }
    if (lower.contains('قطع غيار') ||
        lower.contains('spareparts') ||
        lower.contains('spare parts')) {
      return DeviceCategory.spareParts;
    }

    // Use the complete computer labels: peripheral labels such as
    // "طابعة مكتبية" also contain the word "مكتبية".
    if (lower.contains('حاسب مكتبي') || lower == 'مكتبي' || lower.contains('desktop')) return DeviceCategory.desktop;
    if (lower.contains('حاسب محمول') || lower == 'محمول' || lower.contains('laptop')) return DeviceCategory.laptop;
    if (lower.contains('طابعة') || lower.contains('printer')) return DeviceCategory.printer;
    if (lower.contains('شاشة') || lower.contains('monitor')) return DeviceCategory.monitor;
    if (lower.contains('ماسح') || lower.contains('scanner')) return DeviceCategory.scanner;
    if (lower.contains('ups') || lower.contains('طاقة')) return DeviceCategory.ups;
    if (lower.contains('router') || lower.contains('توجيه') || lower.contains('راوتر')) return DeviceCategory.router;
    if (lower.contains('switch') || lower.contains('محول') || lower.contains('سويتش')) return DeviceCategory.switchDevice;
    if (lower.contains('access') || lower.contains('لاسلكي') || lower.contains('نقطة')) return DeviceCategory.accessPoint;
    if (lower.contains('هاتف') || lower.contains('phone') || lower.contains('telephony')) return DeviceCategory.telephony;
    if (lower.contains('مودم') || lower.contains('modem')) return DeviceCategory.modem;
    if (lower.contains('كابل') || lower.contains('fiber') || lower.contains('ألياف')) return DeviceCategory.cablesFiber;
    return DeviceCategory.other;
  }

  DeviceCondition _parseCondition(String s) {
    final lower = s.toLowerCase();
    if (lower.contains('ممتاز') || lower.contains('excellent')) return DeviceCondition.excellent;
    if (lower.contains('جيد') || lower.contains('good')) return DeviceCondition.good;
    if (lower.contains('صيانة') || lower.contains('maintenance')) return DeviceCondition.needsMaintenance;
    if (lower.contains('معطل') || lower.contains('defective')) return DeviceCondition.defective;
    if (lower.contains('خارج') || lower.contains('out')) return DeviceCondition.outOfService;
    return DeviceCondition.good;
  }

  DeviceStatus _parseStatus(String s) {
    final lower = s.toLowerCase();
    if (lower.contains('مستودع') || lower.contains('warehouse')) return DeviceStatus.inWarehouse;
    if (lower.contains('موظف') || lower.contains('employee')) return DeviceStatus.assignedEmployee;
    if (lower.contains('قسم') || lower.contains('department')) return DeviceStatus.assignedDepartment;
    if (lower.contains('صيانة') || lower.contains('maintenance')) return DeviceStatus.inMaintenance;
    if (lower.contains('خارج') || lower.contains('decommission')) return DeviceStatus.decommissioned;
    return DeviceStatus.inWarehouse;
  }

  String _dateStamp() => DateTime.now().toIso8601String().split('T').first;

  Future<String?> _saveAndShare(Excel excel, String filename) async {
    final bytes = excel.encode();
    if (bytes == null) return null;

    await Share.shareXFiles(
      [
        XFile.fromData(
          Uint8List.fromList(bytes),
          name: filename,
          mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        ),
      ],
      subject: filename,
      text: 'تقرير دائرة الاتصالات - وزارة الطوارئ وإدارة الكوارث',
    );

    return filename;
  }
}

class ImportResult<T> {
  final bool success;
  final String message;
  final List<T> items;

  ImportResult({
    required this.success,
    required this.message,
    required this.items,
  });
}
