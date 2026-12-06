import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/models.dart';
import '../utils/network_switch_validator.dart';
import '../utils/device_identity_validator.dart';
import '../utils/record_identity_validator.dart';
import '../utils/record_action_validator.dart';
import '../utils/device_switch_link_cleanup.dart';
import '../utils/backup_validator.dart';
import '../utils/catalog_value_normalizer.dart';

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
  static const LocalUser _sharedAccessUser = LocalUser(
    id: 'shared-local-user', email: '', displayName: 'مستخدم مشترك', role: 'admin',
  );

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
        version: 2,
        onCreate: (db, version) async {
          await db.execute('CREATE TABLE records (bucket TEXT NOT NULL, id TEXT NOT NULL, payload TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY(bucket,id))');
          await db.execute('CREATE TABLE users (id TEXT PRIMARY KEY, email TEXT NOT NULL UNIQUE COLLATE NOCASE, display_name TEXT NOT NULL, role TEXT NOT NULL, salt TEXT NOT NULL, password_hash TEXT NOT NULL, created_at TEXT NOT NULL)');
          await db.execute('CREATE TABLE app_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
          await db.execute('CREATE INDEX records_bucket_idx ON records(bucket)');
          await db.execute('CREATE TABLE catalog_entries (category TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY(category, value))');
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute('CREATE TABLE IF NOT EXISTS catalog_entries (category TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY(category, value))');
          }
        },
      ),
    );
    // Shared workstation mode: all local users enter directly with full permissions.
    // Existing account rows are retained for compatibility, but are no longer used.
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
    _currentUser = _sharedAccessUser;
  }

  Future<bool> needsInitialAdmin() async => false;

  Future<void> createInitialAdmin({required String email, required String password, required String displayName}) async {
    throw UnsupportedError('لا توجد حسابات أو شاشة تسجيل دخول في وضع الاستخدام المشترك.');
  }

  Future<void> signInWithEmail(String email, String password) async {
    throw UnsupportedError('تسجيل الدخول غير مستخدم؛ افتح البرنامج مباشرة.');
  }

  Future<void> signOut() async {
    // There is no sign-in session in shared workstation mode.
    _currentUser = _sharedAccessUser;
  }

  Future<String?> currentAppRole() async => 'admin';
  Future<bool> isSystemAdmin() async => true;

  Future<void> _save(
    String bucket,
    String id,
    Map<String, dynamic> value, {
    DatabaseExecutor? executor,
  }) async {
    final data = Map<String, dynamic>.from(value)..['id'] = id;
    await (executor ?? _db).insert('records', {
      'bucket': bucket, 'id': id, 'payload': jsonEncode(data),
      'updated_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _delete(String bucket, String id, {DatabaseExecutor? executor}) async {
    final db = executor ?? _db;
    if (bucket == 'devices') {
      final deviceRows = await db.query(
        'records',
        where: 'bucket = ? AND id = ?',
        whereArgs: ['devices', id],
        limit: 1,
      );
      if (deviceRows.isNotEmpty) {
        final device = Map<String, dynamic>.from(
          jsonDecode(deviceRows.first['payload']! as String) as Map,
        );
        final deviceName = (device['name'] ?? id).toString();
        final switchRows = await db.query(
          'records',
          where: 'bucket = ?',
          whereArgs: ['network_switches'],
        );
        for (final row in switchRows) {
          final current = Map<String, dynamic>.from(
            jsonDecode(row['payload']! as String) as Map,
          );
          final updated = detachDeviceFromSwitchMappings(
            current,
            deviceId: id,
            fallbackName: deviceName,
          );
          if (jsonEncode(updated) != jsonEncode(current)) {
            await _save(
              'network_switches',
              row['id']! as String,
              updated,
              executor: db,
            );
          }
        }
      }
    }
    await db.delete(
      'records',
      where: 'bucket = ? AND id = ?',
      whereArgs: [bucket, id],
    );
  }

  Future<List<Map<String, dynamic>>> _all(String bucket) async {
    final rows = await _db.query('records', where: 'bucket = ?', whereArgs: [bucket], orderBy: 'updated_at DESC');
    return rows.map((r) => Map<String, dynamic>.from(jsonDecode(r['payload']! as String) as Map)).toList();
  }

  Future<void> _audit(
    String action,
    String entity,
    String id,
    String details, {
    DatabaseExecutor? executor,
  }) async {
    final entry = AuditLog(
      id: 'log_' + DateTime.now().microsecondsSinceEpoch.toString(),
      action: action, entity: entity, entityId: id, userName: userName,
      userEmail: userEmail ?? '', timestamp: DateTime.now().toIso8601String(), details: details,
    );
    await _save('audit_logs', entry.id, entry.toMap(), executor: executor);
  }

  Future<void> _validateUniqueRecord(
    DatabaseExecutor executor,
    String bucket,
    Map<String, dynamic> payload,
    String field,
    String label,
  ) async {
    final rows = await executor.query('records', where: 'bucket = ?', whereArgs: [bucket]);
    final existing = rows
        .map((row) => Map<String, dynamic>.from(
              jsonDecode(row['payload']! as String) as Map,
            ))
        .toList();
    validateUniqueRecordField(
      candidate: payload,
      existing: existing,
      field: field,
      label: label,
    );
  }

  Future<void> submitOrCommit({
    required String table, required String actionType, required String title,
    required String details, required Map<String, dynamic> payload, String? targetDocId,
  }) async {
    const allowed = {'devices','custody_cards','movements','maintenance_tickets','phone_directory','telecom_networks','network_switches'};
    if (!allowed.contains(table)) throw ArgumentError('جدول غير مسموح');
    if (!isSupportedRecordAction(table, actionType)) {
      throw ArgumentError('العملية غير مسموحة لهذا النوع من السجلات');
    }
    final id = (payload['id'] ?? targetDocId ?? '').toString();
    if (id.isEmpty) throw ArgumentError('معرّف السجل مفقود');
    if (_currentUser!.role == 'admin') {
      await _db.transaction((txn) async {
        if (actionType.startsWith('delete')) {
          await _delete(table, id, executor: txn);
        } else {
          if (table == 'devices') {
            final rows = await txn.query('records', where: 'bucket = ?', whereArgs: ['devices']);
            final existing = rows
                .map((row) => Map<String, dynamic>.from(
                      jsonDecode(row['payload']! as String) as Map,
                    ))
                .toList();
            validateDeviceIdentity(payload, existing);
          }
          const uniqueFields = <String, (String, String)>{
            'custody_cards': ('cardNumber', 'رقم بطاقة العهدة'),
            'movements': ('referenceNumber', 'رقم سند الحركة'),
            'maintenance_tickets': ('ticketNumber', 'رقم بلاغ الصيانة'),
            'phone_directory': ('phoneNumber', 'رقم الهاتف'),
          };
          final uniqueField = uniqueFields[table];
          if (uniqueField != null) {
            await _validateUniqueRecord(
              txn, table, payload, uniqueField.$1, uniqueField.$2,
            );
          }
          if (table == 'network_switches') {
            final switchRows = await txn.query('records', where: 'bucket = ?', whereArgs: ['network_switches']);
            final switches = switchRows.map((row) => Map<String, dynamic>.from(
              jsonDecode(row['payload']! as String) as Map,
            )).toList();
            validateNetworkSwitch(payload, existing: switches);
            validateDeviceAssignmentsAcrossSwitches(payload, existingSwitches: switches);
            final deviceRows = await txn.query('records', where: 'bucket = ?', whereArgs: ['devices']);
            final knownDeviceIds = deviceRows.map((row) => row['id'].toString()).toSet();
            validateSwitchDeviceReferences(payload, knownDeviceIds: knownDeviceIds);
          }
          await _save(table, id, payload, executor: txn);
        }
        await _audit(title, table, id, details, executor: txn);
      });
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



  /// Imports a complete Excel batch in one transaction. Either every record
  /// and its audit entry is stored, or none of the batch is committed.
  Future<void> importRecordsAtomically({
    required String bucket,
    required List<Map<String, dynamic>> records,
  }) async {
    const supportedBuckets = {'devices', 'custody_cards', 'movements', 'maintenance_tickets', 'phone_directory', 'telecom_networks', 'network_switches'};
    if (!supportedBuckets.contains(bucket)) {
      throw ArgumentError('استيراد هذا النوع من السجلات غير مدعوم');
    }
    if (records.isEmpty) throw ArgumentError('لا توجد سجلات للاستيراد');

    await _db.transaction((txn) async {
      final rows = await txn.query(
        'records',
        where: 'bucket = ?',
        whereArgs: [bucket],
      );
      final existing = rows
          .map((row) => Map<String, dynamic>.from(
                jsonDecode(row['payload']! as String) as Map,
              ))
          .toList();

      final seenIds = <String>{};
      for (var index = 0; index < records.length; index++) {
        final payload = Map<String, dynamic>.from(records[index]);
        final id = (payload['id'] ?? '').toString().trim();
        if (id.isEmpty) {
          throw ArgumentError('معرّف السجل مفقود في الصف ${index + 1}');
        }
        if (!seenIds.add(id)) {
          throw ArgumentError('معرّف مكرر داخل ملف الاستيراد في الصف ${index + 1}');
        }

        if (bucket == 'devices') {
          validateDeviceIdentity(payload, existing);
        } else if (bucket == 'network_switches') {
          validateNetworkSwitch(payload, existing: existing);
          validateDeviceAssignmentsAcrossSwitches(payload, existingSwitches: existing);
          final deviceRows = await txn.query('records', where: 'bucket = ?', whereArgs: ['devices']);
          final knownDeviceIds = deviceRows.map((row) => row['id'].toString()).toSet();
          validateSwitchDeviceReferences(payload, knownDeviceIds: knownDeviceIds);
        } else {
          final unique = switch (bucket) {
            'custody_cards' => ('cardNumber', 'رقم بطاقة العهدة'),
            'movements' => ('referenceNumber', 'رقم سند الحركة'),
            'maintenance_tickets' => ('ticketNumber', 'رقم بلاغ الصيانة'),
            'phone_directory' => ('phoneNumber', 'رقم الهاتف'),
            _ => ('', ''),
          };
          if (unique.$1.isNotEmpty) {
            validateUniqueRecordField(
              candidate: payload,
              existing: existing,
              field: unique.$1,
              label: unique.$2,
            );
          }
        }

        await _save(bucket, id, payload, executor: txn);
        existing.removeWhere((item) => item['id']?.toString() == id);
        existing.add(payload);
        await _audit(
          'استيراد Excel',
          bucket,
          id,
          'استيراد جماعي آمن من ملف Excel',
          executor: txn,
        );
      }
    });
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
  Future<void> deleteMovement(String id, String reference) => submitOrCommit(table:'movements', actionType:'delete_movement', title:'حذف سند حركة', details:reference, payload:{'id':id});
  Future<void> saveTicket(MaintenanceTicket t) => submitOrCommit(table:'maintenance_tickets', actionType:'add_ticket', title:'بلاغ صيانة', details:t.ticketNumber, payload:{'id':t.id, ...t.toMap()});
  Future<void> deleteTicket(String id, String no) => submitOrCommit(table:'maintenance_tickets', actionType:'delete_ticket', title:'حذف بلاغ', details:no, payload:{'id':id});
  Future<void> savePhone(PhoneDirectoryEntry e) => submitOrCommit(table:'phone_directory', actionType:'add_phone', title:'رقم هاتف', details:e.phoneNumber, payload:{'id':e.id, ...e.toMap()});
  Future<void> deletePhone(String id, String name) => submitOrCommit(table:'phone_directory', actionType:'delete_phone', title:'حذف رقم هاتف', details:name, payload:{'id':id});
  Future<void> saveNetwork(TelecomNetworkInfo n) => submitOrCommit(table:'telecom_networks', actionType:'add_network', title:'شبكة', details:n.name, payload:{'id':n.id, ...n.toMap()});
  Future<void> deleteNetwork(String id, String name) => submitOrCommit(table:'telecom_networks', actionType:'delete_network', title:'حذف شبكة', details:name, payload:{'id':id});
  Future<void> saveNetworkSwitch(Map<String, dynamic> item) => submitOrCommit(table:'network_switches', actionType:'save_network_switch', title:'حفظ سويتش شبكة', details:(item['name'] ?? item['switchNumber'] ?? item['id']).toString(), payload:item);
  Future<void> deleteNetworkSwitch(String id, String name) => submitOrCommit(table:'network_switches', actionType:'delete_network_switch', title:'حذف سويتش شبكة', details:name, payload:{'id':id});

  Future<void> approveRequest(PendingRequest req) async {
    await _db.transaction((txn) async {
      final storedRequests = await txn.query(
        'records',
        where: 'bucket = ? AND id = ?',
        whereArgs: ['pending_requests', req.id],
        limit: 1,
      );
      if (storedRequests.isEmpty) throw StateError('الطلب غير موجود');

      final storedRequest = jsonDecode(
        storedRequests.first['payload']! as String,
      ) as Map;
      if (storedRequest['status'] != 'pending') {
        throw StateError('تمت مراجعة هذا الطلب مسبقاً');
      }

      // The persisted request is authoritative; do not trust a stale or
      // caller-modified PendingRequest object.
      final pending = PendingRequest.fromMap(
        Map<String, dynamic>.from(storedRequest),
        req.id,
      );
      const supportedCollections = {
        'devices',
        'custody_cards',
        'movements',
        'maintenance_tickets',
        'phone_directory',
        'telecom_networks',
        'network_switches',
      };
      if (!supportedCollections.contains(pending.targetCollection)) {
        throw ArgumentError('نوع السجل المطلوب اعتماده غير مدعوم');
      }
      if (!isSupportedRecordAction(
        pending.targetCollection,
        pending.actionType,
      )) {
        throw ArgumentError('العملية المطلوبة غير مسموحة لهذا النوع من السجلات');
      }
      final targetId =
          (pending.targetDocId ?? pending.payload['id'] ?? pending.id)
              .toString()
              .trim();
      if (targetId.isEmpty) {
        throw ArgumentError('معرّف السجل المطلوب اعتماده مفقود');
      }

      if (pending.actionType.startsWith('delete')) {
        await _delete(pending.targetCollection, targetId, executor: txn);
      } else {
        if (pending.targetCollection == 'devices') {
          final rows = await txn.query(
            'records',
            where: 'bucket = ?',
            whereArgs: ['devices'],
          );
          final existing = rows
              .map((row) => Map<String, dynamic>.from(
                    jsonDecode(row['payload']! as String) as Map,
                  ))
              .toList();
          validateDeviceIdentity(pending.payload, existing);
        }

        const uniqueFields = <String, (String, String)>{
          'custody_cards': ('cardNumber', 'رقم بطاقة العهدة'),
          'movements': ('referenceNumber', 'رقم سند الحركة'),
          'maintenance_tickets': ('ticketNumber', 'رقم بلاغ الصيانة'),
          'phone_directory': ('phoneNumber', 'رقم الهاتف'),
        };
        final uniqueField = uniqueFields[pending.targetCollection];
        if (uniqueField != null) {
          await _validateUniqueRecord(
            txn,
            pending.targetCollection,
            pending.payload,
            uniqueField.$1,
            uniqueField.$2,
          );
        }

        if (pending.targetCollection == 'network_switches') {
          final switchRows = await txn.query(
            'records',
            where: 'bucket = ?',
            whereArgs: ['network_switches'],
          );
          final switches = switchRows
              .map((row) => Map<String, dynamic>.from(
                    jsonDecode(row['payload']! as String) as Map,
                  ))
              .toList();
          validateNetworkSwitch(pending.payload, existing: switches);
          validateDeviceAssignmentsAcrossSwitches(
            pending.payload,
            existingSwitches: switches,
          );
          final deviceRows = await txn.query(
            'records',
            where: 'bucket = ?',
            whereArgs: ['devices'],
          );
          final knownDeviceIds =
              deviceRows.map((row) => row['id'].toString()).toSet();
          validateSwitchDeviceReferences(
            pending.payload,
            knownDeviceIds: knownDeviceIds,
          );
        }

        await _save(
          pending.targetCollection,
          targetId,
          pending.payload,
          executor: txn,
        );
      }

      final updated = pending.toMap()
        ..['status'] = 'approved'
        ..['reviewedAt'] = DateTime.now().toIso8601String()
        ..['reviewedBy'] = userName;
      await _save('pending_requests', pending.id, updated, executor: txn);
      await _audit(
        'اعتماد طلب',
        pending.targetCollection,
        targetId,
        pending.details,
        executor: txn,
      );
    });
  }

  Future<void> rejectRequest(String id, String reason) async {
    await _db.transaction((txn) async {
      final rows = await txn.query('records', where: 'bucket = ?', whereArgs: ['pending_requests']);
      final matches = rows.where((row) {
        final decoded = jsonDecode(row['payload']! as String) as Map;
        return decoded['id'] == id;
      }).toList();
      if (matches.isEmpty) throw StateError('الطلب غير موجود');
      final found = Map<String, dynamic>.from(
        jsonDecode(matches.first['payload']! as String) as Map,
      );
      if (found['status'] != 'pending') throw StateError('تمت مراجعة هذا الطلب مسبقاً');
      found['status'] = 'rejected';
      found['reviewedAt'] = DateTime.now().toIso8601String();
      found['reviewedBy'] = userName;
      found['rejectionReason'] = reason.trim();
      await _save('pending_requests', id, found, executor: txn);
      await _audit(
        'رفض طلب',
        found['targetCollection']?.toString() ?? 'pending_requests',
        id,
        reason.trim(),
        executor: txn,
      );
    });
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
    throw UnsupportedError('إدارة الحسابات غير مستخدمة في وضع الاستخدام المشترك.');
  }

  Future<void> deleteLocalUser(String id) async {
    throw UnsupportedError('إدارة الحسابات غير مستخدمة في وضع الاستخدام المشترك.');
  }

  Future<List<String>> loadCatalog(String category) async {
    final rows = await _db.query(
      'catalog_entries',
      columns: ['value'],
      where: 'category = ?',
      whereArgs: [category],
      orderBy: 'value COLLATE NOCASE ASC',
    );
    return rows.map((row) => row['value']! as String).toList();
  }

  Future<void> saveCatalog(String category, Iterable<String> values) async {
    const supportedCategories = {'models', 'manufacturers', 'item_names'};
    if (!supportedCategories.contains(category)) {
      throw ArgumentError('نوع القائمة غير مدعوم');
    }
    final cleaned = <String>{};
    for (final value in values) {
      addCatalogValueIfAbsent(cleaned, value);
    }
    await _db.transaction((txn) async {
      await txn.delete('catalog_entries', where: 'category = ?', whereArgs: [category]);
      final batch = txn.batch();
      for (final value in cleaned) {
        batch.insert(
          'catalog_entries',
          {'category': category, 'value': value},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<String> get databasePath async {
    final support = await getApplicationSupportDirectory();
    return p.join(support.path, 'AssetFlow', 'asset_flow.sqlite');
  }

  Future<void> restoreFrom(File source) async {
    if (!await source.exists()) throw ArgumentError('ملف النسخة الاحتياطية غير موجود');
    final targetPath = await databasePath;
    final sourcePath = p.normalize(p.absolute(source.path));
    final normalizedTarget = p.normalize(p.absolute(targetPath));
    final sameSource = Platform.isWindows
        ? sourcePath.toLowerCase() == normalizedTarget.toLowerCase()
        : sourcePath == normalizedTarget;
    if (sameSource) {
      throw ArgumentError('اختر ملف نسخة احتياطية مختلفاً عن قاعدة البيانات المستخدمة');
    }
    final target = File(targetPath);
    final staging = File('$targetPath.restore_tmp');
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    final previous = File('$targetPath.before_restore_$stamp');

    // Copy first, then validate the staged database before touching live data.
    // Keep the copy inside the guarded block so a failed/partial copy is cleaned up.
    Database? candidate;
    try {
      await source.copy(staging.path);
      candidate = await databaseFactory.openDatabase(
        staging.path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      final integrity = await candidate.rawQuery('PRAGMA integrity_check');
      final integrityValue = integrity.isEmpty ? '' : integrity.first.values.first.toString();
      final requiredTables = await candidate.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('records', 'app_meta', 'users', 'catalog_entries')",
      );
      final recordColumns = await candidate.rawQuery('PRAGMA table_info(records)');
      final appMetaColumns = await candidate.rawQuery('PRAGMA table_info(app_meta)');
      final userColumns = await candidate.rawQuery('PRAGMA table_info(users)');
      final catalogColumns = await candidate.rawQuery('PRAGMA table_info(catalog_entries)');
      final versionRows = await candidate.rawQuery('PRAGMA user_version');
      final schemaVersion = versionRows.isEmpty
          ? 0
          : int.tryParse(versionRows.first.values.first.toString()) ?? 0;
      final validationError = validateAssetFlowBackupSchema(
        integrityResult: integrityValue,
        tableNames: requiredTables.map((row) => row['name'].toString()),
        recordColumns: recordColumns.map((row) => row['name'].toString()),
        appMetaColumns: appMetaColumns.map((row) => row['name'].toString()),
        userColumns: userColumns.map((row) => row['name'].toString()),
        catalogColumns: catalogColumns.map((row) => row['name'].toString()),
        schemaVersion: schemaVersion,
      );
      if (validationError != null) throw FormatException(validationError);
      final storedRecords = await candidate.query(
        'records',
        columns: ['bucket', 'id', 'payload'],
      );
      final recordsError = validateAssetFlowBackupRecords(storedRecords);
      if (recordsError != null) throw FormatException(recordsError);
    } catch (_) {
      // Preserve the validation/copy error even if closing SQLite or deleting
      // a partially copied staging file also fails (for example, on Windows).
      try {
        await candidate?.close();
      } catch (_) {
        // The original failure is more useful than a secondary close error.
      }
      candidate = null;
      try {
        if (await staging.exists()) await staging.delete();
      } catch (_) {
        // Best-effort cleanup; never mask the original restore failure.
      }
      rethrow;
    } finally {
      await candidate?.close();
    }

    var movedOriginal = false;
    var installedRestored = false;
    try {
      // Guard shutdown as part of the restore transaction. A checkpoint or
      // close failure must not leave the singleton database uninitialized.
      await _db.execute('PRAGMA wal_checkpoint(FULL)');
      await _database?.close();
      _database = null;

      if (await target.exists()) {
        await target.rename(previous.path);
        movedOriginal = true;
      }
      await staging.rename(targetPath);
      installedRestored = true;
      final wal = File('$targetPath-wal');
      final shm = File('$targetPath-shm');
      if (await wal.exists()) await wal.delete();
      if (await shm.exists()) await shm.delete();
      await initialize();
    } catch (_) {
      // Preserve the original restore failure if cleanup also encounters an
      // operating-system error (for example, a transient Windows file lock).
      try {
        await _database?.close();
      } catch (_) {
        // Best-effort close before attempting rollback.
      }
      _database = null;

      // Never delete the original database unless it was safely moved aside.
      try {
        if (installedRestored && await target.exists()) await target.delete();
      } catch (_) {
        // Keep the original failure; the retained previous copy is recoverable.
      }
      try {
        if (movedOriginal && await previous.exists()) {
          await previous.rename(targetPath);
        }
      } catch (_) {
        // Keep the previous file intact if rollback cannot complete.
      }
      // Reopen whichever database is present so the UI can report its state.
      try {
        if (await target.exists()) await initialize();
      } catch (_) {
        // Do not replace the original restore error with a reopen error.
      }
      rethrow;
    } finally {
      try {
        if (await staging.exists()) await staging.delete();
      } catch (_) {
        // Staging cleanup is best-effort and must not mask restore results.
      }
    }
  }

  Future<void> backupTo(File destination) async {
    final livePath = p.normalize(p.absolute(await databasePath));
    final destinationPath = p.normalize(p.absolute(destination.path));
    final samePath = Platform.isWindows
        ? livePath.toLowerCase() == destinationPath.toLowerCase()
        : livePath == destinationPath;
    if (samePath) {
      throw ArgumentError('اختر موقعاً مختلفاً عن ملف قاعدة البيانات الأصلي');
    }

    final temp = File('${destination.path}.assetflow_tmp');
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    final previous = File('${destination.path}.assetflow_previous_$stamp');
    var movedPrevious = false;

    try {
      // Keep database shutdown inside the guarded operation. If checkpointing
      // or closing fails, the finally block still restores service availability.
      // A truncate checkpoint produces a self-contained snapshot without a
      // separately copied WAL file.
      await _db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
      // Clear the singleton before awaiting close so the finally block can
      // reopen the database even if the operating-system close reports an error.
      final closingDatabase = _database;
      _database = null;
      await closingDatabase?.close();

      if (await temp.exists()) await temp.delete();
      await File(livePath).copy(temp.path);
      if (!await temp.exists() || await temp.length() == 0) {
        throw FileSystemException('تعذر إنشاء ملف النسخة الاحتياطية', temp.path);
      }

      // Validate the copied snapshot before replacing a previously good backup.
      Database? snapshot;
      try {
        snapshot = await databaseFactory.openDatabase(
          temp.path,
          options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
        );
        final integrity = await snapshot.rawQuery('PRAGMA integrity_check');
        final integrityValue = integrity.isEmpty ? '' : integrity.first.values.first.toString();
        final tables = await snapshot.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('records', 'app_meta', 'users', 'catalog_entries')",
        );
        final recordColumns = await snapshot.rawQuery('PRAGMA table_info(records)');
        final appMetaColumns = await snapshot.rawQuery('PRAGMA table_info(app_meta)');
        final userColumns = await snapshot.rawQuery('PRAGMA table_info(users)');
        final catalogColumns = await snapshot.rawQuery('PRAGMA table_info(catalog_entries)');
        final versionRows = await snapshot.rawQuery('PRAGMA user_version');
        final schemaVersion = versionRows.isEmpty
            ? 0
            : int.tryParse(versionRows.first.values.first.toString()) ?? 0;
        final validationError = validateAssetFlowBackupSchema(
          integrityResult: integrityValue,
          tableNames: tables.map((row) => row['name'].toString()),
          recordColumns: recordColumns.map((row) => row['name'].toString()),
          appMetaColumns: appMetaColumns.map((row) => row['name'].toString()),
          userColumns: userColumns.map((row) => row['name'].toString()),
          catalogColumns: catalogColumns.map((row) => row['name'].toString()),
          schemaVersion: schemaVersion,
        );
        if (validationError != null) throw FormatException(validationError);
        final storedRecords = await snapshot.query(
          'records',
          columns: ['bucket', 'id', 'payload'],
        );
        final recordsError = validateAssetFlowBackupRecords(storedRecords);
        if (recordsError != null) throw FormatException(recordsError);
      } finally {
        await snapshot?.close();
      }

      if (await destination.exists()) {
        await destination.rename(previous.path);
        movedPrevious = true;
      }
      try {
        await temp.rename(destination.path);
        // The new backup is already installed. Removing the superseded copy
        // is housekeeping and must not turn a successful backup into a failure.
        if (movedPrevious && await previous.exists()) {
          try {
            await previous.delete();
          } catch (_) {
            // Keep the previous snapshot for manual cleanup if it is locked.
          }
        }
      } catch (_) {
        if (movedPrevious && !await destination.exists() && await previous.exists()) {
          await previous.rename(destination.path);
        }
        rethrow;
      }
    } finally {
      // A locked temporary file must not prevent reopening the live database.
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {
        // Leave the temporary copy for manual cleanup; database recovery wins.
      }
      await initialize();
    }
  }
}
