import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'asset_flow_api_client.dart';
import 'local_database.dart';
import 'local_attachment_service.dart';

typedef SyncProgress = void Function(String resource, int completed, int total);

/// Explicit, user-triggered synchronization between the installed Flutter
/// SQLite database and the shared ASP.NET Core SQLite database.
///
/// The server is authoritative for custody events, cable topology history,
/// workflow history and stock balances. Those are pulled, never overwritten
/// through generic table CRUD. Binary attachments are not copied by this
/// metadata synchronizer.
class AssetFlowSyncService {
  static const int _pageSize = 500;

  static const List<_SyncResource> _resources = [
    _SyncResource('departments', 'departments'),
    _SyncResource('employees', 'employees'),
    _SyncResource('devices', 'devices'),
    _SyncResource('custody-cards', 'custody_cards', push: false),
    _SyncResource('movements', 'movements', push: false),
    _SyncResource('maintenance-tickets', 'maintenance_tickets'),
    _SyncResource('phone-directory', 'phone_directory'),
    _SyncResource('telecom-networks', 'telecom_networks'),
    _SyncResource('network-switches', 'network_switches'),
    _SyncResource('network-switch-ports', 'network_switch_ports'),
    _SyncResource('network-buildings', 'network_buildings'),
    _SyncResource('network-floors', 'network_floors'),
    _SyncResource('network-rooms', 'network_rooms'),
    _SyncResource('network-outlets', 'network_outlets'),
    _SyncResource('network-outlet-jacks', 'network_outlet_jacks'),
    _SyncResource('network-cables', 'network_cables'),
    _SyncResource('network-cable-history', 'network_cable_history', push: false),
    _SyncResource('network-racks', 'network_racks'),
    _SyncResource('network-patch-panels', 'network_patch_panels'),
    _SyncResource('network-patch-panel-ports', 'network_patch_panel_ports'),
    _SyncResource('network-cable-routes', 'network_cable_routes'),
    _SyncResource('network-cable-route-segments', 'network_cable_route_segments', push: false),
    _SyncResource('network-cable-route-segment-history', 'network_cable_route_segment_history', push: false),
    _SyncResource('employee-department-movements', 'employee_department_movements', push: false),
    _SyncResource('device-components', 'device_components'),
    _SyncResource('device-component-movements', 'device_component_movements', push: false),
    _SyncResource('asset-type-definitions', 'asset_type_definitions'),
    _SyncResource('warehouses', 'warehouses'),
    _SyncResource('stock-items', 'stock_items'),
    _SyncResource('asset-accessories', 'asset_accessories'),
    _SyncResource('accessory-movements', 'accessory_movements', push: false),
    _SyncResource('stock-balances', 'stock_balances', push: false),
    _SyncResource('stock-movements', 'stock_movements', push: false),
    _SyncResource('stock-item-compatibility', 'stock_item_compatibility'),
    _SyncResource('stock-item-serials', 'stock_item_serials', push: false),
    _SyncResource('custody-documents', 'custody_documents', push: false),
    _SyncResource('custody-document-items', 'custody_document_items', push: false),
  ];

