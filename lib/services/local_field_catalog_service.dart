import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'local_database.dart';

/// Persists user-added dropdown/autocomplete values in the encrypted local DB.
/// Values are suggestions only; they never constrain or replace typed input.
class LocalFieldCatalogService {
  LocalFieldCatalogService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;

  String _settingKey(String catalogKey) => 'field_catalog.' + catalogKey;

  Future<List<String>> values(String catalogKey) async {
    final db = await _database.database;
    final rows = await db.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [_settingKey(catalogKey)],
      limit: 1,
    );
    if (rows.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(rows.first['value']?.toString() ?? '[]');
      if (decoded is! List) return const <String>[];
      return decoded.map((value) => value.toString().trim())
          .where((value) => value.isNotEmpty).toSet().toList();
    } catch (_) {
      return const <String>[];
    }
  }

  Future<void> remember(String catalogKey, String? rawValue) =>
      rememberAll(<String, String?>{catalogKey: rawValue});

  Future<void> rememberAll(Map<String, String?> entries) async {
    final cleaned = <String, String>{};
    for (final entry in entries.entries) {
      final value = entry.value?.trim() ?? '';
      if (entry.key.trim().isNotEmpty && value.isNotEmpty) {
        cleaned[entry.key.trim()] = value;
      }
    }
    if (cleaned.isEmpty) return;

    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      for (final entry in cleaned.entries) {
        final key = _settingKey(entry.key);
        final rows = await txn.query(
          'app_settings',
          columns: ['value'],
          where: 'key = ?',
          whereArgs: [key],
          limit: 1,
        );
        final previous = <String>[];
        if (rows.isNotEmpty) {
          try {
            final decoded = jsonDecode(rows.first['value']?.toString() ?? '[]');
            if (decoded is List) previous.addAll(decoded.map((value) => value.toString().trim()));
          } catch (_) {
            // Replace a malformed old catalog with the newly saved value.
          }
        }
        final values = <String>[];
        final seen = <String>{};
        for (final value in [...previous, entry.value]) {
          final item = value.trim();
          if (item.isNotEmpty && seen.add(item.toLowerCase())) values.add(item);
        }
        await txn.insert(
          'app_settings',
          {'key': key, 'value': jsonEncode(values), 'updated_at': now},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }
}
