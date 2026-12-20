import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'local_database.dart';

/// Atomic SQLite-only custody operations with numbered documents and audit history.
class LocalCustodyService {
  LocalCustodyService({LocalDatabase? database}) : _database = database ?? LocalDatabase.instance;
  final LocalDatabase _database;
  static const _uuid = Uuid();

  Future<List<Map<String,Object?>>> documents({
    required String actorId,
    required String actorUsername,
  }) async {
    final db=await _database.database;
    return db.transaction((txn) async {
      await _requireActiveUser(txn,actorId,actorUsername);
      return txn.query('custody_documents',orderBy:'created_at DESC');
    });
  }
  Future<List<Map<String,Object?>>> documentItems(String documentId,{
    required String actorId,
    required String actorUsername,
  }) async {
    final db=await _database.database;
    return db.transaction((txn) async {
      await _requireActiveUser(txn,actorId,actorUsername);
      return txn.query('custody_document_items',where:'document_id = ?',whereArgs:[documentId],orderBy:'rowid');
    });
  }
  Future<List<Map<String,Object?>>> documentAccessories(String documentId,{
    required String actorId,
    required String actorUsername,
  }) async {
    final db=await _database.database;
    return db.transaction((txn) async {
      await _requireActiveUser(txn,actorId,actorUsername);
      return txn.rawQuery('''
        SELECT m.*, a.accessory_number, a.name AS accessory_name,
               a.category, a.manufacturer, a.model, a.serial_number
        FROM accessory_movements m
        JOIN asset_accessories a ON a.id = m.accessory_id
        WHERE m.custody_document_id = ?
        ORDER BY m.created_at, a.name
      ''',[documentId]);
    });
  }
  Future<List<Map<String,Object?>>> devices({
    required String actorId,
    required String actorUsername,
  }) async {
    final db=await _database.database;
    return db.transaction((txn) async {
      await _requireActiveUser(txn,actorId,actorUsername);
      return txn.query('devices',orderBy:'name COLLATE NOCASE');
    });
  }
  Future<List<Map<String,Object?>>> employees({
    required String actorId,
    required String actorUsername,
  }) async {
    final db=await _database.database;
    return db.transaction((txn) async {
      await _requireActiveUser(txn,actorId,actorUsername);
      return txn.query('employees',orderBy:'full_name COLLATE NOCASE');
    });
  }
  Future<String> handover({required String employee, String? employeeId, required List<String> deviceIds,
    required String actorId,required String actorUsername,String accessories='',
    Map<String,String> accessoriesByDevice=const {},String notes=''}) =>
    _create(type:'handover',employeeTo:employee,employeeToId:employeeId,deviceIds:deviceIds,actorId:actorId,
      actorUsername:actorUsername,accessories:accessories,accessoriesByDevice:accessoriesByDevice,notes:notes);
  Future<String> returnDevices({required String employee, String? employeeId, required List<String> deviceIds,
    required String actorId,required String actorUsername,String condition='سليم',String accessories='',
    Map<String,String> accessoriesByDevice=const {},String notes=''}) =>
    _create(type:'return',employeeFrom:employee,employeeFromId:employeeId,deviceIds:deviceIds,actorId:actorId,
      actorUsername:actorUsername,condition:condition,accessories:accessories,accessoriesByDevice:accessoriesByDevice,notes:notes);
  Future<String> transfer({required String fromEmployee,required String toEmployee,
    String? fromEmployeeId, String? toEmployeeId, required List<String> deviceIds,required String actorId,required String actorUsername,String accessories='',
    Map<String,String> accessoriesByDevice=const {},String notes=''}) =>
    _create(type:'transfer',employeeFrom:fromEmployee,employeeTo:toEmployee,employeeFromId:fromEmployeeId,employeeToId:toEmployeeId,deviceIds:deviceIds,
      actorId:actorId,actorUsername:actorUsername,accessories:accessories,accessoriesByDevice:accessoriesByDevice,notes:notes);

