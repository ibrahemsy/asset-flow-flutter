import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Small abstraction so key lifecycle rules can be tested without a platform
/// keychain/credential manager.
abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  FlutterSecureKeyValueStore({FlutterSecureStorage? storage})
      : _storage = storage ?? FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Manages the database encryption key independently from database opening.
///
/// The pending slot is a crash-recovery marker: callers stage a key before
/// encrypting/rekeying a database, validate the encrypted database, and only
/// then promote the pending key to the active slot.
class LocalDatabaseKeyStore {
  LocalDatabaseKeyStore({SecureKeyValueStore? storage})
      : _storage = storage ?? FlutterSecureKeyValueStore();

  static const _activeKeyName = 'asset_flow.database_key.v1';
  static const _pendingKeyName = 'asset_flow.database_key.pending.v1';
  static const keyBytes = 32;
  static const keyHexLength = keyBytes * 2;

  final SecureKeyValueStore _storage;

  /// Returns all safe candidates in recovery order. The database opener must
  /// try each candidate on a read-only connection and run integrity/schema
  /// validation before allowing writes. A null candidate means legacy/plain
  /// SQLite with no key. This handles a crash before, during, or after rekey.
  Future<List<String?>> readKeyCandidatesForOpen() async {
    final pending = await _readValidated(_pendingKeyName);
    final active = await _readValidated(_activeKeyName);
    final candidates = <String?>[];
    if (pending != null) candidates.add(pending);
    if (active != null && active != pending) candidates.add(active);
    candidates.add(null);
    return candidates;
  }

  /// Compatibility helper for callers that only need the preferred key.
  /// Database recovery code must use [readKeyCandidatesForOpen] instead.
  Future<String?> readKeyForOpen() async {
    final candidates = await readKeyCandidatesForOpen();
    for (final candidate in candidates) {
      if (candidate != null) return candidate;
    }
    return null;
  }

  Future<String> stageNewKey() async {
    final existing = await _readValidated(_pendingKeyName);
    if (existing != null) return existing;

    // A migration may need a fresh key even when an active key already
    // exists. Keep both slots until the caller validates and promotes.
    final random = Random.secure();
    final key = List<int>.generate(keyBytes, (_) => random.nextInt(256))
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    await _storage.write(_pendingKeyName, key);
    final persisted = await _readValidated(_pendingKeyName);
    if (persisted != key) {
      throw StateError('تعذر حفظ مفتاح قاعدة البيانات في المخزن الآمن.');
    }
    return key;
  }

  Future<void> promotePendingKey() async {
    final pending = await _readValidated(_pendingKeyName);
    if (pending == null) {
      throw StateError('لا يوجد مفتاح مرحلي لاعتماده.');
    }
    await _storage.write(_activeKeyName, pending);
    final active = await _readValidated(_activeKeyName);
    if (active != pending) {
      throw StateError('تعذر اعتماد مفتاح قاعدة البيانات في المخزن الآمن.');
    }
    await _storage.delete(_pendingKeyName);
  }

  Future<String?> readActiveKey() => _readValidated(_activeKeyName);

  Future<String?> readPendingKey() => _readValidated(_pendingKeyName);

  Future<void> clearPendingKey() => _storage.delete(_pendingKeyName);

  Future<void> replaceActiveKey(String key) async {
    _validateKey(key);
    await _storage.write(_activeKeyName, key.toLowerCase());
    final persisted = await _readValidated(_activeKeyName);
    if (persisted != key.toLowerCase()) {
      throw StateError('تعذر حفظ مفتاح قاعدة البيانات المستعاد.');
    }
    await _storage.delete(_pendingKeyName);
  }

  Future<void> clearAllKeys() async {
    await _storage.delete(_pendingKeyName);
    await _storage.delete(_activeKeyName);
  }

  Future<String?> _readValidated(String name) async {
    final value = await _storage.read(name);
    if (value == null) return null;
    _validateKey(value);
    return value.toLowerCase();
  }

  static void _validateKey(String key) {
    if (key.length != keyHexLength || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(key)) {
      throw const FormatException('مفتاح قاعدة البيانات المخزن غير صالح.');
    }
  }
}
