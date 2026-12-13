import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

/// Authentication and account administration stored exclusively in SQLite.
/// Passwords are never stored in clear text.
class LocalUser {
  const LocalUser({
    required this.id,
    required this.username,
    required this.displayName,
    required this.role,
    this.isActive = true,
    this.mustChangePassword = false,
  });

  final String id;
  final String username;
  final String displayName;
  final String role;
  final bool isActive;
  final bool mustChangePassword;

  bool get isAdministrator => role == 'director';
}

class LocalAuthService {
  LocalAuthService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const int _iterations = 600000;
  static const int _legacyIterations = 120000;
  static const int _saltLength = 16;
  static const int _keyLength = 32;
  static const _uuid = Uuid();

  Future<bool> hasAnyUser() async {
    final db = await _database.database;
    final rows = await db.rawQuery('SELECT COUNT(*) AS total FROM app_users');
    return (rows.first['total'] as int? ?? 0) > 0;
  }

  /// First-run bootstrap is atomic and can only succeed once.
  Future<LocalUser> createFirstAdministrator({
    required String username,
    required String displayName,
    required String password,
  }) async {
    final normalized = _validate(username, displayName, password);
    return _database.transaction((txn) async {
      final countRows = await txn.rawQuery('SELECT COUNT(*) FROM app_users');
      final count = int.tryParse(countRows.first.values.first.toString()) ?? 0;
      if (count != 0) {
        throw StateError('تم إنشاء المدير الأول مسبقاً.');
      }
      return _insertUser(
        txn,
        username: normalized.$1,
        displayName: normalized.$2,
        password: password,
        role: 'director',
      );
    });
  }

  Future<LocalUser> createUser({
    required String username,
    required String displayName,
    required String password,
    required String role,
    required String actingAdministratorId,
  }) async {
    if (role != 'director' && role != 'technician' && role != 'viewer') {
      throw ArgumentError('الدور الوظيفي غير صالح.');
    }
    final normalized = _validate(username, displayName, password);
    return _database.transaction((txn) async {
      final admins = await txn.query(
        'app_users',
        columns: ['id'],
        where: 'id = ? AND role = ? AND is_active = 1',
        whereArgs: [actingAdministratorId, 'director'],
        limit: 1,
      );
      if (admins.isEmpty) throw StateError('هذه العملية تتطلب صلاحية المدير.');
      return _insertUser(
        txn,
        username: normalized.$1,
        displayName: normalized.$2,
        password: password,
        role: role,
      );
    });
  }

  static const int _maximumFailedLogins = 5;
  static const Duration _loginLockDuration = Duration(minutes: 15);

