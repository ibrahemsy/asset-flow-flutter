import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';
import 'local_database.dart';

class LocalNetworkService {
  LocalNetworkService({LocalDatabase? database}) : _database = database ?? LocalDatabase.instance;
  final LocalDatabase _database;
  static const _uuid = Uuid();

  Future<void> _requireActiveUser(
    Transaction txn, {
    required String actorId,
    required String username,
  }) async {
    final users = await txn.query(
      'app_users',
      columns: ['username'],
      where: 'id = ? AND is_active = 1',
      whereArgs: [actorId],
      limit: 1,
    );
    if (users.isEmpty || users.first['username'] != username) {
      throw StateError('الحساب غير نشط أو لا يطابق المستخدم المسجل.');
    }
  }

  Future<void> _requireOperator(
    Transaction txn, {
    required String actorId,
    required String username,
  }) async {
    await _requireActiveUser(txn, actorId: actorId, username: username);
    final users = await txn.query(
      'app_users',
      columns: ['role'],
      where: 'id = ? AND is_active = 1',
      whereArgs: [actorId],
      limit: 1,
    );
    if (users.isEmpty || !{'director', 'technician'}.contains(users.first['role'])) {
      throw StateError('هذه العملية تتطلب حساب مدير أو فني نشط.');
    }
  }

