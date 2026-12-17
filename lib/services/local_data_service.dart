import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

/// Offline-only persistence for the existing application entities.
///
/// Records are stored as JSON payloads so the legacy UI models can be migrated
/// incrementally without silently losing fields that are not yet normalized.
class LocalDataService {
  LocalDataService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();

  static const Set<String> supportedEntities = {
    'devices',
    'custodyCards',
    'movements',
    'maintenanceTickets',
    'phoneDirectory',
    'telecomNetworks',
  };

  Future<List<Map<String, dynamic>>> list(String entityType) async {
    _validateEntity(entityType);
    final db = await _database.database;
    final rows = await db.query(
      'local_records',
      columns: ['payload_json'],
      where: 'entity_type = ?',
      whereArgs: [entityType],
      orderBy: 'updated_at DESC',
    );
    return rows
        .map((row) => Map<String, dynamic>.from(
              jsonDecode(row['payload_json'] as String) as Map,
            ))
        .toList();
  }

  Future<Map<String, dynamic>?> get(
    String entityType,
    String entityId,
  ) async {
    _validateEntity(entityType);
    final db = await _database.database;
    final rows = await db.query(
      'local_records',
      columns: ['payload_json'],
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [entityType, entityId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(
      jsonDecode(rows.first['payload_json'] as String) as Map,
    );
  }

  /// Directors commit immediately; technicians create a review request.
  Future<String?> saveOrRequest({
    required String actorUserId,
    required String actorRole,
    required String entityType,
    required Map<String, dynamic> payload,
    required String actionType,
    required String details,
  }) async {
    _validateEntity(entityType);
    final id = (payload['id'] ?? '').toString().trim();
    if (id.isEmpty) throw ArgumentError('يجب أن يحتوي السجل على id.');
    if (actorRole != 'director' && actorRole != 'technician') {
      throw StateError('الدور الحالي لا يملك صلاحية تعديل البيانات.');
    }

    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await _requireActiveUser(txn, actorUserId, actorRole);
      if (actorRole == 'director') {
        await _upsertRecord(txn, entityType, id, payload, now);
        await _writeAudit(
          txn,
          actorUserId: actorUserId,
          action: actionType,
          entityType: entityType,
          entityId: id,
          details: details,
          now: now,
        );
        return null;
      }

      final requestId = _uuid.v4();
      await txn.insert('local_pending_operations', {
        'id': requestId,
        'requester_id': actorUserId,
        'action_type': actionType,
        'entity_type': entityType,
        'entity_id': id,
        'payload_json': jsonEncode(payload),
        'status': 'pending',
        'created_at': now,
      });
      await _writeAudit(
        txn,
        actorUserId: actorUserId,
        action: 'submit_$actionType',
        entityType: entityType,
        entityId: id,
        details: details,
        now: now,
      );
      return requestId;
    });
  }

