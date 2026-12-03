import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/models.dart';

class LocalUser {
  final String id;
  final String email;
  final String displayName;
  final String role;
  const LocalUser({required this.id, required this.email, required this.displayName, required this.role});
  Map<String, dynamic> get userMetadata => {'display_name': displayName};
}

class LocalDatabaseService {
  LocalDatabaseService._();
  static final LocalDatabaseService _instance = LocalDatabaseService._();
  factory LocalDatabaseService() => _instance;
  static Database? _database;
  static LocalUser? _currentUser;

  static Future<void> initialize() async {
    if (_database != null) return;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final support = await getApplicationSupportDirectory();
    final folder = Directory(p.join(support.path, 'AssetFlow'));
    if (!await folder.exists()) await folder.create(recursive: true);
    _database = await databaseFactory.openDatabase(
      p.join(folder.path, 'asset_flow.sqlite'),
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute('CREATE TABLE records (bucket TEXT NOT NULL, id TEXT NOT NULL, payload TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY(bucket,id))');
          await db.execute('CREATE TABLE users (id TEXT PRIMARY KEY, email TEXT NOT NULL UNIQUE COLLATE NOCASE, display_name TEXT NOT NULL, role TEXT NOT NULL, salt TEXT NOT NULL, password_hash TEXT NOT NULL, created_at TEXT NOT NULL)');
          await db.execute('CREATE TABLE app_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
          await db.execute('CREATE INDEX records_bucket_idx ON records(bucket)');
        },
      ),
    );
    await LocalDatabaseService()._restoreSession();
  }

  Database get _db {
    final value = _database;
    if (value == null) throw StateError('قاعدة البيانات المحلية غير مهيأة');
    return value;
  }

  LocalUser? get currentUser => _currentUser;
  String get userName => _currentUser?.displayName ?? 'مستخدم';
  String? get userEmail => _currentUser?.email;

  LocalUser _fromUser(Map<String, Object?> row) => LocalUser(
    id: row['id']! as String,
    email: row['email']! as String,
    displayName: row['display_name']! as String,
    role: row['role']! as String,
  );

  Future<void> _restoreSession() async {
    final meta = await _db.query('app_meta', where: 'key = ?', whereArgs: ['current_user_id'], limit: 1);
    if (meta.isEmpty) return;
    final users = await _db.query('users', where: 'id = ?', whereArgs: [meta.first['value']], limit: 1);
    if (users.isNotEmpty) _currentUser = _fromUser(users.first);
  }

  Future<bool> needsInitialAdmin() async {
    final rows = await _db.rawQuery('SELECT COUNT(*) AS total FROM users');
    return (rows.first['total'] as int? ?? 0) == 0;
  }

  String _salt() {
    final random = Random.secure();
    return List<int>.generate(24, (_) => random.nextInt(256)).map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  }

  String _hash(String salt, String password) => sha256.convert(utf8.encode(salt + ':' + password)).toString();

  Future<void> createInitialAdmin({required String email, required String password, required String displayName}) async {
    if (!await needsInitialAdmin()) throw StateError('تم إنشاء المدير الأول مسبقاً');
    final cleanEmail = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(cleanEmail)) throw ArgumentError('يرجى إدخال بريد إلكتروني صحيح');
    if (password.length < 10) throw ArgumentError('كلمة المرور يجب ألا تقل عن 10 أحرف');
    final salt = _salt();
    final id = 'usr_' + DateTime.now().microsecondsSinceEpoch.toString();
    await _db.insert('users', {
      'id': id, 'email': cleanEmail,
      'display_name': displayName.trim().isEmpty ? 'مدير النظام' : displayName.trim(),
      'role': 'admin', 'salt': salt, 'password_hash': _hash(salt, password),
      'created_at': DateTime.now().toIso8601String(),
    });
    await _setSession(id);
  }

  Future<void> signInWithEmail(String email, String password) async {
    final rows = await _db.query('users', where: 'email = ? COLLATE NOCASE', whereArgs: [email.trim()], limit: 1);
    if (rows.isEmpty) throw StateError('البريد الإلكتروني أو كلمة المرور غير صحيحة');
    final row = rows.first;
    if (_hash(row['salt']! as String, password) != row['password_hash']) throw StateError('البريد الإلكتروني أو كلمة المرور غير صحيحة');
    await _setSession(row['id']! as String);
  }

  Future<void> _setSession(String id) async {
    final rows = await _db.query('users', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) throw StateError('المستخدم غير موجود');
    _currentUser = _fromUser(rows.first);
    await _db.insert('app_meta', {'key': 'current_user_id', 'value': id}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> signOut() async {
    _currentUser = null;
    await _db.delete('app_meta', where: 'key = ?', whereArgs: ['current_user_id']);
  }

  Future<String?> currentAppRole() async => _currentUser?.role;
  Future<bool> isSystemAdmin() async => _currentUser?.role == 'admin';

  Future<void> _save(String bucket, String id, Map<String, dynamic> value) async {
    final data = Map<String, dynamic>.from(value)..['id'] = id;
    await _db.insert('records', {
      'bucket': bucket, 'id': id, 'payload': jsonEncode(data),
      'updated_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _delete(String bucket, String id) async {
    await _db.delete('records', where: 'bucket = ? AND id = ?', whereArgs: [bucket, id]);
  }

  Future<List<Map<String, dynamic>>> _all(String bucket) async {
    final rows = await _db.query('records', where: 'bucket = ?', whereArgs: [bucket], orderBy: 'updated_at DESC');
    return rows.map((r) => Map<String, dynamic>.from(jsonDecode(r['payload']! as String) as Map)).toList();
  }

  Future<void> _audit(String action, String entity, String id, String details) async {
    final entry = AuditLog(
      id: 'log_' + DateTime.now().microsecondsSinceEpoch.toString(),
      action: action, entity: entity, entityId: id, userName: userName,
      userEmail: userEmail ?? '', timestamp: DateTime.now().toIso8601String(), details: details,
    );
    await _save('audit_logs', entry.id, entry.toMap());
  }

  Future<void> submitOrCommit({
    required String table, required String actionType, required String title,
    required String details, required Map<String, dynamic> payload, String? targetDocId,
  }) async {
    if (_currentUser == null) throw StateError('يجب تسجيل الدخول أولاً');
    const allowed = {'devices','custody_cards','movements','maintenance_tickets','phone_directory','telecom_networks','network_switches'};
    if (!allowed.contains(table)) throw ArgumentError('جدول غير مسموح');
    final id = (payload['id'] ?? targetDocId ?? '').toString();
    if (id.isEmpty) throw ArgumentError('معرّف السجل مفقود');
    if (_currentUser!.role == 'admin') {
      if (actionType.startsWith('delete')) {
        await _delete(table, id);
      } else {
        if (table == 'network_switches') _validateSwitch(payload);
        await _save(table, id, payload);
      }
      await _audit(title, table, id, details);
    } else {
      final req = PendingRequest(
        id: 'req_' + DateTime.now().microsecondsSinceEpoch.toString(),
        actionType: actionType, title: title, details: details,
        requesterUid: _currentUser!.id, requesterEmail: _currentUser!.email,
        requesterName: _currentUser!.displayName, payload: payload,
        targetCollection: table, targetDocId: id, status: 'pending',
        createdAt: DateTime.now().toIso8601String(),
      );
      await _save('pending_requests', req.id, req.toMap());
    }
  }

  void _validateSwitch(Map<String, dynamic> item) {
    final maxPorts = int.tryParse((item['portsCount'] ?? item['ports_count'] ?? '').toString());
    if (maxPorts == null || maxPorts < 1) throw ArgumentError('عدد منافذ السويتش غير صالح');
    final seenPorts = <int>{};
    final seenDevices = <String>{};
    final mappings = item['portMappings'] ?? item['port_mappings'];
    if (mappings is! List) return;
    for (final raw in mappings) {
      if (raw is! Map) continue;
      final m = Map<String, dynamic>.from(raw);
      final rawPort = (m['portNumber'] ?? m['port_number'] ?? '').toString().trim();
      final device = (m['deviceId'] ?? m['device_id'] ?? '').toString().trim();
      // Empty port numbers are allowed so devices can be registered before
      // their physical switch port has been assigned.
      if (rawPort.isNotEmpty) {
        final port = int.tryParse(rawPort);
        if (port == null || port < 1 || port > maxPorts || !seenPorts.add(port)) {
          throw ArgumentError('أرقام المنافذ يجب أن تكون صحيحة وغير مكررة وضمن عدد منافذ السويتش');
        }
      }
      if (device.isNotEmpty && !seenDevices.add(device)) {
        throw ArgumentError('لا يمكن ربط الجهاز نفسه بأكثر من منفذ');
      }
    }
  }

  Future<List<Device>> fetchDevices() async => (await _all('devices')).map((m) => Device.fromMap(m, m['id'].toString())).toList();
  Future<List<CustodyCard>> fetchCustodyCards() async => (await _all('custody_cards')).map((m) => CustodyCard.fromMap(m, m['id'].toString())).toList();
  Future<List<Movement>> fetchMovements() async => (await _all('movements')).map((m) => Movement.fromMap(m, m['id'].toString())).toList();
  Future<List<MaintenanceTicket>> fetchTickets() async => (await _all('maintenance_tickets')).map((m) => MaintenanceTicket.fromMap(m, m['id'].toString())).toList();
  Future<List<AuditLog>> fetchAuditLogs() async => (await _all('audit_logs')).map((m) => AuditLog.fromMap(m, m['id'].toString())).toList();
  Future<List<PhoneDirectoryEntry>> fetchPhones() async => (await _all('phone_directory')).map((m) => PhoneDirectoryEntry.fromMap(m, m['id'].toString())).toList();
  Future<List<TelecomNetworkInfo>> fetchNetworks() async => (await _all('telecom_networks')).map((m) => TelecomNetworkInfo.fromMap(m, m['id'].toString())).toList();
  Future<List<Map<String, dynamic>>> fetchNetworkSwitches() => _all('network_switches');
  Future<List<PendingRequest>> fetchPendingRequests() async => (await _all('pending_requests')).map((m) => PendingRequest.fromMap(m, m['id'].toString())).toList();

  Future<void> saveDevice(Device d) => submitOrCommit(table:'devices', actionType:'add_device', title:'تسجيل/تعديل جهاز', details:'الجهاز: ' + d.name + ' (' + d.serialNumber + ')', payload:{'id':d.id, ...d.toMap()});
  Future<void> deleteDevice(String id, String name) => submitOrCommit(table:'devices', actionType:'delete_device', title:'حذف جهاز', details:name, payload:{'id':id});
  Future<void> saveCustodyCard(CustodyCard c) => submitOrCommit(table:'custody_cards', actionType:'add_custody', title:'حفظ بطاقة عهدة', details:c.employeeName + ' (' + c.cardNumber + ')', payload:{'id':c.id, ...c.toMap()});
  Future<void> deleteCustodyCard(String id, String name) => submitOrCommit(table:'custody_cards', actionType:'delete_custody', title:'حذف بطاقة عهدة', details:name, payload:{'id':id});
  Future<void> saveMovement(Movement m) => submitOrCommit(table:'movements', actionType:'add_movement', title:'سند حركة', details:m.referenceNumber, payload:{'id':m.id, ...m.toMap()});
  Future<void> saveTicket(MaintenanceTicket t) => submitOrCommit(table:'maintenance_tickets', actionType:'add_ticket', title:'بلاغ صيانة', details:t.ticketNumber, payload:{'id':t.id, ...t.toMap()});
  Future<void> deleteTicket(String id, String no) => submitOrCommit(table:'maintenance_tickets', actionType:'delete_ticket', title:'حذف بلاغ', details:no, payload:{'id':id});
  Future<void> savePhone(PhoneDirectoryEntry e) => submitOrCommit(table:'phone_directory', actionType:'add_phone', title:'رقم هاتف', details:e.phoneNumber, payload:{'id':e.id, ...e.toMap()});
  Future<void> deletePhone(String id, String name) => submitOrCommit(table:'phone_directory', actionType:'delete_phone', title:'حذف رقم هاتف', details:name, payload:{'id':id});
  Future<void> saveNetwork(TelecomNetworkInfo n) => submitOrCommit(table:'telecom_networks', actionType:'add_network', title:'شبكة', details:n.name, payload:{'id':n.id, ...n.toMap()});
  Future<void> deleteNetwork(String id, String name) => submitOrCommit(table:'telecom_networks', actionType:'delete_network', title:'حذف شبكة', details:name, payload:{'id':id});
  Future<void> saveNetworkSwitch(Map<String, dynamic> item) => submitOrCommit(table:'network_switches', actionType:'save_network_switch', title:'حفظ سويتش شبكة', details:(item['name'] ?? item['switchNumber'] ?? item['id']).toString(), payload:item);
  Future<void> deleteNetworkSwitch(String id, String name) => submitOrCommit(table:'network_switches', actionType:'delete_network_switch', title:'حذف سويتش شبكة', details:name, payload:{'id':id});

  Future<void> approveRequest(PendingRequest req) async {
    if (!await isSystemAdmin()) throw Exception('صلاحية مدير النظام فقط');
    if (req.actionType.startsWith('delete')) {
      await _delete(req.targetCollection, req.targetDocId ?? req.payload['id']?.toString() ?? '');
    } else {
      if (req.targetCollection == 'network_switches') _validateSwitch(req.payload);
      await _save(req.targetCollection, req.targetDocId ?? req.id, req.payload);
    }
    final updated = req.toMap()..['status']='approved'..['reviewedAt']=DateTime.now().toIso8601String()..['reviewedBy']=userName;
    await _save('pending_requests', req.id, updated);
    await _audit('اعتماد طلب', req.targetCollection, req.targetDocId ?? req.id, req.details);
  }

  Future<void> rejectRequest(String id, String reason) async {
    if (!await isSystemAdmin()) throw StateError('صلاحية مدير النظام فقط');
    final rows = await _all('pending_requests');
    final found = rows.where((r) => r['id'] == id).firstOrNull;
    if (found == null) throw StateError('الطلب غير موجود');
    if (found['status'] != 'pending') throw StateError('تمت مراجعة هذا الطلب مسبقاً');
    found['status'] = 'rejected';
    found['reviewedAt'] = DateTime.now().toIso8601String();
    found['reviewedBy'] = userName;
    found['rejectionReason'] = reason.trim();
    await _save('pending_requests', id, found);
    await _audit('رفض طلب', found['targetCollection']?.toString() ?? 'pending_requests', id, reason.trim());
  }


  Future<List<LocalUser>> fetchUsers() async {
    final rows = await _db.query('users', orderBy: 'created_at ASC');
    return rows.map(_fromUser).toList();
  }

  Future<void> createLocalUser({
    required String email,
    required String password,
    required String displayName,
    String role = 'technician',
  }) async {
    if (!await isSystemAdmin()) throw StateError('صلاحية مدير النظام فقط');
    final cleanEmail = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(cleanEmail)) {
      throw ArgumentError('يرجى إدخال بريد إلكتروني صحيح');
    }
    if (password.length < 10) throw ArgumentError('كلمة المرور يجب ألا تقل عن 10 أحرف');
    if (!{'technician', 'admin'}.contains(role)) throw ArgumentError('الدور غير صالح');
    final salt = _salt();
    final id = 'usr_' + DateTime.now().microsecondsSinceEpoch.toString();
    await _db.insert('users', {
      'id': id,
      'email': cleanEmail,
      'display_name': displayName.trim().isEmpty ? cleanEmail.split('@').first : displayName.trim(),
      'role': role,
      'salt': salt,
      'password_hash': _hash(salt, password),
      'created_at': DateTime.now().toIso8601String(),
    });
    await _audit('إنشاء مستخدم محلي', 'users', id, cleanEmail);
  }

  Future<void> deleteLocalUser(String id) async {
    if (!await isSystemAdmin()) throw StateError('صلاحية مدير النظام فقط');
    if (_currentUser?.id == id) throw ArgumentError('لا يمكن حذف الحساب المستخدم حالياً');
    final rows = await _db.query('users', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return;
    if (rows.first['role'] == 'admin') {
      final admins = await _db.query('users', where: 'role = ?', whereArgs: ['admin']);
      if (admins.length <= 1) throw ArgumentError('يجب الاحتفاظ بمدير نظام واحد على الأقل');
    }
    await _db.delete('users', where: 'id = ?', whereArgs: [id]);
    await _audit('حذف مستخدم محلي', 'users', id, rows.first['email'].toString());
  }

  Future<String> get databasePath async {
    final support = await getApplicationSupportDirectory();
    return p.join(support.path, 'AssetFlow', 'asset_flow.sqlite');
  }

  Future<void> backupTo(File destination) async {
    await _db.execute('PRAGMA wal_checkpoint(FULL)');
    await File(await databasePath).copy(destination.path);
  }
}