  Future<List<Map<String,Object?>>> switches({required String actorId, required String username}) async {
    final db=await _database.database;
    return db.transaction((txn) async {
      await _requireActiveUser(txn, actorId: actorId, username: username);
      return txn.query('network_switches',orderBy:'switch_number COLLATE NOCASE');
    });
  }
  Future<List<Map<String,Object?>>> assignments({required String actorId, required String username}) async {
    final db=await _database.database;
    return db.transaction((txn) async {
      await _requireActiveUser(txn, actorId: actorId, username: username);
      return txn.rawQuery('''
        SELECT p.id,p.switch_id,p.port_number,p.device_id,s.switch_number,s.name AS switch_name,
               d.name AS device_name,d.asset_number
        FROM network_switch_ports p
        JOIN network_switches s ON s.id=p.switch_id
        LEFT JOIN devices d ON d.id=p.device_id
        ORDER BY s.switch_number,p.port_number
      ''');
    });
  }
  Future<List<Map<String,Object?>>> unassignedDevices({required String actorId, required String username}) async {
    final db=await _database.database;
    return db.transaction((txn) async {
      await _requireActiveUser(txn, actorId: actorId, username: username);
      return txn.rawQuery('''
        SELECT d.id,d.name,d.asset_number FROM devices d
        LEFT JOIN network_switch_ports p ON p.device_id=d.id
        WHERE p.id IS NULL ORDER BY d.name
      ''');
    });
  }
  /// Creates the physical port register for a switch without requiring
  /// devices to exist or be assigned yet. Existing ports are preserved.
  Future<int> ensurePortsForSwitch({
    required String switchId,
    required String actorId,
    required String username,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      final rows = await txn.query(
        'network_switches',
        columns: ['ports_count'],
        where: 'id = ?',
        whereArgs: [switchId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('السويتش المحدد غير موجود.');
      final count = rows.first['ports_count'] as int;
      if (count < 1 || count > 4096) throw StateError('سعة السويتش خارج المجال المسموح (1 إلى 4096 منفذاً).');
      var created = 0;
      for (var number = 1; number <= count; number++) {
        final existing = await txn.query(
          'network_switch_ports',
          columns: ['id'],
          where: 'switch_id = ? AND port_number = ?',
          whereArgs: [switchId, number],
          limit: 1,
        );
        if (existing.isNotEmpty) continue;
        await txn.insert('network_switch_ports', {
          'id': _uuid.v4(),
          'switch_id': switchId,
          'port_number': number,
          'device_id': null,
          'data_json': '{}',
        });
        created++;
      }
      await txn.insert('audit_logs', {
        'id': _uuid.v4(),
        'user_id': actorId,
        'username': username,
        'action': 'initialize_switch_ports',
        'entity_type': 'network_switches',
        'entity_id': switchId,
        'details_json': '{"created_ports":$created,"total_ports":$count}',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      return created;
    });
  }

  Future<void> assignDevice({
    required String switchId, required int portNumber, required String deviceId,
    required String actorId, required String username,
  }) async {
    if(portNumber<1) throw ArgumentError('رقم المنفذ يجب أن يبدأ من 1.');
    final db=await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      final sw=await txn.query('network_switches',columns:['ports_count'],where:'id=?',whereArgs:[switchId],limit:1);
      if(sw.isEmpty) throw StateError('السويتش المحدد غير موجود.');
      final max=sw.first['ports_count'] as int;
      if(max<1||max>4096) throw StateError('سعة السويتش خارج المجال المسموح.');
      if(portNumber>max) throw RangeError('هذا السويتش يحتوي على $max منفذاً فقط.');
      final portRows=await txn.query('network_switch_ports',where:'switch_id=? AND port_number=?',whereArgs:[switchId,portNumber],limit:1);
      if(portRows.isNotEmpty && portRows.first['device_id'] != null) {
        throw StateError('رقم المنفذ مستخدم مسبقاً على هذا السويتش.');
      }
      final assigned=await txn.query('network_switch_ports',columns:['id'],where:'device_id=?',whereArgs:[deviceId],limit:1);
      if(assigned.isNotEmpty) throw StateError('هذا الجهاز مرتبط بمنفذ آخر بالفعل.');
      final device=await txn.query('devices',columns:['id'],where:'id=?',whereArgs:[deviceId],limit:1);
      if(device.isEmpty) throw StateError('الجهاز المحدد غير موجود.');
      if(portRows.isNotEmpty) {
        await txn.update('network_switch_ports',{'device_id':deviceId},
          where:'id=? AND device_id IS NULL',whereArgs:[portRows.first['id']]);
      } else {
        await txn.insert('network_switch_ports',{
          'id':_uuid.v4(),'switch_id':switchId,'port_number':portNumber,'device_id':deviceId,'data_json':'{}',
        },conflictAlgorithm:ConflictAlgorithm.abort);
      }
      await txn.insert('audit_logs',{
        'id':_uuid.v4(),'user_id':actorId,'username':username,'action':'assign_port',
        'entity_type':'network_switch_ports','entity_id':deviceId,
        'details_json':'{"switch_id":"$switchId","port_number":$portNumber}',
        'created_at':DateTime.now().toUtc().toIso8601String(),
      });
    });
  }
  Future<void> deleteSwitch({
    required String switchId,
    required String actorId,
    required String username,
  }) async {
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireOperator(txn, actorId: actorId, username: username);
      final switches = await txn.query(
        'network_switches',
        columns: ['switch_number'],
        where: 'id = ?',
        whereArgs: [switchId],
        limit: 1,
      );
      if (switches.isEmpty) return;
      final linked = await txn.query(
        'network_switch_ports',
        columns: ['id'],
        where: 'switch_id = ? AND device_id IS NOT NULL',
        whereArgs: [switchId],
        limit: 1,
      );
      if (linked.isNotEmpty) {
        throw StateError('لا يمكن حذف السويتش قبل إلغاء ربط الأجهزة من منافذه.');
      }
      await txn.delete('network_switches', where: 'id = ?', whereArgs: [switchId]);
      await txn.insert('audit_logs', {
        'id': _uuid.v4(),
        'user_id': actorId,
        'username': username,
        'action': 'delete_network_switch',
        'entity_type': 'network_switches',
        'entity_id': switchId,
        'details_json': jsonEncode({
          'switch_number': switches.first['switch_number'],
          'empty_ports_removed': true,
        }),
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<void> unassign(String id,{required String actorId,required String username}) async {
    final db=await _database.database;
    await db.transaction((txn)async{
      await _requireOperator(txn, actorId: actorId, username: username);
      final rows=await txn.query('network_switch_ports',where:'id=?',whereArgs:[id],limit:1);
      if(rows.isEmpty)return;
      final deviceId = rows.first['device_id'];
      if (deviceId == null) return;
      await txn.update(
        'network_switch_ports',
        {'device_id': null},
        where: 'id = ?',
        whereArgs: [id],
      );
      await txn.insert('audit_logs',{
        'id':_uuid.v4(),'user_id':actorId,'username':username,'action':'unassign_port',
        'entity_type':'network_switch_ports','entity_id':deviceId,
        'details_json':'{}','created_at':DateTime.now().toUtc().toIso8601String(),
      });
    });
  }
}