  Future<AssetFlowSyncSummary> synchronize(
    AssetFlowApiClient api, {
    SyncProgress? onProgress,
    Set<String>? onlyResources,
  }) async {
    final db = await LocalDatabase.instance.database;
    var pushed = 0;
    var pulled = 0;
    var unchanged = 0;
    var skipped = 0;
    final failures = <String>[];
    final warnings = <String>[];

    final writableResources = (await api.resources())
        .where((resource) => resource['writable'] == true)
        .map((resource) => resource['name'].toString())
        .toSet();

    final selectedResources = _resources
        .where((resource) => onlyResources == null || onlyResources.contains(resource.apiName))
        .toList(growable: false);
    final replayCustodyOutbox =
        onlyResources == null || onlyResources.contains('custody-documents');
    final initialCustodyOutbox = replayCustodyOutbox
        ? await db.query('custody_operation_outbox', orderBy: 'created_at')
        : <Map<String, Object?>>[];
    final hasPendingCustodyOperations = initialCustodyOutbox.isNotEmpty;

    for (var index = 0; index < selectedResources.length; index++) {
      final resource = selectedResources[index];
      onProgress?.call(resource.apiName, index + 1, selectedResources.length);

      try {
        if (resource.table == 'custody_documents' && replayCustodyOutbox) {
          await _replayCustodyOperations(
            api,
            db,
            pushedCounter: (count) => pushed += count,
            failures: failures,
            warnings: warnings,
          );
        }
        final localRows = await db.query(resource.table);
        var remoteRows = await _fetchAll(api, resource.apiName);
        final remoteById = <String, Map<String, dynamic>>{
          for (final row in remoteRows)
            if (row['id'] != null) row['id'].toString(): row,
        };

        // Custody records are never pushed through generic CRUD. Offline
        // operations are replayed by their dedicated idempotent endpoint below.
        if (resource.table == 'custody_documents') {
          final queuedIds = (await db.query(
            'custody_operation_outbox',
            columns: ['document_id'],
          )).map((row) => row['document_id']?.toString()).whereType<String>().toSet();
          final pendingLocalRows = localRows
              .where((row) => !queuedIds.contains(row['id']?.toString()))
              .toList(growable: false);
          warnings.addAll(localCustodyOutboxWarnings(
            localRows: pendingLocalRows,
            remoteRows: remoteRows,
          ));
        }

        final isSpecializedResource = resource.table == 'network_cables' ||
            resource.table == 'asset_accessories' ||
            resource.table == 'device_components';
        if (resource.push &&
            (writableResources.contains(resource.apiName) || isSpecializedResource)) {
          for (final localRow in localRows) {
            final local = Map<String, Object?>.from(localRow);
            final id = local['id']?.toString();
            if (id == null || id.isEmpty) {
              skipped++;
              continue;
            }
            final remote = remoteById[id];
            if (hasPendingCustodyOperations && resource.table == 'devices') {
              if (remote == null) {
                // Publish a new device's neutral inventory identity first.
                // Custody assignment itself is applied later by its atomic endpoint.
                final payload = _pushPayload(resource.table, local, creating: true)
                  ..remove('assigned_employee')
                  ..remove('assigned_employee_id')
                  ..['status'] = 'available';
                await api.create(resource.apiName, payload);
                pushed++;
              } else {
                skipped++;
              }
              continue;
            }
            if (hasPendingCustodyOperations && resource.table == 'asset_accessories') {
              if (remote == null) {
                // Create and attach newly registered accessories before the
                // atomic custody transaction; existing accessory ownership is
                // left untouched until that transaction executes.
                await _createAccessory(api, local);
                pushed++;
              } else {
                skipped++;
              }
              continue;
            }
            if (!_mayPush(resource.table, local, remoteById[id])) {
              skipped++;
              continue;
            }

            if (remote == null) {
              if (resource.table == 'network_cables') {
                await api.createNetworkCable(_cablePayload(local));
                pushed++;
              } else if (resource.table == 'asset_accessories') {
                await _createAccessory(api, local);
                pushed++;
              } else if (resource.table == 'device_components') {
                await _createComponent(api, local);
                pushed++;
              } else {
                final payload = _pushPayload(resource.table, local, creating: true);
                if (payload.isEmpty) {
                  skipped++;
                  continue;
                }
                await api.create(resource.apiName, payload);
                pushed++;
              }
            } else if (_isNewer(local, remote)) {
              if (resource.table == 'network_cables') {
                final status = local['status']?.toString() ?? 'installed';
                final remoteStatus = remote['status']?.toString() ?? 'installed';
                if (status == 'removed' && remoteStatus != 'removed') {
                  final note = _cableNotes(local);
                  await api.removeNetworkCable(
                    id,
                    reason: note == null || note.isEmpty ? 'Removed from synchronized workstation' : note,
                    recoverStock: true,
                  );
                } else if (status != 'removed') {
                  await api.updateNetworkCable(id, {
                    'lengthMeters': local['length_m'],
                    'lengthKind': local['length_kind'],
                    'cableType': local['cable_type'],
                    'usageType': local['usage_type'],
                    'status': status,
                    'notes': _cableNotes(local),
                  });
                }
              } else if (resource.table == 'asset_accessories') {
                await _syncAccessory(api, local, remote);
                pushed++;
              } else if (resource.table == 'device_components') {
                await _syncComponent(api, local, remote);
                pushed++;
              } else {
                final payload = _pushPayload(resource.table, local, creating: false);
                if (payload.isEmpty) {
                  skipped++;
                  continue;
                }
                await api.update(resource.apiName, id, payload);
                pushed++;
              }
            } else {
              unchanged++;
            }
          }
          // Re-read after writes so the merge sees server timestamps and
          // values generated by backend constraints.
          remoteRows = await _fetchAll(api, resource.apiName);
        }

        final localById = <String, Map<String, Object?>>{
          for (final row in localRows)
            if (row['id'] != null) row['id'].toString(): Map<String, Object?>.from(row),
        };
        final localColumns = await _tableColumns(db, resource.table);
        final incoming = <Map<String, Object?>>[];

        for (final remote in remoteRows) {
          final id = remote['id']?.toString();
          if (id == null || id.isEmpty) continue;
          final local = localById[id];
          if (local == null || _isNewer(remote, local)) {
            final sanitized = _pullPayload(resource.table, remote, localColumns);
            if (sanitized.isNotEmpty) incoming.add(sanitized);
          } else {
            unchanged++;
          }
        }

        if (incoming.isNotEmpty) {
          await db.transaction((txn) async {
            for (final row in incoming) {
              await _upsert(txn, resource.table, row);
              pulled++;
            }
          });
        }
      } catch (error) {
        failures.add('${resource.apiName}: $error');
      }
    }

    // Binary attachments are synchronized separately from table metadata.
    // Only run the full attachment pass on a full synchronization, not when a
    // screen requests a deliberately narrow set of resources.
    if (onlyResources == null) {
      try {
        final attachmentResult = await _synchronizeAttachments(api, db);
        pushed += attachmentResult.pushed;
        pulled += attachmentResult.pulled;
        warnings.addAll(attachmentResult.warnings);
        failures.addAll(attachmentResult.failures);
      } catch (error) {
        failures.add('attachments: $error');
      }
    }

    return AssetFlowSyncSummary(
      pushed: pushed,
      pulled: pulled,
      unchanged: unchanged,
      skipped: skipped,
      failures: failures,
      warnings: warnings,
      resourcesProcessed: selectedResources.length,
    );
  }

