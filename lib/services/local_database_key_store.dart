import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Storage boundary allows key lifecycle tests without a Windows credential
/// manager. Production Windows storage is provided by flutter_secure_storage.
abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  FlutterSecureKeyValueStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Two-slot key lifecycle for crash-recoverable encryption and key rotation.
///
/// The database coordinator must test each candidate using a read-only
/// connection, then run integrity/schema checks before allowing writes.
class LocalDatabaseKeyStore {
  LocalDatabaseKeyStore({SecureKeyValueStore? storage})
      : _storage = storage ?? FlutterSecureKeyValueStore();

  static const activeKeyName = 'asset_flow.database_key.v1';
  static const pendingKeyName = 'asset_flow.database_key.pending.v1';
  static const keyBytes = 32;
  static const keyHexLength = keyBytes * 2;

  final SecureKeyValueStore _storage;

  Future<List<String?>> readKeyCandidatesForOpen() async {
    final pending = await _readValidated(pendingKeyName);
    final active = await _readValidated(activeKeyName);
    final candidates = <String?>[];
    if (pending != null) candidates.add(pending);
    if (active != null && active != pending) candidates.add(active);
    candidates.add(null); // Legacy plaintext database candidate.
    return candidates;
  }

  Future<String> stageNewKey() async {
    final existing = await _readValidated(pendingKeyName);
    if (existing != null) return existing;

    final random = Random.secure();
    final key = List<int>.generate(keyBytes, (_) => random.nextInt(256))
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    await _storage.write(pendingKeyName, key);
    if (await _readValidated(pendingKeyName) != key) {
      throw StateError('تعذر حفظ مفتاح قاعدة البيانات في المخزن الآمن.');
    }
    return key;
  }

  /// Stage a key imported from an authenticated portable backup. The
  /// caller must validate the backup database with this key before promotion.
  Future<void> stageRestoredKey(String key) async {
    _validateKey(key);
    await _storage.write(pendingKeyName, key.toLowerCase());
    if (await _readValidated(pendingKeyName) != key.toLowerCase()) {
      throw StateError('تعذر حفظ مفتاح النسخة المستعادة في المخزن الآمن.');
    }
  }

  Future<void> promotePendingKey() async {
    final pending = await _readValidated(pendingKeyName);
    if (pending == null) {
      throw StateError('لا يوجد مفتاح مرحلي لاعتماده.');
    }
    await _storage.write(activeKeyName, pending);
    if (await _readValidated(activeKeyName) != pending) {
      throw StateError('تعذر اعتماد مفتاح قاعدة البيانات في المخزن الآمن.');
    }
    await _storage.delete(pendingKeyName);
  }

  Future<String?> readActiveKey() => _readValidated(activeKeyName);
  Future<String?> readPendingKey() => _readValidated(pendingKeyName);
  Future<void> clearPendingKey() => _storage.delete(pendingKeyName);

  Future<void> replaceActiveKey(String key) async {
    _validateKey(key);
    await _storage.write(activeKeyName, key.toLowerCase());
    if (await _readValidated(activeKeyName) != key.toLowerCase()) {
      throw StateError('تعذر حفظ مفتاح قاعدة البيانات المستعاد.');
    }
    await _storage.delete(pendingKeyName);
  }

  Future<void> clearAllKeys() async {
    await _storage.delete(pendingKeyName);
    await _storage.delete(activeKeyName);
  }

  Future<String?> _readValidated(String name) async {
    final value = await _storage.read(name);
    if (value == null) return null;
    _validateKey(value);
    return value.toLowerCase();
  }

  static void _validateKey(String key) {
    if (key.length != keyHexLength ||
        !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(key)) {
      throw const FormatException('مفتاح قاعدة البيانات المخزن غير صالح.');
    }
  }
}