  Future<String?> deleteOrRequest({
    required String actorUserId,
    required String actorRole,
    required String entityType,
    required String entityId,
    required String details,
  }) async {
    _validateEntity(entityType);
    if (entityId.trim().isEmpty) throw ArgumentError('معرّف السجل مطلوب.');
    if (actorRole != 'director' && actorRole != 'technician') {
      throw StateError('الدور الحالي لا يملك صلاحية الحذف.');
    }

    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await _requireActiveUser(txn, actorUserId, actorRole);
      if (actorRole == 'director') {
        await txn.delete(
          'local_records',
          where: 'entity_type = ? AND entity_id = ?',
          whereArgs: [entityType, entityId],
        );
        await _writeAudit(
          txn,
          actorUserId: actorUserId,
          action: 'delete',
          entityType: entityType,
          entityId: entityId,
          details: details,
          now: now,
        );
        return null;
      }

      final requestId = _uuid.v4();
      await txn.insert('local_pending_operations', {
        'id': requestId,
        'requester_id': actorUserId,
        'action_type': 'delete',
        'entity_type': entityType,
        'entity_id': entityId,
        'payload_json': jsonEncode({'id': entityId}),
        'status': 'pending',
        'created_at': now,
      });
      await _writeAudit(
        txn,
        actorUserId: actorUserId,
        action: 'submit_delete',
        entityType: entityType,
        entityId: entityId,
        details: details,
        now: now,
      );
      return requestId;
    });
  }

  Future<List<Map<String, dynamic>>> pendingRequests() async {
    final db = await _database.database;
    final rows = await db.query(
      'local_pending_operations',
      where: "status = 'pending'",
      orderBy: 'created_at ASC',
    );
    return rows.map((row) {
      final result = Map<String, dynamic>.from(row);
      result['payload'] =
          jsonDecode(row['payload_json'] as String) as Map<String, dynamic>;
      return result;
    }).toList();
  }

  Future<void> approve({
    required String directorUserId,
    required String requestId,
  }) async {
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await _requireActiveUser(txn, directorUserId, 'director');
      final rows = await txn.query(
        'local_pending_operations',
        where: "id = ? AND status = 'pending'",
        whereArgs: [requestId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('الطلب غير موجود أو تمت مراجعته.');
      final request = rows.first;
      final entityType = request['entity_type'] as String;
      _validateEntity(entityType);
      final entityId = request['entity_id'] as String;
      final action = request['action_type'] as String;
      if (action == 'delete') {
        await txn.delete(
          'local_records',
          where: 'entity_type = ? AND entity_id = ?',
          whereArgs: [entityType, entityId],
        );
      } else {
        final payload = jsonDecode(request['payload_json'] as String)
            as Map<String, dynamic>;
        await _upsertRecord(txn, entityType, entityId, payload, now);
      }
      await txn.update(
        'local_pending_operations',
        {
          'status': 'approved',
          'reviewed_by': directorUserId,
          'reviewed_at': now,
        },
        where: 'id = ?',
        whereArgs: [requestId],
      );
      await _writeAudit(
        txn,
        actorUserId: directorUserId,
        action: 'approve_request',
        entityType: entityType,
        entityId: entityId,
        details: 'اعتماد طلب محلي: $action',
        now: now,
      );
    });
  }

  Future<void> reject({
    required String directorUserId,
    required String requestId,
    required String reason,
  }) async {
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await _requireActiveUser(txn, directorUserId, 'director');
      final count = await txn.update(
        'local_pending_operations',
        {
          'status': 'rejected',
          'review_note': reason.trim(),
          'reviewed_by': directorUserId,
          'reviewed_at': now,
        },
        where: "id = ? AND status = 'pending'",
        whereArgs: [requestId],
      );
      if (count != 1) throw StateError('الطلب غير موجود أو تمت مراجعته.');
      final requestRows = await txn.query(
        'local_pending_operations',
        columns: ['entity_type', 'entity_id'],
        where: 'id = ?',
        whereArgs: [requestId],
        limit: 1,
      );
      if (requestRows.isNotEmpty) {
        await _writeAudit(
          txn,
          actorUserId: directorUserId,
          action: 'reject_request',
          entityType: requestRows.first['entity_type'] as String,
          entityId: requestRows.first['entity_id'] as String,
          details: reason.trim(),
          now: now,
        );
      }
    });
  }

  Future<void> _upsertRecord(
    DatabaseExecutor txn,
    String entityType,
    String entityId,
    Map<String, dynamic> payload,
    String now,
  ) async {
    final existing = await txn.query(
      'local_records',
      columns: ['created_at'],
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: [entityType, entityId],
      limit: 1,
    );
    await txn.insert(
      'local_records',
      {
        'entity_type': entityType,
        'entity_id': entityId,
        'payload_json': jsonEncode(payload),
        'created_at': existing.isEmpty ? now : existing.first['created_at'],
        'updated_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _requireActiveUser(
    DatabaseExecutor txn,
    String userId,
    String requiredRole,
  ) async {
    final rows = await txn.query(
      'users',
      columns: ['id'],
      where: 'id = ? AND role = ? AND is_active = 1',
      whereArgs: [userId, requiredRole],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('المستخدم غير نشط أو لا يملك الصلاحية المطلوبة.');
    }
  }

  Future<void> _writeAudit(
    DatabaseExecutor txn, {
    required String actorUserId,
    required String action,
    required String entityType,
    required String entityId,
    required String details,
    required String now,
  }) async {
    await txn.insert('audit_logs', {
      'id': _uuid.v4(),
      'actor_user_id': actorUserId,
      'action': action,
      'entity_type': entityType,
      'entity_id': entityId,
      'details': details,
      'created_at': now,
    });
  }

  void _validateEntity(String entityType) {
    if (!supportedEntities.contains(entityType)) {
      throw ArgumentError('نوع السجل غير مدعوم: $entityType');
    }
  }
}