  Future<void> _replayCustodyOperations(
    AssetFlowApiClient api,
    Database db, {
    required void Function(int count) pushedCounter,
    required List<String> failures,
    required List<String> warnings,
  }) async {
    final rows = await db.query(
      'custody_operation_outbox',
      orderBy: 'created_at',
    );
    if (rows.isEmpty) return;
    final remoteUser = await api.currentUser();
    final remoteUsername = remoteUser['username']?.toString().trim() ?? '';
    final localActors = await db.query(
      'app_users',
      columns: ['id', 'username'],
      where: 'username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [remoteUsername],
      limit: 1,
    );
    if (remoteUsername.isEmpty || localActors.isEmpty) {
      warnings.add('تم إيقاف مزامنة محاضر العهدة: حساب الخادم لا يطابق مستخدماً محلياً نشطاً.');
      return;
    }
    final localActorId = localActors.single['id']?.toString() ?? '';
    final localActorUsername = localActors.single['username']?.toString() ?? '';

    for (final queued in rows) {
      if (queued['actor_id']?.toString() != localActorId ||
          queued['actor_username']?.toString().toLowerCase() != localActorUsername.toLowerCase()) {
        failures.add(
          'محضر العهدة ${queued['document_number']} أنشأه مستخدم محلي آخر؛ سجل الدخول بذلك المستخدم لمزامنته.',
        );
        continue;
      }
      final operationId = queued['operation_id']?.toString() ?? '';
      final documentId = queued['document_id']?.toString() ?? '';
      final localDocumentNumber = queued['document_number']?.toString() ?? '';
      final operationType = queued['document_type']?.toString() ?? '';
      try {
        final decoded = jsonDecode(queued['request_json']?.toString() ?? '{}');
        if (decoded is! Map) {
          throw const FormatException('بيانات محضر العهدة المحفوظة غير صالحة.');
        }
        final request = Map<String, dynamic>.from(decoded);
        if (request['operationId']?.toString() != operationId ||
            operationId != documentId) {
          throw const FormatException('معرّف عملية العهدة لا يطابق المحضر المحلي.');
        }
        final remote = await api.replayCustodyOperation(
          operationType: operationType,
          request: request,
        );
        final serverDocumentId = remote['id']?.toString() ?? '';
        final serverDocumentNumber = remote['documentNumber']?.toString() ?? '';
        if (serverDocumentId != operationId || serverDocumentNumber.isEmpty) {
          throw const FormatException('استجابة الخادم لا تطابق معرّف عملية العهدة.');
        }

        await db.transaction((txn) async {
          await txn.update(
            'custody_documents',
            {'document_number': serverDocumentNumber},
            where: 'id = ?',
            whereArgs: [documentId],
          );
          // Server-generated movement/item IDs replace the local optimistic
          // rows. The document itself keeps the stable operation UUID, so the
          // normal pull phase can rebuild its authoritative child items.
          await txn.delete(
            'custody_document_items',
            where: 'document_id = ?',
            whereArgs: [documentId],
          );
          await txn.delete(
            'movements',
            where: 'reference_number = ?',
            whereArgs: [localDocumentNumber],
          );
          await txn.delete(
            'accessory_movements',
            where: 'custody_document_id = ?',
            whereArgs: [documentId],
          );
          // Keep the durable outbox row until all authoritative server state
          // (movements, accessories and device assignments) has been fetched.
        });
        final affectedDeviceIds = <String>{
          if (request['deviceIds'] is List)
            ...(request['deviceIds'] as List).map((value) => value.toString()),
          if (request['oldDeviceId'] != null) request['oldDeviceId'].toString(),
          if (request['newDeviceId'] != null) request['newDeviceId'].toString(),
        };
        await _pullCustodyOperationEvents(
          api,
          db,
          documentId: serverDocumentId,
          documentNumber: serverDocumentNumber,
          deviceIds: affectedDeviceIds,
        );
        // A successful HTTP response acknowledges the server-side command,
        // not the local reconciliation. Retain the operation ID until every
        // authoritative event has been persisted so a retry can safely replay
        // the same idempotent request after a network interruption.
        await db.delete(
          'custody_operation_outbox',
          where: 'operation_id = ?',
          whereArgs: [operationId],
        );
        pushedCounter(1);
        warnings.add(
          'تمت مزامنة محضر العهدة $localDocumentNumber إلى المحضر المركزي $serverDocumentNumber.',
        );
      } catch (error) {
        final attempts = (queued['attempts'] as num?)?.toInt() ?? 0;
        await db.update(
          'custody_operation_outbox',
          {'attempts': attempts + 1, 'last_error': error.toString()},
          where: 'operation_id = ?',
          whereArgs: [operationId],
        );
        failures.add('تعذرت مزامنة محضر العهدة $localDocumentNumber: $error');
      }
    }
  }

