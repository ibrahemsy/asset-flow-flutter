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

    test('promotes a pending key only after caller validates database', () async {
      final key = await store.stageNewKey();
      await store.promotePendingKey();

      expect(await store.readKeyCandidatesForOpen(), [key, null]);
      expect(backend.values.containsKey('asset_flow.database_key.v1'), isTrue);
      expect(backend.values.containsKey('asset_flow.database_key.pending.v1'), isFalse);
    });

    test('fails closed when stored key is malformed', () async {
      backend.values['asset_flow.database_key.v1'] = 'not-a-key';

      await expectLater(
        store.readKeyCandidatesForOpen(),
        throwsA(isA<FormatException>()),
      );
    });

    test('prefers pending key during interrupted key rotation', () async {
      final active = List.filled(32, '11').join();
      final pending = List.filled(32, '22').join();
      backend.values['asset_flow.database_key.v1'] = active;
      backend.values['asset_flow.database_key.pending.v1'] = pending;

      expect(await store.readActiveKey(), active);
      expect(await store.readPendingKey(), pending);
      expect(await store.readKeyCandidatesForOpen(), [pending, active, null]);
    });

    test('stages a fresh key while retaining the active key for rollback', () async {
      final active = List.filled(32, '11').join();
      backend.values['asset_flow.database_key.v1'] = active;

      final pending = await store.stageNewKey();

      expect(pending, hasLength(64));
      expect(pending, isNot(active));
      expect(await store.readActiveKey(), active);
      expect(await store.readKeyForOpen(), pending);
    });

    test('restored key replaces local key and clears migration marker', () async {
      backend.values['asset_flow.database_key.pending.v1'] = List.filled(32, '11').join();
      await store.replaceActiveKey(List.filled(32, 'ab').join());

      expect(await store.readKeyCandidatesForOpen(), [List.filled(32, 'ab').join(), null]);
      expect(backend.values.containsKey('asset_flow.database_key.pending.v1'), isFalse);
    });

    test('offers plaintext fallback when no key has been provisioned', () async {
      expect(await store.readKeyCandidatesForOpen(), [null]);
    });

    test('cannot promote without a staged key', () async {
      await expectLater(
        store.promotePendingKey(),
        throwsA(isA<StateError>()),
      );
    });
  });
}
