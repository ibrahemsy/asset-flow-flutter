import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

/// Local username/password authentication. No network or external identity
/// provider is used. The first account is bootstrapped exactly once.
class LocalAuthService {
  LocalAuthService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const int _iterations = 120000;
  static const int _saltBytes = 16;
  static const int _derivedKeyBits = 256;
  static const _uuid = Uuid();

  Future<bool> needsFirstDirectorSetup() async {
    final db = await _database.database;
    final rows = await db.rawQuery('SELECT COUNT(*) AS total FROM users');
    return (rows.first['total'] as int? ?? 0) == 0;
  }

  Future<Map<String, Object?>> createFirstDirector({
    required String username,
    required String displayName,
    required String password,
  }) async {
    final normalizedUsername = _normalizeUsername(username);
    _validatePassword(password);
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final credentials = await _derivePassword(password);
    final user = <String, Object?>{
      'id': _uuid.v4(),
      'username': normalizedUsername,
      'display_name': displayName.trim(),
      'password_hash': credentials.hash,
      'password_salt': credentials.salt,
      'password_iterations': _iterations,
      'role': 'director',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    };

    await db.transaction((txn) async {
      final countRows = await txn.rawQuery('SELECT COUNT(*) AS total FROM users');
      final count = countRows.first['total'] as int? ?? 0;
      if (count != 0) {
        throw StateError('تم إنشاء مدير النظام مسبقاً.');
      }
      await txn.insert('users', user);
      await txn.insert('audit_logs', {
        'id': _uuid.v4(),
        'actor_user_id': user['id'],
        'action': 'bootstrap_director',
        'entity_type': 'user',
        'entity_id': user['id'],
        'details': 'إنشاء مدير النظام المحلي الأول',
        'created_at': now,
      });
    });
    return Map<String, Object?>.from(user)
      ..remove('password_hash')
      ..remove('password_salt')
      ..remove('password_iterations');
  }

  Future<Map<String, Object?>?> signIn({
    required String username,
    required String password,
  }) async {
    final db = await _database.database;
    final rows = await db.query(
      'users',
      where: 'username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [_normalizeUsername(username)],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final user = rows.first;
    final salt = base64Decode(user['password_salt'] as String);
    final expected = base64Decode(user['password_hash'] as String);
    final iterations = user['password_iterations'] as int;
    final actual = await _derive(password, salt, iterations);
    if (!_constantTimeEquals(expected, actual)) return null;

    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'users',
      {'last_login_at': now, 'updated_at': now},
      where: 'id = ?',
      whereArgs: [user['id']],
    );
    return Map<String, Object?>.from(user)
      ..remove('password_hash')
      ..remove('password_salt')
      ..remove('password_iterations');
  }

  Future<Map<String, Object?>> createUser({
    required String actorUserId,
    required String username,
    required String displayName,
    required String password,
    required String role,
  }) async {
    if (!const {'technician', 'viewer'}.contains(role)) {
      throw ArgumentError('الدور المحدد غير مسموح بإنشائه من هذه العملية.');
    }
    final db = await _database.database;
    final actors = await db.query(
      'users',
      columns: ['id'],
      where: "id = ? AND role = 'director' AND is_active = 1",
      whereArgs: [actorUserId],
      limit: 1,
    );
    if (actors.isEmpty) {
      throw StateError('هذه العملية متاحة لمدير النظام المحلي فقط.');
    }

    final normalizedUsername = _normalizeUsername(username);
    _validatePassword(password);
    final credentials = await _derivePassword(password);
    final now = DateTime.now().toUtc().toIso8601String();
    final user = <String, Object?>{
      'id': _uuid.v4(),
      'username': normalizedUsername,
      'display_name': displayName.trim(),
      'password_hash': credentials.hash,
      'password_salt': credentials.salt,
      'password_iterations': _iterations,
      'role': role,
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    };

    await db.transaction((txn) async {
      await txn.insert('users', user);
      await txn.insert('audit_logs', {
        'id': _uuid.v4(),
        'actor_user_id': actorUserId,
        'action': 'create_local_user',
        'entity_type': 'user',
        'entity_id': user['id'],
        'details': 'إنشاء مستخدم محلي بالدور $role',
        'created_at': now,
      });
    });

    return Map<String, Object?>.from(user)
      ..remove('password_hash')
      ..remove('password_salt')
      ..remove('password_iterations');
  }

  String _normalizeUsername(String value) {
    final result = value.trim().toLowerCase();
    if (result.length < 3 ||
        result.length > 64 ||
        !RegExp(r'^[a-z0-9._-]+$').hasMatch(result)) {
      throw ArgumentError(
        'اسم المستخدم يجب أن يكون من 3 إلى 64 حرفاً إنجليزياً أو رقماً أو (._-).',
      );
    }
    return result;
  }

  void _validatePassword(String password) {
    if (password.length < 10 || password.length > 256) {
      throw ArgumentError('كلمة المرور يجب أن تكون بين 10 و256 محرفاً.');
    }
  }

  Future<_PasswordCredentials> _derivePassword(String password) async {
    final random = Random.secure();
    final salt = List<int>.generate(_saltBytes, (_) => random.nextInt(256));
    final hash = await _derive(password, salt, _iterations);
    return _PasswordCredentials(
      hash: base64Encode(hash),
      salt: base64Encode(salt),
    );
  }

  Future<List<int>> _derive(
    String password,
    List<int> salt,
    int iterations,
  ) async {
    final algorithm = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: _derivedKeyBits,
    );
    final key = await algorithm.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    return key.extractBytes();
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }
}

class _PasswordCredentials {
  const _PasswordCredentials({required this.hash, required this.salt});

  final String hash;
  final String salt;
}