  Future<String> replaceDevice({required String employee, String? employeeId, required String oldDeviceId,
    required String newDeviceId,required String actorId,required String actorUsername,String condition='سليم',String oldAccessories='',String newAccessories='',String notes=''}) async {
    if(!{'سليم','يحتاج فحص','متضرر'}.contains(condition)) throw ArgumentError('حالة الجهاز عند الاستبدال غير صالحة.');
    if(oldDeviceId==newDeviceId) throw ArgumentError('يجب اختيار جهازين مختلفين للاستبدال.');
    final normalizedEmployee = employee.trim();
    if(normalizedEmployee.isEmpty) throw ArgumentError('اسم الموظف مطلوب لإجراء الاستبدال.');
    final db=await _database.database, now=DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await _requireOperator(txn,actorId,actorUsername);
      final employeeRow=await _resolveEmployee(txn,fullName:normalizedEmployee,employeeId:employeeId,requireActive:true);
      final resolvedEmployee=employeeRow['full_name'].toString(), resolvedEmployeeId=employeeRow['id'].toString();
      final oldD=await _device(txn,oldDeviceId), newD=await _device(txn,newDeviceId);
      _requireAssigned(oldD,resolvedEmployee,resolvedEmployeeId); _requireAvailable(newD);
      final number=await _nextNumber(txn,'REP'), docId=_uuid.v4();
      await txn.insert('custody_documents',{'id':docId,'document_number':number,'document_type':'replacement',
        'employee_from':resolvedEmployee,'employee_to':resolvedEmployee,'employee_from_id':resolvedEmployeeId,'employee_to_id':resolvedEmployeeId,'document_date':now,'status':'completed',
        'notes':notes,'issued_by':actorUsername,'received_by':normalizedEmployee,
        'data_json':jsonEncode({'operation':'replacement','old_accessories':oldAccessories,'new_accessories':newAccessories}),'created_at':now});
      await _item(txn,docId,oldD,'returned',condition,oldAccessories,notes);
      await _item(txn,docId,newD,'handed_over','جهاز بديل',newAccessories,notes);
      await _syncAttachedAccessories(txn, deviceId: oldDeviceId, documentId: docId, documentNumber: number, movementType: 'custody_replacement', fromEmployee: resolvedEmployee, fromEmployeeId: resolvedEmployeeId, toEmployee: null, toEmployeeId: null, actorId: actorId, actorUsername: actorUsername, reason: notes);
      await _syncAttachedAccessories(txn, deviceId: newDeviceId, documentId: docId, documentNumber: number, movementType: 'custody_replacement', fromEmployee: null, fromEmployeeId: null, toEmployee: resolvedEmployee, toEmployeeId: resolvedEmployeeId, actorId: actorId, actorUsername: actorUsername, reason: notes);
      final returnedStatus = condition == 'سليم' ? 'متاح' : condition;
      await txn.update('devices',{'assigned_employee':null,'assigned_employee_id':null,'status':returnedStatus,'updated_at':now},where:'id=?',whereArgs:[oldDeviceId]);
      await txn.update('devices',{'assigned_employee':resolvedEmployee,'assigned_employee_id':resolvedEmployeeId,'status':'بعهدة موظف','updated_at':now},where:'id=?',whereArgs:[newDeviceId]);
      await _movement(txn,oldDeviceId,'replacement_return',now,number,actorId,actorUsername,{'employee':normalizedEmployee,'employee_id':resolvedEmployeeId,'replacement_device_id':newDeviceId,'condition':condition,'returned_accessories':oldAccessories});
      await _movement(txn,newDeviceId,'replacement_handover',now,number,actorId,actorUsername,{'employee':normalizedEmployee,'employee_id':resolvedEmployeeId,'replaced_device_id':oldDeviceId,'issued_accessories':newAccessories});
      await _enqueueCustodyOperation(txn,
        operationId: docId,
        documentId: docId,
        documentNumber: number,
        documentType: 'replacement',
        actorId: actorId,
        actorUsername: actorUsername,
        createdAt: now,
        request: {
          'operationId': docId,
          'employeeToId': resolvedEmployeeId,
          'oldDeviceId': oldDeviceId,
          'newDeviceId': newDeviceId,
          'conditionOnIssue': 'good',
          'conditionOnReturn': _serverCondition(condition),
          'oldAccessories': oldAccessories,
          'newAccessories': newAccessories,
          'notes': notes,
        },
      );
      return number;
    });
  }

  Future<String> _create({required String type,required List<String> deviceIds,
    required String actorId,required String actorUsername,String? employeeFrom,String? employeeTo,
    String? employeeFromId,String? employeeToId,String accessories='',Map<String,String> accessoriesByDevice=const {},String condition='سليم',String notes=''}) async {
    final normalizedFrom = employeeFrom?.trim();
    final normalizedTo = employeeTo?.trim();
    final employee = type == 'return' ? (normalizedFrom ?? '') : (normalizedTo ?? '');
    if(employee.isEmpty) throw ArgumentError('اسم الموظف مطلوب.');
    if(deviceIds.isEmpty) throw ArgumentError('اختر جهازاً واحداً على الأقل.');
    if(type=='return'&&!{'سليم','يحتاج فحص','متضرر'}.contains(condition)) {
      throw ArgumentError('حالة الجهاز عند الإرجاع غير صالحة.');
    }
    if(deviceIds.toSet().length!=deviceIds.length) throw ArgumentError('توجد أجهزة مكررة في الاختيار.');
    if(type=='transfer'&&(normalizedFrom==null||normalizedTo==null||normalizedFrom.isEmpty||
      normalizedTo.isEmpty||((employeeFromId!=null&&employeeToId!=null)?employeeFromId==employeeToId:normalizedFrom==normalizedTo))) {
      throw ArgumentError('يجب تحديد الموظف الحالي والموظف الجديد بشكل صحيح لنقل العهدة.');
    }
    final db=await _database.database, now=DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await _requireOperator(txn,actorId,actorUsername);
      final fromRow=normalizedFrom==null?null:await _resolveEmployee(txn,fullName:normalizedFrom,employeeId:employeeFromId);
      final toRow=normalizedTo==null?null:await _resolveEmployee(txn,fullName:normalizedTo,employeeId:employeeToId,requireActive:type=='handover'||type=='transfer');
      final resolvedFrom=fromRow?['full_name']?.toString(), resolvedFromId=fromRow?['id']?.toString();
      final resolvedTo=toRow?['full_name']?.toString(), resolvedToId=toRow?['id']?.toString();
      final prefix=type=='handover'?'HND':type=='return'?'RTN':'TRF';
      final number=await _nextNumber(txn,prefix), docId=_uuid.v4();
      await txn.insert('custody_documents',{'id':docId,'document_number':number,'document_type':type,
        'employee_from':resolvedFrom,'employee_to':resolvedTo,'employee_from_id':resolvedFromId,'employee_to_id':resolvedToId,'document_date':now,'status':'completed',
        'notes':notes,'issued_by':actorUsername,'received_by':type=='return'?resolvedFrom:resolvedTo,
        'data_json':jsonEncode({'accessories':accessories,'condition':condition}),'created_at':now});
      for(final id in deviceIds) {
        final d=await _device(txn,id);
        final deviceAccessories=accessoriesByDevice[id] ?? accessories;
        if(type=='handover') {
          _requireAvailable(d);
          await txn.update('devices',{'assigned_employee':resolvedTo,'assigned_employee_id':resolvedToId,'status':'بعهدة موظف','updated_at':now},where:'id=?',whereArgs:[id]);
          await _item(txn,docId,d,'handed_over',condition,deviceAccessories,notes);
          await _movement(txn,id,'handover',now,number,actorId,actorUsername,{'employee':resolvedTo,'employee_id':resolvedToId,'accessories':deviceAccessories});
          await _syncAttachedAccessories(txn, deviceId: id, documentId: docId, documentNumber: number, movementType: 'custody_handover', fromEmployee: null, fromEmployeeId: null, toEmployee: resolvedTo, toEmployeeId: resolvedToId, actorId: actorId, actorUsername: actorUsername, reason: notes);
        } else if(type=='return') {
          _requireAssigned(d,resolvedFrom!,resolvedFromId!);
          final returnedStatus = condition == 'سليم' ? 'متاح' : condition;
          await txn.update('devices',{'assigned_employee':null,'assigned_employee_id':null,'status':returnedStatus,'updated_at':now},where:'id=?',whereArgs:[id]);
          await _item(txn,docId,d,'returned',condition,deviceAccessories,notes);
          await _movement(txn,id,'return',now,number,actorId,actorUsername,{'employee':resolvedFrom,'employee_id':resolvedFromId,'condition':condition});
          await _syncAttachedAccessories(txn, deviceId: id, documentId: docId, documentNumber: number, movementType: 'custody_return', fromEmployee: resolvedFrom, fromEmployeeId: resolvedFromId, toEmployee: null, toEmployeeId: null, actorId: actorId, actorUsername: actorUsername, reason: notes);
        } else {
          _requireAssigned(d,resolvedFrom!,resolvedFromId!);
          await txn.update('devices',{'assigned_employee':resolvedTo,'assigned_employee_id':resolvedToId,'status':'بعهدة موظف','updated_at':now},where:'id=?',whereArgs:[id]);
          await _item(txn,docId,d,'transferred',condition,deviceAccessories,notes);
          await _movement(txn,id,'transfer',now,number,actorId,actorUsername,{'from':resolvedFrom,'from_employee_id':resolvedFromId,'to':resolvedTo,'to_employee_id':resolvedToId,'accessories':deviceAccessories});
          await _syncAttachedAccessories(txn, deviceId: id, documentId: docId, documentNumber: number, movementType: 'custody_transfer', fromEmployee: resolvedFrom, fromEmployeeId: resolvedFromId, toEmployee: resolvedTo, toEmployeeId: resolvedToId, actorId: actorId, actorUsername: actorUsername, reason: notes);
        }
      }
      final operationRequest = <String, Object?>{
        'operationId': docId,
        'deviceIds': deviceIds,
        'conditionOnIssue': type == 'return' ? null : _serverCondition(condition),
        'conditionOnReturn': type == 'return' ? _serverCondition(condition) : null,
        'accessories': accessories,
        'accessoriesByDevice': accessoriesByDevice,
        'notes': notes,
        if (resolvedFromId != null) 'employeeFromId': resolvedFromId,
        if (resolvedToId != null) 'employeeToId': resolvedToId,
      };
      await _enqueueCustodyOperation(txn,
        operationId: docId,
        documentId: docId,
        documentNumber: number,
        documentType: type,
        actorId: actorId,
        actorUsername: actorUsername,
        createdAt: now,
        request: operationRequest,
      );
      return number;
    });
  }

  String _serverCondition(String value) => switch (value) {
    'سليم' => 'good',
    'يحتاج فحص' => 'needs_inspection',
    'متضرر' => 'damaged',
    _ => value,
  };

  Future<void> _enqueueCustodyOperation(Transaction txn, {
    required String operationId,
    required String documentId,
    required String documentNumber,
    required String documentType,
    required String actorId,
    required String actorUsername,
    required String createdAt,
    required Map<String, Object?> request,
  }) async {
    await txn.insert('custody_operation_outbox', {
      'operation_id': operationId,
      'document_id': documentId,
      'document_number': documentNumber,
      'document_type': documentType,
      'request_json': jsonEncode(request),
      'actor_id': actorId,
      'actor_username': actorUsername,
      'created_at': createdAt,
      'attempts': 0,
      'last_error': null,
    });
  }

  Future<void> _syncAttachedAccessories(Transaction txn, {
    required String deviceId, required String documentId, required String documentNumber,
    required String movementType, required String? fromEmployee, required String? fromEmployeeId, required String? toEmployee, required String? toEmployeeId,
    required String actorId, required String actorUsername, required String reason,
  }) async {
    final rows = await txn.query('asset_accessories', where: "device_id = ? AND status = 'attached'", whereArgs: [deviceId], orderBy: 'accessory_number COLLATE NOCASE');
    final now = DateTime.now().toUtc().toIso8601String();
    for (final accessory in rows) {
      final accessoryId = accessory['id'].toString();
      await txn.update('asset_accessories', {'assigned_employee': toEmployee, 'assigned_employee_id': toEmployeeId, 'updated_at': now}, where: 'id = ?', whereArgs: [accessoryId]);
      final movementNumber = '$documentNumber-ACC-$accessoryId';
      final detail = {'parent_document': documentNumber, 'device_id': deviceId, 'accessory_number': accessory['accessory_number']};
      await txn.insert('accessory_movements', {
        'id': _uuid.v4(), 'movement_number': movementNumber, 'accessory_id': accessoryId,
        'movement_type': movementType, 'from_device_id': deviceId, 'to_device_id': deviceId,
        'from_employee': fromEmployee, 'to_employee': toEmployee, 'from_employee_id': fromEmployeeId, 'to_employee_id': toEmployeeId, 'warehouse_id': accessory['warehouse_id'],
        'condition': accessory['condition'],
        'reason': reason.trim().isEmpty ? 'حركة ملحق مرتبطة بمحضر العهدة $documentNumber' : reason.trim(),
        'actor_id': actorId, 'actor_username': actorUsername, 'custody_document_id': documentId,
        'data_json': jsonEncode(detail), 'created_at': now,
      });
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'user_id': actorId, 'username': actorUsername,
        'action': 'accessory_$movementType', 'entity_type': 'asset_accessories', 'entity_id': accessoryId,
        'details_json': jsonEncode({'movement_number': movementNumber, 'document_number': documentNumber, 'from_employee': fromEmployee, 'to_employee': toEmployee, ...detail}),
        'created_at': now,
      });
    }
  }
  Future<Map<String,Object?>> _resolveEmployee(Transaction txn,{required String fullName,String? employeeId,bool requireActive=false}) async {
    final normalized=fullName.trim();
    if(normalized.isEmpty) throw ArgumentError('اختر موظفاً من دليل الموظفين.');
    final rows=employeeId==null
      ? await txn.query('employees',columns:['id','full_name','status'],where:'full_name = ? COLLATE NOCASE',whereArgs:[normalized],limit:2)
      : await txn.query('employees',columns:['id','full_name','status'],where:'id = ?',whereArgs:[employeeId],limit:1);
    if(rows.isEmpty) throw StateError('الموظف غير مسجل في دليل الموظفين: $normalized');
    if(rows.length > 1) {
      throw StateError('يوجد أكثر من موظف بالاسم نفسه ($normalized). يجب تمييز الموظفين قبل تنفيذ حركة العهدة لتجنب إسنادها إلى الشخص الخطأ.');
    }
    if(employeeId!=null && rows.first['full_name']?.toString().trim().toLowerCase()!=normalized.toLowerCase()) throw StateError('معرّف الموظف لا يطابق الاسم المحدد.');
    if(requireActive && rows.first['status']?.toString()!='active') throw StateError('لا يمكن تسليم عهدة إلى موظف غير نشط: $normalized');
    return rows.first;
  }
  Future<void> _requireActiveUser(Transaction txn,String actorId,String actorUsername) async {
    final rows=await txn.query('app_users',columns:['username'],
      where:'id = ? AND is_active = 1',whereArgs:[actorId],limit:1);
    if(rows.isEmpty || rows.first['username']!=actorUsername) {
      throw StateError('الحساب غير نشط أو لا يطابق المستخدم المسجل.');
    }
  }
  Future<void> _requireOperator(Transaction txn,String actorId,String actorUsername) async {
    final rows=await txn.query('app_users',columns:['username','role'],
      where:'id = ? AND is_active = 1',whereArgs:[actorId],limit:1);
    if(rows.isEmpty || !{'director','technician'}.contains(rows.first['role']) ||
      rows.first['username']!=actorUsername) {
      throw StateError('تنفيذ عمليات العهدة يتطلب حساب مدير أو فني نشط.');
    }
  }
  Future<Map<String,Object?>> _device(Transaction txn,String id) async {
    final rows=await txn.query('devices',where:'id=?',whereArgs:[id],limit:1);
    if(rows.isEmpty) throw StateError('أحد الأجهزة المحددة غير موجود.');
    return rows.first;
  }
  void _requireAvailable(Map<String,Object?> d) {
    final assigned=d['assigned_employee']?.toString().trim()??'';
    final status=d['status']?.toString()??'';
    // Fail closed: a blank or unknown status must never be treated as available.
    if(assigned.isNotEmpty || d['assigned_employee_id']!=null || status!='متاح') {
      throw StateError('الجهاز ${d['name']} ليس متاحاً للتسليم.');
    }
  }
  void _requireAssigned(Map<String,Object?> d,String employee,String employeeId) {
    final assignedId=d['assigned_employee_id']?.toString();
    if(employee.trim().isEmpty || assignedId==null || assignedId!=employeeId || (d['assigned_employee']?.toString().trim()??'')!=employee.trim()) {
      throw StateError('الجهاز ${d['name']} ليس بعهدة الموظف $employee.');
    }
  }
  Future<String> _nextNumber(Transaction txn,String prefix) async {
    final d=DateTime.now();
    final stamp='${d.year}${d.month.toString().padLeft(2,'0')}${d.day.toString().padLeft(2,'0')}';
    final rows=await txn.rawQuery('SELECT COUNT(*) AS total FROM custody_documents WHERE document_number LIKE ?',['$prefix-$stamp-%']);
    final n=(rows.first['total'] as int? ?? 0)+1;
    return '$prefix-$stamp-${n.toString().padLeft(4,'0')}';
  }
  Future<void> _item(Transaction txn,String docId,Map<String,Object?> d,String action,
      String condition,String accessories,String notes) async {
    await txn.insert('custody_document_items',{'id':_uuid.v4(),'document_id':docId,'device_id':d['id'],
      'asset_number':d['asset_number'],'device_name':d['name'],'serial_number':d['serial_number'],
      'barcode':d['barcode'],'action':action,'condition':condition,'accessories':accessories,'notes':notes});
  }
  Future<void> _movement(Transaction txn,String deviceId,String type,String date,String number,
      String actorId,String username,Map<String,Object?> details) async {
    await txn.insert('movements',{'id':_uuid.v4(),'reference_number':number,'type':type,
      'device_id':deviceId,'date':date,'data_json':jsonEncode(details),'created_at':date});
    await txn.insert('audit_logs',{'id':_uuid.v4(),'user_id':actorId,'username':username,
      'action':type,'entity_type':'devices','entity_id':deviceId,
      'details_json':jsonEncode({'document':number,...details}),'created_at':date});
  }
}
