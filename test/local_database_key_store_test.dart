import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/services/local_database_key_store.dart';

class _MemorySecureStore implements SecureKeyValueStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  group('LocalDatabaseKeyStore', () {
    late _MemorySecureStore backend;
    late LocalDatabaseKeyStore store;

    setUp(() {
      backend = _MemorySecureStore();
      store = LocalDatabaseKeyStore(storage: backend);
    });

    test('stages one random 256-bit key and reuses it after restart', () async {
      final first = await store.stageNewKey();
      final second = await store.stageNewKey();
      expect(first, hasLength(64));
      expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(first), isTrue);
      expect(second, first);
      expect(await store.readKeyCandidatesForOpen(), [first, null]);
    });

    test('promotes pending key only after database validation', () async {
      final key = await store.stageNewKey();
      await store.promotePendingKey();
      expect(await store.readKeyCandidatesForOpen(), [key, null]);
      expect(backend.values.containsKey(LocalDatabaseKeyStore.activeKeyName), isTrue);
      expect(backend.values.containsKey(LocalDatabaseKeyStore.pendingKeyName), isFalse);
    });

    test('stages a restored backup key without replacing the active key', () async {
      final active = List.filled(32, '11').join();
      final restored = List.filled(32, 'ab').join();
      backend.values[LocalDatabaseKeyStore.activeKeyName] = active;

      await store.stageRestoredKey(restored);

      expect(await store.readActiveKey(), active);
      expect(await store.readPendingKey(), restored);
      expect(await store.readKeyCandidatesForOpen(), [restored, active, null]);
    });

    test('rejects malformed stored key', () async {
      backend.values[LocalDatabaseKeyStore.activeKeyName] = 'not-a-key';
      await expectLater(store.readKeyCandidatesForOpen(), throwsA(isA<FormatException>()));
    });

    test('offers pending then active key during interrupted rotation', () async {
      final active = List.filled(32, '11').join();
      final pending = List.filled(32, '22').join();
      backend.values[LocalDatabaseKeyStore.activeKeyName] = active;
      backend.values[LocalDatabaseKeyStore.pendingKeyName] = pending;
      expect(await store.readKeyCandidatesForOpen(), [pending, active, null]);
    });

    test('keeps active key when staging a replacement', () async {
      final active = List.filled(32, '11').join();
      backend.values[LocalDatabaseKeyStore.activeKeyName] = active;
      final pending = await store.stageNewKey();
      expect(pending, isNot(active));
      expect(await store.readActiveKey(), active);
      expect(await store.readPendingKey(), pending);
    });

    test('restored key replaces active key and clears pending marker', () async {
      backend.values[LocalDatabaseKeyStore.pendingKeyName] = List.filled(32, '11').join();
      final restored = List.filled(32, 'ab').join();
      await store.replaceActiveKey(restored);
      expect(await store.readKeyCandidatesForOpen(), [restored, null]);
    });

    test('offers plaintext fallback when no key exists', () async {
      expect(await store.readKeyCandidatesForOpen(), [null]);
    });

    test('cannot promote without a staged key', () async {
      await expectLater(store.promotePendingKey(), throwsA(isA<StateError>()));
    });
  });
}
