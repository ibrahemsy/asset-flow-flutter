import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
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
  LocalAuthService({
    LocalDatabase? database,
    int passwordIterations = _defaultIterations,
  })  : _database = database ?? LocalDatabase.instance,
        _passwordIterations = passwordIterations {
    if (passwordIterations < _legacyIterations ||
        passwordIterations > _defaultIterations) {
      throw ArgumentError.value(
        passwordIterations,
        'passwordIterations',
        'يجب أن يكون عامل اشتقاق كلمة المرور بين 120000 و600000 دورة.',
      );
    }
  }

  final LocalDatabase _database;
  final int _passwordIterations;
  static const int _defaultIterations = 600000;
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
    String? backupPassword,
  }) async {
    final normalized = _validate(username, displayName, password);
    if (backupPassword != null) _validateBackupPassword(backupPassword, password);
    return _database.transaction((txn) async {
      final countRows = await txn.rawQuery('SELECT COUNT(*) FROM app_users');
      final count = int.tryParse(countRows.first.values.first.toString()) ?? 0;
      if (count != 0) {
        throw StateError('تم إنشاء المدير الأول مسبقاً.');
      }
      final user = await _insertUser(
        txn,
        username: normalized.$1,
        displayName: normalized.$2,
        password: password,
        role: 'director',
      );
      if (backupPassword != null) {
        final salt = _randomBytes(_saltLength);
        await txn.insert('local_password_recovery', {
          'id': _uuid.v4(),
          'user_id': user.id,
          'password_hash': base64Encode(_pbkdf2(backupPassword, salt)),
          'password_salt': base64Encode(salt),
          'password_passwordIterations': _passwordIterations,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });
      }
      return user;
    });
  }

  Future<bool> hasBackupPassword(String userId) async {
    final db = await _database.database;
    final rows = await db.query('local_password_recovery',
        columns: ['id'], where: 'user_id = ?', whereArgs: [userId], limit: 1);
    return rows.isNotEmpty;
  }

  Future<void> setBackupPassword({
    required String userId,
    required String currentPassword,
    required String backupPassword,
  }) async {
    _validateBackupPassword(backupPassword, currentPassword);
    final db = await _database.database;
    await db.transaction((txn) async {
      final rows = await txn.query('app_users',
          where: "id = ? AND role = 'director' AND is_active = 1",
          whereArgs: [userId], limit: 1);
      if (rows.isEmpty) throw StateError('هذه العملية تتطلب حساب المدير المحلي النشط.');
      final user = rows.first;
      final saltCurrent = base64Decode(user['password_salt'] as String);
      final iterationsCurrent = (user['password_passwordIterations'] as int? ?? _legacyIterations)
          .clamp(_legacyIterations, _passwordIterations).toInt();
      if (!_constantTimeEquals(
        base64Decode(user['password_hash'] as String),
        _pbkdf2(currentPassword, saltCurrent, iterations: iterationsCurrent),
      )) {
        throw StateError('كلمة المرور الحالية غير صحيحة.');
      }
      final salt = _randomBytes(_saltLength);
      await txn.insert('local_password_recovery', {
        'id': _uuid.v4(),
        'user_id': userId,
        'password_hash': base64Encode(_pbkdf2(backupPassword, salt)),
        'password_salt': base64Encode(salt),
        'password_passwordIterations': _passwordIterations,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await _auditAdminAction(txn, userId, 'set_backup_password', userId, {});
    });
  }

  Future<LocalUser> recoverAdministratorPassword({
    required String username,
    required String backupPassword,
    required String newPassword,
  }) async {
    if (newPassword.length < 10) {
      throw ArgumentError('كلمة المرور الجديدة يجب ألا تقل عن 10 محارف.');
    }
    if (backupPassword.isEmpty) throw ArgumentError('أدخل كلمة المرور الاحتياطية.');
    if (backupPassword == newPassword) {
      throw ArgumentError('يجب ألا تكون كلمة المرور الجديدة مطابقة لكلمة المرور الاحتياطية.');
    }
    final db = await _database.database;
    final outcome = await db.transaction<LocalUser?>((txn) async {
      final candidates = await txn.query('app_users',
          where: "username = ? COLLATE NOCASE AND role = 'director' AND is_active = 1",
          whereArgs: [username.trim()], limit: 1);
      if (candidates.isEmpty) return null;
      final user = candidates.first;
      final now = DateTime.now().toUtc();
      final lock = DateTime.tryParse(user['locked_until']?.toString() ?? '');
      final isLocked = lock != null && lock.isAfter(now);

      // Recovery shares the account lockout with sign-in. Reject before
      // running PBKDF2 so a valid backup credential cannot bypass an active
      // lock and invalid guesses cannot be tried without limit during it.
      if (isLocked) return null;

      final recoveryRows = await txn.query('local_password_recovery',
          where: 'user_id = ?', whereArgs: [user['id']], limit: 1);
      if (recoveryRows.isEmpty) return null;
      final recovery = recoveryRows.first;
      final iterations = (recovery['password_passwordIterations'] as int? ?? _legacyIterations)
          .clamp(_legacyIterations, _passwordIterations).toInt();
      final valid = _constantTimeEquals(
        base64Decode(recovery['password_hash'] as String),
        _pbkdf2(backupPassword, base64Decode(recovery['password_salt'] as String),
            iterations: iterations),
      );
      if (!valid) {
        if (isLocked) return null;
        final failures = (user['failed_login_attempts'] as int? ?? 0) + 1;
        final lockedUntil = failures >= _maximumFailedLogins
            ? now.add(_loginLockDuration).toIso8601String()
            : null;
        await txn.update('app_users', {
          'failed_login_attempts': failures,
          'locked_until': lockedUntil,
        }, where: 'id = ?', whereArgs: [user['id']]);
        return null;
      }

      final salt = _randomBytes(_saltLength);
      await txn.update('app_users', {
        'password_salt': base64Encode(salt),
        'password_hash': base64Encode(_pbkdf2(newPassword, salt)),
        'password_passwordIterations': _passwordIterations,
        'must_change_password': 0,
        'failed_login_attempts': 0,
        'locked_until': null,
        'updated_at': now.toIso8601String(),
      }, where: 'id = ?', whereArgs: [user['id']]);
      await _auditAdminAction(txn, user['id'] as String,
          'recover_administrator_password', user['id'] as String, {});
      return LocalUser(
        id: user['id'] as String,
        username: user['username'] as String,
        displayName: user['display_name'] as String,
        role: user['role'] as String,
        isActive: true,
      );
    });
    if (outcome == null) throw StateError('بيانات الاستعادة غير صحيحة أو أن الحساب مقفل مؤقتاً.');
    return outcome;
  }

  void _validateBackupPassword(String backupPassword, String loginPassword) {
    if (backupPassword.length < 12) {
      throw ArgumentError('كلمة المرور الاحتياطية يجب ألا تقل عن 12 محرفاً.');
    }
    if (backupPassword == loginPassword) {
      throw ArgumentError('يجب أن تختلف كلمة المرور الاحتياطية عن كلمة مرور الدخول.');
    }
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
    final storedIterations = (row['password_passwordIterations'] as int? ?? _legacyIterations)
        .clamp(_legacyIterations, _passwordIterations).toInt();
    final passwordMatches = _constantTimeEquals(
      expected,
      _pbkdf2(password, salt, iterations: storedIterations),
    );
    final upgradedSalt = passwordMatches && storedIterations < _passwordIterations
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
          'password_passwordIterations',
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
          current['password_passwordIterations'] != row['password_passwordIterations']) {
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
          'password_passwordIterations': _passwordIterations,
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

  Future<List<LocalUser>> listUsers({
    required String actingAdministratorId,
  }) async {
    final db = await _database.database;
    return db.transaction((txn) async {
      await _requireAdministrator(txn, actingAdministratorId);
      final rows = await txn.query('app_users', orderBy: 'created_at ASC');
      return rows.map((row) => LocalUser(
        id: row['id'] as String,
        username: row['username'] as String,
        displayName: row['display_name'] as String,
        role: row['role'] as String,
        isActive: row['is_active'] == 1,
        mustChangePassword: row['must_change_password'] == 1,
      )).toList();
    });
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
        'password_passwordIterations': _passwordIterations,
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
      final storedIterations = (row['password_passwordIterations'] as int? ?? _legacyIterations)
          .clamp(_legacyIterations, _passwordIterations).toInt();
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
          'password_passwordIterations': _passwordIterations,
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
      'password_passwordIterations': _passwordIterations,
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
    int? iterations,
  }) {
    final rounds = iterations ?? _passwordIterations;
    final hmac = Hmac(sha256, utf8.encode(password));
    final block = Uint8List(salt.length + 4)..setRange(0, salt.length, salt);
    block[salt.length + 3] = 1;
    var u = hmac.convert(block).bytes;
    final result = Uint8List.fromList(u);
    for (var i = 1; i < rounds; i++) {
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
