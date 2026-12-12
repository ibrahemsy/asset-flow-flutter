import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class LocalUser {
  final String uid;
  final String email;
  final String displayName;
  const LocalUser({required this.uid, required this.email, required this.displayName});
}

class LocalDatabase {
  LocalDatabase._();
  static final LocalDatabase instance = LocalDatabase._();

  Database? _db;
  Database get db => _db!;

  static const Map<String, String> _tables = {
    'devices': 'devices',
    'custodyCards': 'custody_cards',
    'movements': 'movements',
    'maintenanceTickets': 'maintenance_tickets',
    'auditLogs': 'audit_logs',
    'phoneDirectory': 'phone_directory',
    'telecomNetworks': 'telecom_networks',
    'pendingRequests': 'pending_requests',
  };

  Future<void> initialize() async {
    if (_db != null) return;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await getApplicationSupportDirectory();
    final folder = await Directory(p.join(directory.path, 'AssetFlow')).create(recursive: true);
    _db = await databaseFactory.openDatabase(
      p.join(folder.path, 'asset_flow.sqlite3'),
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (database, version) async {
          await database.execute('PRAGMA foreign_keys = ON');
          await database.execute('PRAGMA journal_mode = WAL');
          await database.execute('''
            CREATE TABLE local_users (
              id TEXT PRIMARY KEY,
              email TEXT NOT NULL UNIQUE COLLATE NOCASE,
              display_name TEXT NOT NULL,
              password_hash TEXT NOT NULL,
              password_salt TEXT NOT NULL,
              role TEXT NOT NULL CHECK(role IN ('director','technician')),
              created_at TEXT NOT NULL,
              failed_attempts INTEGER NOT NULL DEFAULT 0,
              locked_until TEXT
            )
          ''');
          await database.execute('''
            CREATE TABLE app_settings (
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL
            )
          ''');
          for (final table in _tables.values) {
            await database.execute('''
              CREATE TABLE $table (
                id TEXT PRIMARY KEY,
                payload TEXT NOT NULL,
                updated_at TEXT NOT NULL
              )
            ''');
          }
          await database.execute('CREATE INDEX idx_audit_updated ON audit_logs(updated_at)');
          await database.execute('CREATE INDEX idx_requests_updated ON pending_requests(updated_at)');
        },
      ),
    );
  }

  String _randomHex(int bytes) {
    final random = Random.secure();
    return List<int>.generate(bytes, (_) => random.nextInt(256))
        .map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  }

  Uint8List _pbkdf2(String password, List<int> salt, {int rounds = 120000}) {
    final key = utf8.encode(password);
    final hmac = Hmac(sha256, key);
    final block = Uint8List(salt.length + 4)..setRange(0, salt.length, salt);
    block[block.length - 1] = 1;
    var u = hmac.convert(block).bytes;
    final result = Uint8List.fromList(u);
    for (var i = 1; i < rounds; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < result.length; j++) {
        result[j] ^= u[j];
      }
    }
    return result;
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  Future<bool> hasAdministrator() async {
    final rows = await db.rawQuery("SELECT COUNT(*) AS total FROM local_users WHERE role = 'director'");
    return (rows.first['total'] as int? ?? 0) > 0;
  }

  Future<void> createFirstAdministrator({
    required String email,
    required String displayName,
    required String password,
  }) async {
    final normalizedEmail = email.trim().toLowerCase();
    final normalizedName = displayName.trim();
    if (!RegExp(r'^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$').hasMatch(normalizedEmail)) {
      throw ArgumentError('يرجى إدخال بريد إلكتروني صحيح');
    }
    if (normalizedName.length < 2 || normalizedName.length > 100) {
      throw ArgumentError('الاسم يجب أن يكون بين حرفين و100 حرف');
    }
    if (password.length < 12 || password.length > 256 ||
        !password.contains(RegExp(r'[A-Za-z]')) ||
        !password.contains(RegExp(r'[0-9]'))) {
      throw ArgumentError('كلمة المرور يجب ألا تقل عن 12 محرفاً وأن تحتوي أحرفاً وأرقاماً');
    }
    final exists = await hasAdministrator();
    if (exists) throw StateError('تم إنشاء المدير الأول مسبقاً');
    final salt = _randomHex(16);
    final hash = _pbkdf2(password, _hexBytes(salt));
    await db.insert('local_users', {
      'id': _randomHex(16),
      'email': normalizedEmail,
      'display_name': normalizedName,
      'password_hash': base64Encode(hash),
      'password_salt': salt,
      'role': 'director',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  List<int> _hexBytes(String value) {
    return List<int>.generate(value.length ~/ 2, (i) =>
        int.parse(value.substring(i * 2, i * 2 + 2), radix: 16));
  }

  Future<LocalUser> login(String email, String password) async {
    final rows = await db.query('local_users',
        where: 'email = ?', whereArgs: [email.trim().toLowerCase()], limit: 1);
    if (rows.isEmpty) throw StateError('بيانات الدخول غير صحيحة');
    final row = rows.first;
    final lockedUntil = row['locked_until'] as String?;
    if (lockedUntil != null && DateTime.tryParse(lockedUntil)?.isAfter(DateTime.now().toUtc()) == true) {
      throw StateError('الحساب مقفل مؤقتاً بسبب محاولات الدخول الفاشلة');
    }
    final salt = _hexBytes(row['password_salt'] as String);
    final expected = base64Decode(row['password_hash'] as String);
    final actual = _pbkdf2(password, salt);
    if (!_constantTimeEquals(expected, actual)) {
      final attempts = (row['failed_attempts'] as int) + 1;
      final lock = attempts >= 5
          ? DateTime.now().toUtc().add(const Duration(minutes: 15)).toIso8601String()
          : null;
      await db.update('local_users', {
        'failed_attempts': attempts >= 5 ? 0 : attempts,
        'locked_until': lock,
      }, where: 'id = ?', whereArgs: [row['id']]);
      throw StateError('بيانات الدخول غير صحيحة');
    }
    await db.update('local_users', {'failed_attempts': 0, 'locked_until': null},
        where: 'id = ?', whereArgs: [row['id']]);
    return LocalUser(uid: row['id'] as String, email: row['email'] as String,
        displayName: row['display_name'] as String);
  }

  Future<List<Map<String, dynamic>>> all(String logicalName) async {
    final table = _tables[logicalName];
    if (table == null) throw ArgumentError('جدول غير معروف');
    final rows = await db.query(table, orderBy: 'updated_at DESC');
    return rows.map((row) => Map<String, dynamic>.from(jsonDecode(row['payload'] as String) as Map)).toList();
  }

  Future<void> put(String logicalName, String id, Map<String, dynamic> payload) async {
    final table = _tables[logicalName];
    if (table == null || id.trim().isEmpty) throw ArgumentError('بيانات السجل غير صالحة');
    await db.insert(table, {
      'id': id,
      'payload': jsonEncode(payload),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> remove(String logicalName, String id) async {
    final table = _tables[logicalName];
    if (table == null) throw ArgumentError('جدول غير معروف');
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setSetting(String key, String value) async {
    await db.insert('app_settings', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<String?> getSetting(String key) async {
    final rows = await db.query('app_settings', columns: ['value'],
        where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }
}