  Future<void> _pullCustodyOperationEvents(
    AssetFlowApiClient api,
    Database db, {
    required String documentId,
    required String documentNumber,
    required Set<String> deviceIds,
  }) async {
    final movementRows = (await _fetchAll(api, 'movements'))
        .where((row) => row['reference_number']?.toString() == documentNumber)
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
    final movementColumns = await _tableColumns(db, 'movements');
    if (movementRows.isNotEmpty) {
      await db.transaction((txn) async {
        for (final remote in movementRows) {
          await _upsert(
            txn,
            'movements',
            _pullPayload('movements', remote, movementColumns),
          );
        }
      });
    }

    final accessoryRows = (await _fetchAll(api, 'accessory-movements'))
        .where((row) => row['custody_document_id']?.toString() == documentId)
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
    final accessoryIds = accessoryRows
        .map((row) => row['accessory_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    final accessoryColumns = await _tableColumns(db, 'accessory_movements');
    if (accessoryRows.isNotEmpty) {
      await db.transaction((txn) async {
        for (final remote in accessoryRows) {
          await _upsert(
            txn,
            'accessory_movements',
            _pullPayload('accessory_movements', remote, accessoryColumns),
          );
        }
      });
    }

    // Refresh the authoritative states changed by the atomic custody API;
    // otherwise a device could remain visually "available" locally until the
    // next manual sync even though the server already assigned it.
    final remoteDevices = (await _fetchAll(api, 'devices'))
        .where((row) => deviceIds.contains(row['id']?.toString()))
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
    final deviceColumns = await _tableColumns(db, 'devices');
    if (remoteDevices.isNotEmpty) {
      await db.transaction((txn) async {
        for (final remote in remoteDevices) {
          await _upsert(txn, 'devices', _pullPayload('devices', remote, deviceColumns));
        }
      });
    }

    if (accessoryIds.isNotEmpty) {
      final remoteAccessories = (await _fetchAll(api, 'asset-accessories'))
          .where((row) => accessoryIds.contains(row['id']?.toString()))
          .map((row) => Map<String, dynamic>.from(row))
          .toList(growable: false);
      final accessoryStateColumns = await _tableColumns(db, 'asset_accessories');
      if (remoteAccessories.isNotEmpty) {
        await db.transaction((txn) async {
          for (final remote in remoteAccessories) {
            await _upsert(
              txn,
              'asset_accessories',
              _pullPayload('asset_accessories', remote, accessoryStateColumns),
            );
          }
        });
      }
    }
  }

  Future<_AttachmentSyncResult> _synchronizeAttachments(
    AssetFlowApiClient api,
    Database db,
  ) async {
    var pushed = 0;
    var pulled = 0;
    final warnings = <String>[];
    final failures = <String>[];

    final remoteUser = await api.currentUser();
    final username = remoteUser['username']?.toString().trim() ?? '';
    if (username.isEmpty) {
      throw const AssetFlowApiException('The central user identity is missing.');
    }
    final localUsers = await db.query(
      'app_users',
      columns: ['id', 'username'],
      where: 'username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [username],
      limit: 1,
    );
    if (localUsers.isEmpty) {
      throw StateError('The central account does not match an active local account.');
    }
    final actorId = localUsers.single['id'].toString();
    final actorUsername = localUsers.single['username'].toString();
    final localService = LocalAttachmentService();

    // Replay deletions before listing or pulling remote metadata. A failed
    // deletion remains durable locally and is excluded from downloads until
    // the central server confirms deletion (or reports that it is already gone).
    final pendingDeleteRows = await db.query(
      'attachment_deletion_outbox',
      orderBy: 'deleted_at',
    );
    final pendingDeleteIds = <String>{};
    for (final tombstone in pendingDeleteRows) {
      final attachmentId = tombstone['attachment_id']?.toString() ?? '';
      if (attachmentId.isEmpty) continue;
      try {
        try {
          await api.deleteAttachment(attachmentId);
        } on AssetFlowApiException catch (error) {
          if (error.statusCode != 404) rethrow;
        }
        await db.delete(
          'attachment_deletion_outbox',
          where: 'attachment_id = ?',
          whereArgs: [attachmentId],
        );
        pushed++;
      } catch (error) {
        pendingDeleteIds.add(attachmentId);
        final attempts = (tombstone['attempts'] as num?)?.toInt() ?? 0;
        await db.update(
          'attachment_deletion_outbox',
          {'attempts': attempts + 1, 'last_error': error.toString()},
          where: 'attachment_id = ?',
          whereArgs: [attachmentId],
        );
        failures.add(
          'حذف المرفق ${tombstone['original_name'] ?? attachmentId} ما زال في قائمة الانتظار: $error',
        );
      }
    }

    final localRows = await db.query('attachments', orderBy: 'created_at');
    final localById = <String, Map<String, Object?>>{
      for (final row in localRows)
        if (row['id'] != null) row['id'].toString(): Map<String, Object?>.from(row),
    };

    final remoteRows = <Map<String, dynamic>>[];
    var offset = 0;
    const pageSize = 500;
    while (true) {
      final page = await api.allAttachments(limit: pageSize, offset: offset);
      remoteRows.addAll(page);
      if (page.length < pageSize) break;
      offset += page.length;
    }
    final remoteById = <String, Map<String, dynamic>>{
      for (final row in remoteRows)
        if (row['id'] != null) row['id'].toString(): row,
    };

    final localFilesById = <String, LocalAttachment>{};
    for (final row in localRows) {
      final id = row['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      try {
        final item = await localService.byId(
          id: id,
          actorId: actorId,
          actorUsername: actorUsername,
        );
        if (item != null) localFilesById[id] = item;
      } catch (error) {
        warnings.add(
          'تعذر فحص المرفق ${row['original_name'] ?? id} محلياً؛ '
          'ستُحاول المزامنة استعادته من الخادم عند تطابق البصمة: $error',
        );
      }
    }

    for (final local in localRows) {
      final id = local['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final remote = remoteById[id];
      if (remote != null) {
        final sameEntity = remote['entity_type']?.toString().toLowerCase() ==
                local['entity_type']?.toString().toLowerCase() &&
            remote['entity_id']?.toString() == local['entity_id']?.toString();
        final sameDigest = remote['sha256']?.toString().toLowerCase() ==
            local['sha256']?.toString().toLowerCase();
        if (!sameEntity || !sameDigest) {
          warnings.add(
            'تعارض في المرفق ${local['original_name'] ?? id}: المعرف نفسه مرتبط ببيانات أو بصمة مختلفة؛ لم يتم استبدال أي نسخة.',
          );
          continue;
        }
        var localFileVerified = false;
        final localItem = localFilesById[id];
        if (localItem != null) {
          try {
            await localService.readBytes(
              localItem,
              actorId: actorId,
              actorUsername: actorUsername,
            );
            localFileVerified = true;
          } catch (_) {
            // Continue below and repair this individual file from the central
            // copy, but only after the server metadata digest has matched.
          }
        }
        if (!localFileVerified) {
          try {
            final bytes = await api.downloadAttachmentBytes(id);
            await localService.importBytes(
              id: id,
              entityType: local['entity_type'].toString(),
              entityId: local['entity_id'].toString(),
              originalName: remote['original_name']?.toString() ??
                  local['original_name']?.toString() ?? 'attachment',
              mimeType: remote['mime_type']?.toString() ?? 'application/octet-stream',
              bytes: bytes,
              expectedSha256: remote['sha256']?.toString() ?? '',
              actorId: actorId,
              actorUsername: actorUsername,
            );
            pulled++;
            warnings.add('تمت استعادة المرفق المحلي ${local['original_name'] ?? id} من النسخة المركزية بعد التحقق من بصمته.');
          } catch (error) {
            failures.add('تعذرت استعادة المرفق ${local['original_name'] ?? id}: $error');
          }
        }
        continue;
      }

      final item = localFilesById[id];
      if (item == null) {
        failures.add('تعذر قراءة المرفق المحلي ${local['original_name'] ?? id}.');
        continue;
      }
      try {
        final bytes = await localService.readBytes(
          item,
          actorId: actorId,
          actorUsername: actorUsername,
        );
        await api.uploadAttachment(
          id: item.id,
          entityType: item.entityType,
          entityId: item.entityId,
          fileName: item.originalName,
          mimeType: local['mime_type']?.toString().trim().isNotEmpty == true
              ? local['mime_type'].toString()
              : 'application/octet-stream',
          bytes: bytes,
        );
        pushed++;
      } catch (error) {
        failures.add('رفع المرفق ${item.originalName}: $error');
      }
    }

    final localEntityIds = <String, Set<String>>{};
    for (final entry in _attachmentEntityTables.entries) {
      try {
        final rows = await db.query(entry.value, columns: ['id']);
        localEntityIds[entry.key] = rows
            .map((row) => row['id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet();
      } catch (error) {
        failures.add('قراءة سجلات ${entry.value} للمرفقات: $error');
      }
    }

    for (final remote in remoteRows) {
      final id = remote['id']?.toString() ?? '';
      if (id.isEmpty || localById.containsKey(id) || pendingDeleteIds.contains(id)) continue;
      final entityType = remote['entity_type']?.toString().toLowerCase() ?? '';
      final entityId = remote['entity_id']?.toString() ?? '';
      final table = _attachmentEntityTables[entityType];
      if (table == null || entityId.isEmpty) {
        warnings.add('تجاوز مرفق مركزي ذو نوع سجل غير مدعوم: ${remote['original_name'] ?? id}.');
        continue;
      }
      if (!(localEntityIds[entityType]?.contains(entityId) ?? false)) {
        // Do not create orphaned binary files before their parent record has
        // been synchronized to this workstation.
        continue;
      }
      try {
        final bytes = await api.downloadAttachmentBytes(id);
        await localService.importBytes(
          id: id,
          entityType: entityType,
          entityId: entityId,
          originalName: remote['original_name']?.toString() ?? 'attachment',
          mimeType: remote['mime_type']?.toString() ?? 'application/octet-stream',
          bytes: bytes,
          expectedSha256: remote['sha256']?.toString() ?? '',
          actorId: actorId,
          actorUsername: actorUsername,
        );
        pulled++;
      } catch (error) {
        failures.add('تنزيل المرفق ${remote['original_name'] ?? id}: $error');
      }
    }

    return _AttachmentSyncResult(
      pushed: pushed,
      pulled: pulled,
      warnings: warnings,
      failures: failures,
    );
  }

  static const Map<String, String> _attachmentEntityTables = {
    'device': 'devices',
    'employee': 'employees',
    'maintenance': 'maintenance_tickets',
    'maintenance_ticket': 'maintenance_tickets',
    'custody_document': 'custody_documents',
    'accessory': 'asset_accessories',
    'asset_accessory': 'asset_accessories',
    'device_component': 'device_components',
    'network_room': 'network_rooms',
    'network_outlet': 'network_outlets',
    'network_cable': 'network_cables',
    'network_cable_route': 'network_cable_routes',
    'stock_item': 'stock_items',
  };

  Future<void> _createAccessory(
    AssetFlowApiClient api,
    Map<String, Object?> local,
  ) async {
    final payload = Map<String, Object?>.from(local)
      ..remove('rowid')
      ..remove('device_id')
      ..remove('assigned_employee')
      ..remove('assigned_employee_id')
      ..remove('status')
      ..remove('condition');
    payload['status'] = 'available';
    await api.create('asset-accessories', payload);
    await _applyAccessoryState(api, local, null);
  }

  Future<void> _syncAccessory(
    AssetFlowApiClient api,
    Map<String, Object?> local,
    Map<String, dynamic> remote,
  ) async {
    final id = local['id'].toString();
    final metadata = Map<String, Object?>.from(local)
      ..remove('rowid')
      ..remove('id')
      ..remove('created_at')
      ..remove('updated_at')
      ..remove('device_id')
      ..remove('assigned_employee')
      ..remove('assigned_employee_id')
      ..remove('warehouse_id')
      ..remove('status')
      ..remove('condition');
    if (metadata.isNotEmpty) {
      await api.update('asset-accessories', id, metadata);
    }
    await _applyAccessoryState(api, local, remote);
  }

  Future<void> _applyAccessoryState(
    AssetFlowApiClient api,
    Map<String, Object?> local,
    Map<String, dynamic>? remote,
  ) async {
    final id = local['id'].toString();
    var remoteStatus = remote?['status']?.toString() ?? 'available';
    var remoteDevice = remote?['device_id']?.toString();
    var remoteEmployee = remote?['assigned_employee_id']?.toString();
    final desiredStatus = local['status']?.toString() ?? 'available';
    final desiredDevice = local['device_id']?.toString();
    final desiredEmployee = local['assigned_employee_id']?.toString();
    final desiredWarehouse = local['warehouse_id']?.toString();
    final condition = local['condition']?.toString();

    if (remoteStatus == 'attached' &&
        (desiredStatus != 'attached' || desiredDevice != remoteDevice)) {
      await api.accessoryAction(id, action: 'detach', reason: 'Synchronized accessory detachment');
      remoteStatus = 'available';
      remoteDevice = null;
      remoteEmployee = null;
    }

    if (desiredStatus == 'attached' &&
        desiredDevice != null &&
        desiredDevice.isNotEmpty &&
        (remoteStatus != 'attached' || remoteDevice != desiredDevice)) {
      await api.accessoryAction(
        id,
        action: 'attach',
        deviceId: desiredDevice,
        reason: 'Synchronized accessory attachment',
      );
      remoteStatus = 'attached';
      remoteDevice = desiredDevice;
    } else if (desiredEmployee != null &&
        desiredEmployee.isNotEmpty &&
        desiredEmployee != remoteEmployee &&
        desiredStatus != 'attached') {
      await api.accessoryAction(
        id,
        action: 'issue_to_employee',
        employeeId: desiredEmployee,
        reason: 'Synchronized employee issue',
      );
      remoteEmployee = desiredEmployee;
      remoteStatus = 'available';
    } else if ((desiredEmployee == null || desiredEmployee.isEmpty) &&
        remoteEmployee != null &&
        desiredStatus == 'available' &&
        desiredWarehouse != null &&
        desiredWarehouse.isNotEmpty) {
      await api.accessoryAction(
        id,
        action: 'return_to_warehouse',
        warehouseId: desiredWarehouse,
        reason: 'Synchronized return to warehouse',
      );
      remoteEmployee = null;
    }

    if (desiredStatus == 'maintenance' &&
        remoteStatus != 'maintenance') {
      if (remoteStatus == 'attached') {
        await api.accessoryAction(id, action: 'detach', reason: 'Detach before maintenance sync');
      }
      await api.accessoryAction(
        id,
        action: 'maintenance',
        condition: 'maintenance',
        reason: 'Synchronized maintenance status',
      );
    } else if (desiredStatus == 'damaged' && remoteStatus != 'damaged') {
      if (remoteStatus == 'attached') {
        await api.accessoryAction(id, action: 'detach', reason: 'Detach before damage sync');
      }
      await api.accessoryAction(
        id,
        action: 'condition_update',
        condition: 'damaged',
        reason: 'Synchronized damaged condition',
      );
    } else if (desiredStatus == 'retired' && remoteStatus != 'retired') {
      if (remoteStatus == 'attached') {
        await api.accessoryAction(id, action: 'detach', reason: 'Detach before retirement sync');
      }
      await api.accessoryAction(id, action: 'retire', reason: 'Synchronized retirement');
    } else if (condition != null &&
        condition.isNotEmpty &&
        condition != remote?['condition']?.toString() &&
        desiredStatus != 'maintenance' &&
        desiredStatus != 'damaged' &&
        desiredStatus != 'retired') {
      await api.accessoryAction(
        id,
        action: 'condition_update',
        condition: condition,
        reason: 'Synchronized accessory condition',
      );
    }
  }

  Future<void> _createComponent(
    AssetFlowApiClient api,
    Map<String, Object?> local,
  ) async {
    final status = local['status']?.toString() ?? 'in_stock';
    final initialStatus = status == 'in_stock' ? 'in_stock' : 'installed';
    final created = await api.registerDeviceComponent(
      id: local['id']?.toString(),
      deviceId: local['device_id']?.toString() ?? '',
      componentType: local['component_type']?.toString() ?? 'other',
      name: local['name']?.toString() ?? 'Component',
      componentNumber: local['component_number']?.toString(),
      manufacturer: local['manufacturer']?.toString(),
      model: local['model']?.toString(),
      serialNumber: local['serial_number']?.toString(),
      partNumber: local['part_number']?.toString(),
      condition: local['condition']?.toString(),
      initialStatus: initialStatus,
      specifications: _decodeMap(local['specifications_json']),
      reason: 'Synchronized component registration',
    );
    final id = created['id'].toString();
    if (status == 'removed') {
      await api.componentAction(id, action: 'remove', reason: 'Synchronized component removal');
    } else if (status == 'retired') {
      await api.componentAction(id, action: 'retire', reason: 'Synchronized component retirement');
    } else if (status == 'maintenance' || status == 'damaged') {
      await api.componentAction(
        id,
        action: 'condition_update',
        condition: status == 'maintenance' ? 'maintenance' : 'damaged',
        reason: 'Synchronized component condition',
      );
    }
  }

  Future<void> _syncComponent(
    AssetFlowApiClient api,
    Map<String, Object?> local,
    Map<String, dynamic> remote,
  ) async {
    final id = local['id'].toString();
    final localStatus = local['status']?.toString() ?? 'in_stock';
    final remoteStatus = remote['status']?.toString() ?? 'in_stock';
    final localDevice = local['device_id']?.toString();
    final remoteDevice = remote['device_id']?.toString();
    final localCondition = local['condition']?.toString();
    final remoteCondition = remote['condition']?.toString();

    if (localStatus == 'installed' && remoteStatus != 'installed') {
      await api.componentAction(
        id,
        action: 'install',
        deviceId: localDevice,
        reason: 'Synchronized component installation',
        condition: localCondition,
      );
    } else if (localStatus == 'removed' && remoteStatus == 'installed') {
      await api.componentAction(id, action: 'remove', reason: 'Synchronized component removal');
    } else if (localStatus == 'in_stock' && remoteStatus != 'in_stock') {
      if (remoteStatus == 'installed') {
        await api.componentAction(id, action: 'remove', reason: 'Remove before stock return sync');
      }
      await api.componentAction(id, action: 'repair', reason: 'Synchronized component return to stock', condition: localCondition ?? 'سليم');
    } else if (localStatus == 'retired' && remoteStatus != 'retired') {
      if (remoteStatus == 'installed') {
        await api.componentAction(id, action: 'remove', reason: 'Remove before component retirement sync');
      }
      await api.componentAction(id, action: 'retire', reason: 'Synchronized component retirement');
    } else if (localCondition != null && localCondition != remoteCondition) {
      await api.componentAction(
        id,
        action: 'condition_update',
        reason: 'Synchronized component condition',
        condition: localCondition,
      );
    }

    // Preserve the latest device assignment for already-installed components.
    if (localStatus == 'installed' && remoteStatus == 'installed' &&
        localDevice != null && remoteDevice != localDevice) {
      // A cross-device component transfer must be recorded as remove then install.
      await api.componentAction(id, action: 'remove', reason: 'Component transfer from prior device');
      await api.componentAction(id, action: 'install', deviceId: localDevice, reason: 'Component transfer to new device');
    }
  }

  Map<String, Object?> _decodeMap(Object? raw) {
    try {
      final value = jsonDecode(raw?.toString() ?? '{}');
      if (value is Map) return Map<String, Object?>.from(value);
    } catch (_) {}
    return const {};
  }

  Map<String, Object?> _cablePayload(Map<String, Object?> row) => {
    'id': row['id'],
    'cableNumber': row['cable_number'],
    'connectionType': row['connection_type'],
    'endpointAType': row['endpoint_a_type'],
    'endpointAId': row['endpoint_a_id'],
    'endpointAPort': row['endpoint_a_port'],
    'endpointBType': row['endpoint_b_type'],
    'endpointBId': row['endpoint_b_id'],
    'endpointBPort': row['endpoint_b_port'],
    'cableType': row['cable_type'],
    'lengthMeters': row['length_m'],
    'lengthKind': row['length_kind'],
    'usageType': row['usage_type'],
    'status': row['status'],
    'stockItemId': row['stock_item_id'],
    'stockWarehouseId': row['stock_warehouse_id'],
    'notes': _cableNotes(row),
  };

  String? _cableNotes(Map<String, Object?> row) {
    try {
      final json = row['data_json']?.toString();
      if (json == null || json.isEmpty) return null;
      final decoded = jsonDecode(json);
      if (decoded is Map) return decoded['notes']?.toString();
    } catch (_) {}
    return null;
  }

  /// Reports local custody documents that have no corresponding central
  /// record. These are not replayed because generic CRUD cannot preserve the
  /// server's atomic validation and audit rules.
  static List<String> localCustodyOutboxWarnings({
    required List<Map<String, Object?>> localRows,
    required List<Map<String, dynamic>> remoteRows,
  }) {
    final remoteIds = remoteRows
        .map((row) => row['id']?.toString())
        .whereType<String>()
        .toSet();
    final remoteDocumentNumbers = remoteRows
        .map((row) => row['document_number']?.toString())
        .whereType<String>()
        .toSet();
    final pendingDocuments = localRows.where((row) {
      final id = row['id']?.toString() ?? '';
      final number = row['document_number']?.toString() ?? '';
      return id.isNotEmpty &&
          !remoteIds.contains(id) &&
          (number.isEmpty || !remoteDocumentNumbers.contains(number));
    }).toList(growable: false);
    if (pendingDocuments.isEmpty) return const [];

    final examples = pendingDocuments
        .take(5)
        .map((row) => row['document_number']?.toString() ?? row['id'].toString())
        .join(', ');
    return [
      'توجد ${pendingDocuments.length} محاضر عهدة محلية لم تُرسل إلى الخادم؛ '
      'مزامنة CRUD لا تعيد تنفيذ معاملات العهدة بأمان. أمثلة: $examples',
    ];
  }

  Future<List<Map<String, dynamic>>> _fetchAll(
    AssetFlowApiClient api,
    String resource,
  ) async {
    final rows = <Map<String, dynamic>>[];
    var offset = 0;
    while (true) {
      final page = await api.list(resource, limit: _pageSize, offset: offset);
      rows.addAll(page);
      if (page.length < _pageSize) break;
      offset += page.length;
    }
    return rows;
  }

  bool _mayPush(
    String table,
    Map<String, Object?> local,
    Map<String, dynamic>? remote,
  ) {
    if (table == 'devices') {
      final employeeId = local['assigned_employee_id']?.toString().trim() ?? '';
      final employeeName = local['assigned_employee']?.toString().trim() ?? '';
      final status = local['status']?.toString().trim() ?? '';
      if (employeeId.isNotEmpty || employeeName.isNotEmpty) return false;
      if (status.isNotEmpty && status != 'متاح' && status != 'available') {
        return false;
      }
    }
    if (table == 'employees' && remote == null) {
      final departmentId = local['department_id']?.toString().trim() ?? '';
      final departmentName = local['department']?.toString().trim() ?? '';
      if (departmentName.isNotEmpty && departmentId.isEmpty) return false;
    }
    return true;
  }

  Map<String, Object?> _pushPayload(
    String table,
    Map<String, Object?> source, {
    required bool creating,
  }) {
    final payload = Map<String, Object?>.from(source)..remove('rowid');
    if (!creating) {
      payload.remove('id');
      payload.remove('created_at');
    }

    // These properties can only change through dedicated, audited business
    // operations on the server.
    if (table == 'devices' && !creating) {
      payload.remove('assigned_employee');
      payload.remove('assigned_employee_id');
      payload.remove('status');
    }
    if (table == 'employees' && !creating) {
      payload.remove('department');
      payload.remove('department_id');
    }
    return payload;
  }

  Map<String, Object?> _pullPayload(
    String table,
    Map<String, dynamic> source,
    Set<String> localColumns,
  ) {
    final row = <String, Object?>{};
    for (final entry in source.entries) {
      if (localColumns.contains(entry.key)) row[entry.key] = entry.value;
    }

    // Account identifiers are installation-specific and are never copied
    // between the local user store and the central authentication store.
    for (final key in const ['actor_id', 'actor_user_id', 'user_id']) {
      if (row.containsKey(key)) row[key] = null;
    }
    return row;
  }

  bool _isNewer(Map<String, Object?> local, Map<String, dynamic> remote) {
    final localStamp = _timestamp(local['updated_at'] ?? local['created_at']);
    final remoteStamp = _timestamp(remote['updated_at'] ?? remote['created_at']);
    if (localStamp == null) return false;
    if (remoteStamp == null) return true;
    return localStamp.isAfter(remoteStamp);
  }

  DateTime? _timestamp(Object? value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString())?.toUtc();
  }

  Future<Set<String>> _tableColumns(Database db, String table) async {
    final rows = await db.rawQuery('PRAGMA table_info("$table");');
    return rows.map((row) => row['name'].toString()).toSet();
  }

  Future<void> _upsert(
    DatabaseExecutor executor,
    String table,
    Map<String, Object?> row,
  ) async {
    final names = row.keys.toList();
    if (!names.contains('id')) return;
    final quotedTable = _quote(table);
    final columns = names.map(_quote).join(', ');
    final placeholders = List.filled(names.length, '?').join(', ');
    final updates = names
        .where((name) => name != 'id')
        .map((name) => '${_quote(name)} = excluded.${_quote(name)}')
        .join(', ');
    final conflictAction = updates.isEmpty
        ? 'DO NOTHING'
        : 'DO UPDATE SET $updates';
    await executor.rawInsert(
      'INSERT INTO $quotedTable ($columns) VALUES ($placeholders) '
      'ON CONFLICT("id") $conflictAction;',
      names.map((name) => row[name]).toList(),
    );
  }

  String _quote(String identifier) =>
      '"${identifier.replaceAll('"', '""')}"';
}

class _SyncResource {
  const _SyncResource(this.apiName, this.table, {this.push = true});
  final String apiName;
  final String table;
  final bool push;
}

class _AttachmentSyncResult {
  const _AttachmentSyncResult({
    required this.pushed,
    required this.pulled,
    required this.warnings,
    required this.failures,
  });

  final int pushed;
  final int pulled;
  final List<String> warnings;
  final List<String> failures;
}

class AssetFlowSyncSummary {
  const AssetFlowSyncSummary({
    required this.pushed,
    required this.pulled,
    required this.unchanged,
    required this.skipped,
    required this.failures,
    this.warnings = const [],
    required this.resourcesProcessed,
  });

  final int pushed;
  final int pulled;
  final int unchanged;
  final int skipped;
  final List<String> failures;
  final List<String> warnings;
  final int resourcesProcessed;

  bool get hasFailures => failures.isNotEmpty;
  bool get hasWarnings => warnings.isNotEmpty;
  bool get hasAlerts => hasFailures || hasWarnings;
}