  Future<LocalUser?> signIn(String username, String password) async {
    final db = await _database.database;
    final rows = await db.query(
      'app_users',
      where: 'username = ? COLLATE NOCASE AND is_active = 1',
      whereArgs: [username.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final salt = base64Decode(row['password_salt'] as String);
    final expected = base64Decode(row['password_hash'] as String);
    final storedIterations = (row['password_iterations'] as int? ?? _legacyIterations)
        .clamp(_legacyIterations, _iterations).toInt();
    final passwordMatches = _constantTimeEquals(
      expected,
      _pbkdf2(password, salt, iterations: storedIterations),
    );
    final upgradedSalt = passwordMatches && storedIterations < _iterations
        ? _randomBytes(_saltLength)
        : null;
    final upgradedHash = upgradedSalt == null
        ? null
        : base64Encode(_pbkdf2(password, upgradedSalt));

    // Re-read credentials and account state inside the write transaction.
    // This prevents a password reset/deactivation racing with an already
    // calculated password hash and avoids returning a stale role snapshot.
    final authenticatedRow = await db.transaction<Map<String, Object?>?>((txn) async {
      final currentRows = await txn.query(
        'app_users',
        columns: [
          'username',
          'display_name',
          'role',
          'password_hash',
          'password_salt',
          'password_iterations',
          'failed_login_attempts',
          'locked_until',
          'is_active',
          'must_change_password',
        ],
        where: 'id = ?',
        whereArgs: [row['id']],
        limit: 1,
      );
      if (currentRows.isEmpty || currentRows.first['is_active'] != 1) return null;
      final current = currentRows.first;
      final currentLock = DateTime.tryParse(current['locked_until']?.toString() ?? '');
      final transactionNow = DateTime.now().toUtc();
      if (currentLock != null && currentLock.isAfter(transactionNow)) return null;

      // Credentials may have changed after the initial PBKDF2 calculation.
      // Require an exact credential snapshot match before accepting it.
      if (current['password_hash'] != row['password_hash'] ||
          current['password_salt'] != row['password_salt'] ||
          current['password_iterations'] != row['password_iterations']) {
        return null;
      }

      if (!passwordMatches) {
        final failures = (current['failed_login_attempts'] as int? ?? 0) + 1;
        final lock = failures >= _maximumFailedLogins
            ? transactionNow.add(_loginLockDuration).toIso8601String()
            : null;
        await txn.update(
          'app_users',
          {'failed_login_attempts': failures, 'locked_until': lock},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
        return null;
      }

      final successfulUpdate = <String, Object?>{
        'failed_login_attempts': 0,
        'locked_until': null,
      };
      if (upgradedSalt != null && upgradedHash != null) {
        successfulUpdate.addAll({
          'password_salt': base64Encode(upgradedSalt),
          'password_hash': upgradedHash,
          'password_iterations': _iterations,
        });
      }
      await txn.update(
        'app_users',
        successfulUpdate,
        where: 'id = ?',
        whereArgs: [row['id']],
      );
      return current;
    });

    if (authenticatedRow == null) return null;
    return LocalUser(
      id: row['id'] as String,
      username: authenticatedRow['username'] as String,
      displayName: authenticatedRow['display_name'] as String,
      role: authenticatedRow['role'] as String,
      isActive: authenticatedRow['is_active'] == 1,
      mustChangePassword: authenticatedRow['must_change_password'] == 1,
    );
  }

  Future<List<LocalUser>> listUsers() async {
    final db = await _database.database;
    final rows = await db.query('app_users', orderBy: 'created_at ASC');
    return rows.map((row) => LocalUser(
      id: row['id'] as String,
      username: row['username'] as String,
      displayName: row['display_name'] as String,
      role: row['role'] as String,
      isActive: row['is_active'] == 1,
      mustChangePassword: row['must_change_password'] == 1,
    )).toList();
  }

  Future<void> setUserRole({
    required String actingAdministratorId,
    required String targetUserId,
    required String role,
  }) async {
    if (!{'director', 'technician', 'viewer'}.contains(role)) {
      throw ArgumentError('الدور الوظيفي غير صالح.');
    }
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireAdministrator(txn, actingAdministratorId);
      final target = await txn.query('app_users',
          where: 'id = ?', whereArgs: [targetUserId], limit: 1);
      if (target.isEmpty) throw StateError('المستخدم غير موجود.');
      if (target.first['role'] == 'director' && role != 'director') {
        final countRows = await txn.rawQuery(
          "SELECT COUNT(*) FROM app_users WHERE role = 'director' AND is_active = 1",
        );
        final count = int.tryParse(countRows.first.values.first.toString()) ?? 0;
        if (count <= 1) throw StateError('لا يمكن سحب صلاحية آخر مدير نشط.');
      }
      await txn.update('app_users', {
        'role': role,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, where: 'id = ?', whereArgs: [targetUserId]);
      await _auditAdminAction(txn, actingAdministratorId, 'change_user_role', targetUserId, {'role': role});
    });
  }

  Future<void> setUserActive({
    required String actingAdministratorId,
    required String targetUserId,
    required bool active,
  }) async {
    if (actingAdministratorId == targetUserId && !active) {
      throw StateError('لا يمكنك إيقاف حسابك أثناء تسجيل الدخول.');
    }
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireAdministrator(txn, actingAdministratorId);
      final target = await txn.query('app_users',
          where: 'id = ?', whereArgs: [targetUserId], limit: 1);
      if (target.isEmpty) throw StateError('المستخدم غير موجود.');
      if (!active && target.first['role'] == 'director') {
        final countRows = await txn.rawQuery(
          "SELECT COUNT(*) AS total FROM app_users WHERE role = 'director' AND is_active = 1",
        );
        final count = int.tryParse(countRows.first['total'].toString()) ?? 0;
        if (count <= 1) throw StateError('لا يمكن إيقاف آخر مدير نشط.');
      }
      await txn.update('app_users', {
        'is_active': active ? 1 : 0,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, where: 'id = ?', whereArgs: [targetUserId]);
      await _auditAdminAction(txn, actingAdministratorId, active ? 'activate_user' : 'deactivate_user', targetUserId, {});
    });
  }

  Future<void> resetUserPassword({
    required String actingAdministratorId,
    required String targetUserId,
    required String newPassword,
  }) async {
    if (newPassword.length < 10) throw ArgumentError('كلمة المرور يجب ألا تقل عن 10 محارف.');
    final db = await _database.database;
    await db.transaction((txn) async {
      await _requireAdministrator(txn, actingAdministratorId);
      final target = await txn.query('app_users',
          where: 'id = ?', whereArgs: [targetUserId], limit: 1);
      if (target.isEmpty) throw StateError('المستخدم غير موجود.');
      final salt = _randomBytes(_saltLength);
      await txn.update('app_users', {
        'password_salt': base64Encode(salt),
        'password_hash': base64Encode(_pbkdf2(newPassword, salt)),
        'password_iterations': _iterations,
        'must_change_password': 1,
        'failed_login_attempts': 0,
        'locked_until': null,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, where: 'id = ?', whereArgs: [targetUserId]);
      await _auditAdminAction(txn, actingAdministratorId, 'reset_user_password', targetUserId, {});
    });
  }

  Future<void> _requireAdministrator(Transaction txn, String id) async {
    final rows = await txn.query('app_users',
        columns: ['id'], where: "id = ? AND role = 'director' AND is_active = 1",
        whereArgs: [id], limit: 1);
    if (rows.isEmpty) throw StateError('هذه العملية تتطلب صلاحية المدير المحلي.');
  }

  Future<void> _auditAdminAction(
    Transaction txn,
    String actorId,
    String action,
    String targetId,
    Map<String, Object?> details,
  ) async {
    final actor = await txn.query('app_users', columns: ['username'],
        where: 'id = ?', whereArgs: [actorId], limit: 1);
    final now = DateTime.now().toUtc().toIso8601String();
    await txn.insert('audit_logs', {
      'id': _uuid.v4(),
      'user_id': actorId,
      'username': actor.first['username'],
      'action': action,
      'entity_type': 'app_users',
      'entity_id': targetId,
      'details_json': jsonEncode(details),
      'created_at': now,
    });
  }

  Future<void> changePassword({
    required String userId,
    required String currentPassword,
    required String newPassword,
  }) async {
    if (newPassword.length < 10) {
      throw ArgumentError('كلمة المرور الجديدة يجب ألا تقل عن 10 محارف.');
    }
    final db = await _database.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'app_users',
        where: 'id = ? AND is_active = 1',
        whereArgs: [userId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('الحساب غير موجود أو غير نشط.');
      final row = rows.first;
      final salt = base64Decode(row['password_salt'] as String);
      final expected = base64Decode(row['password_hash'] as String);
      final storedIterations = (row['password_iterations'] as int? ?? _legacyIterations)
          .clamp(_legacyIterations, _iterations).toInt();
      if (!_constantTimeEquals(
        expected,
        _pbkdf2(currentPassword, salt, iterations: storedIterations),
      )) {
        throw StateError('كلمة المرور الحالية غير صحيحة.');
      }
      final newSalt = _randomBytes(_saltLength);
      await txn.update(
        'app_users',
        {
          'password_salt': base64Encode(newSalt),
          'password_hash': base64Encode(_pbkdf2(newPassword, newSalt)),
          'password_iterations': _iterations,
          'must_change_password': 0,
          'failed_login_attempts': 0,
          'locked_until': null,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [userId],
      );
      await _auditAdminAction(txn, userId, 'change_password', userId, {});
    });
  }

  Future<LocalUser> _insertUser(
    Transaction txn, {
    required String username,
    required String displayName,
    required String password,
    required String role,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final salt = _randomBytes(_saltLength);
    final id = _uuid.v4();
    await txn.insert('app_users', {
      'id': id,
      'username': username,
      'display_name': displayName,
      'password_hash': base64Encode(_pbkdf2(password, salt)),
      'password_salt': base64Encode(salt),
      'password_iterations': _iterations,
      'role': role,
      'is_active': 1,
      'must_change_password': 0,
      'created_at': now,
      'updated_at': now,
    });
    await txn.insert('audit_logs', {
      'id': _uuid.v4(),
      'user_id': id,
      'username': username,
      'action': 'create_user',
      'entity_type': 'app_users',
      'entity_id': id,
      'details_json': jsonEncode({'role': role}),
      'created_at': now,
    });
    return LocalUser(id: id, username: username, displayName: displayName, role: role);
  }

  (String, String) _validate(String username, String displayName, String password) {
    final user = username.trim();
    final name = displayName.trim();
    if (!RegExp(r'^[a-zA-Z0-9_.-]{3,40}$').hasMatch(user)) {
      throw ArgumentError('اسم المستخدم يجب أن يكون 3-40 محرفاً إنجليزياً أو رقماً.');
    }
    if (name.length < 2 || name.length > 100) {
      throw ArgumentError('يرجى إدخال الاسم الكامل (2-100 محرف).');
    }
    if (password.length < 10) {
      throw ArgumentError('كلمة المرور يجب ألا تقل عن 10 محارف.');
    }
    return (user, name);
  }

  List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }

  /// PBKDF2-HMAC-SHA256 (RFC 8018), 600k iterations for new credentials.
  /// The stored per-user work factor preserves verification of legacy hashes.
  Uint8List _pbkdf2(
    String password,
    List<int> salt, {
    int iterations = _iterations,
  }) {
    final hmac = Hmac(sha256, utf8.encode(password));
    final block = Uint8List(salt.length + 4)..setRange(0, salt.length, salt);
    block[salt.length + 3] = 1;
    var u = hmac.convert(block).bytes;
    final result = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < result.length; j++) {
        result[j] ^= u[j];
      }
    }
    return result.sublist(0, _keyLength);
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
