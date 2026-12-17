import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// SQLite is the sole source of truth for the Windows application.
/// The database is stored in the per-user application support directory,
/// never beside the executable or inside the installation directory.
class LocalDatabase {
  LocalDatabase._();

  static final LocalDatabase instance = LocalDatabase._();
  Database? _database;

  Future<Database> get database async {
    final current = _database;
    if (current != null && current.isOpen) return current;
    return initialize();
  }

  Future<Database> initialize() async {
    final current = _database;
    if (current != null && current.isOpen) return current;

    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    final supportDirectory = await getApplicationSupportDirectory();
    final appDirectory = Directory(p.join(supportDirectory.path, 'asset_flow'));
    await appDirectory.create(recursive: true);
    final databasePath = p.join(appDirectory.path, 'asset_flow.sqlite');

    _database = await databaseFactory.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(
        version: 2,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
          await db.execute('PRAGMA journal_mode = WAL');
          await db.execute('PRAGMA busy_timeout = 5000');
        },
        onCreate: (db, version) async {
          await _createSchema(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          // Future schema changes must be added as ordered, transactional
          // migrations. Never drop user tables during an upgrade.
          await _migrate(db, oldVersion, newVersion);
        },
      ),
    );
    return _database!;
  }

  Future<void> _createSchema(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE users (
        id TEXT PRIMARY KEY,
        username TEXT NOT NULL COLLATE NOCASE UNIQUE,
        display_name TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        password_salt TEXT NOT NULL,
        password_iterations INTEGER NOT NULL,
        role TEXT NOT NULL CHECK(role IN ('director','technician','viewer')),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK(is_active IN (0,1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        last_login_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE employees (
        id TEXT PRIMARY KEY,
        employee_number TEXT UNIQUE,
        full_name TEXT NOT NULL,
        national_id TEXT,
        job_title TEXT,
        directorate TEXT,
        department TEXT,
        division TEXT,
        work_center TEXT,
        phone TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK(is_active IN (0,1)),
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE devices (
        id TEXT PRIMARY KEY,
        asset_number TEXT UNIQUE,
        barcode TEXT UNIQUE,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        manufacturer TEXT,
        model TEXT,
        serial_number TEXT,
        condition TEXT NOT NULL DEFAULT 'working',
        status TEXT NOT NULL DEFAULT 'available',
        location TEXT,
        department TEXT,
        assigned_employee_id TEXT REFERENCES employees(id) ON DELETE SET NULL,
        specifications_json TEXT NOT NULL DEFAULT '{}',
        accessories_json TEXT NOT NULL DEFAULT '[]',
        software_json TEXT NOT NULL DEFAULT '[]',
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE custody_documents (
        id TEXT PRIMARY KEY,
        document_number TEXT NOT NULL UNIQUE,
        employee_id TEXT NOT NULL REFERENCES employees(id),
        document_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'active',
        notes TEXT,
        created_by TEXT NOT NULL REFERENCES users(id),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE custody_document_items (
        id TEXT PRIMARY KEY,
        document_id TEXT NOT NULL REFERENCES custody_documents(id) ON DELETE CASCADE,
        device_id TEXT NOT NULL REFERENCES devices(id),
        delivered_at TEXT NOT NULL,
        returned_at TEXT,
        condition_on_delivery TEXT,
        condition_on_return TEXT,
        accessories_json TEXT NOT NULL DEFAULT '[]',
        notes TEXT,
        UNIQUE(document_id, device_id, delivered_at)
      )
    ''');

    await db.execute('''
      CREATE TABLE movements (
        id TEXT PRIMARY KEY,
        reference_number TEXT NOT NULL UNIQUE,
        device_id TEXT NOT NULL REFERENCES devices(id),
        movement_type TEXT NOT NULL,
        from_employee_id TEXT REFERENCES employees(id),
        to_employee_id TEXT REFERENCES employees(id),
        from_location TEXT,
        to_location TEXT,
        movement_date TEXT NOT NULL,
        notes TEXT,
        created_by TEXT NOT NULL REFERENCES users(id),
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE maintenance_tickets (
        id TEXT PRIMARY KEY,
        ticket_number TEXT NOT NULL UNIQUE,
        device_id TEXT NOT NULL REFERENCES devices(id),
        fault_description TEXT NOT NULL,
        priority TEXT NOT NULL DEFAULT 'normal',
        status TEXT NOT NULL DEFAULT 'open',
        reported_at TEXT NOT NULL,
        closed_at TEXT,
        resolution TEXT,
        created_by TEXT NOT NULL REFERENCES users(id),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE spare_parts (
        id TEXT PRIMARY KEY,
        part_name TEXT NOT NULL,
        part_type TEXT,
        manufacturer TEXT,
        model_compatibility TEXT,
        quantity INTEGER NOT NULL DEFAULT 0 CHECK(quantity >= 0),
        unit TEXT,
        storage_location TEXT,
        condition TEXT NOT NULL DEFAULT 'usable',
        notes TEXT,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE phone_directory (
        id TEXT PRIMARY KEY,
        employee_id TEXT REFERENCES employees(id) ON DELETE SET NULL,
        employee_name TEXT NOT NULL,
        phone_number TEXT NOT NULL,
        extension TEXT,
        department TEXT,
        notes TEXT,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE telecom_networks (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        network_type TEXT NOT NULL,
        description TEXT,
        location TEXT,
        notes TEXT,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE switches (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        asset_number TEXT,
        model TEXT,
        location TEXT,
        port_count INTEGER NOT NULL DEFAULT 0 CHECK(port_count >= 0),
        notes TEXT,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE switch_ports (
        id TEXT PRIMARY KEY,
        switch_id TEXT NOT NULL REFERENCES switches(id) ON DELETE CASCADE,
        port_number INTEGER NOT NULL CHECK(port_number > 0),
        connection_type TEXT,
        connected_device_id TEXT REFERENCES devices(id) ON DELETE SET NULL,
        vlan TEXT,
        notes TEXT,
        UNIQUE(switch_id, port_number)
      )
    ''');

    await db.execute('''
      CREATE TABLE pending_requests (
        id TEXT PRIMARY KEY,
        requester_id TEXT NOT NULL REFERENCES users(id),
        action_type TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT,
        payload_json TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK(status IN ('pending','approved','rejected')),
        review_note TEXT,
        reviewed_by TEXT REFERENCES users(id),
        reviewed_at TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE audit_logs (
        id TEXT PRIMARY KEY,
        actor_user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
        action TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT,
        details TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE attachments (
        id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        relative_path TEXT NOT NULL,
        original_name TEXT NOT NULL,
        mime_type TEXT,
        byte_size INTEGER NOT NULL CHECK(byte_size >= 0),
        sha256 TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_devices_employee ON devices(assigned_employee_id)',
    );
    await db.execute(
      'CREATE INDEX idx_devices_status ON devices(status, condition)',
    );
    await db.execute(
      'CREATE INDEX idx_custody_employee ON custody_documents(employee_id, status)',
    );
    await db.execute(
      'CREATE INDEX idx_custody_items_device ON custody_document_items(device_id, returned_at)',
    );
    await db.execute(
      'CREATE INDEX idx_movements_device_date ON movements(device_id, movement_date)',
    );
    await db.execute(
      'CREATE INDEX idx_maintenance_status ON maintenance_tickets(status, priority)',
    );
    await db.execute(
      'CREATE INDEX idx_requests_status_date ON pending_requests(status, created_at)',
    );
    await db.execute(
      'CREATE INDEX idx_audit_created_at ON audit_logs(created_at)',
    );

    await db.insert('app_settings', {
      'key': 'database_schema_version',
      'value': '2',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });

    // The current schema must also be complete on a brand-new installation.
    await db.execute('''
      CREATE TABLE local_records (
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY(entity_type, entity_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_local_records_type_updated ON local_records(entity_type, updated_at)',
    );
    await db.execute('''
      CREATE TABLE local_pending_operations (
        id TEXT PRIMARY KEY,
        requester_id TEXT NOT NULL REFERENCES users(id),
        action_type TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK(status IN ('pending','approved','rejected')),
        review_note TEXT,
        reviewed_by TEXT REFERENCES users(id),
        reviewed_at TEXT,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_local_pending_status_date ON local_pending_operations(status, created_at)',
    );
  }

  Future<void> _migrate(
    DatabaseExecutor db,
    int oldVersion,
    int newVersion,
  ) async {
    // Ordered, non-destructive migrations. Existing user data is never dropped.
    if (oldVersion < 1 || newVersion > 2) {
      throw StateError(
        'لا يوجد مسار ترحيل آمن لقاعدة البيانات من الإصدار '
        '$oldVersion إلى $newVersion.',
      );
    }
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE local_records (
          entity_type TEXT NOT NULL,
          entity_id TEXT NOT NULL,
          payload_json TEXT NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          PRIMARY KEY(entity_type, entity_id)
        )
      ''');
      await db.execute(
        'CREATE INDEX idx_local_records_type_updated ON local_records(entity_type, updated_at)',
      );
      await db.execute('''
        CREATE TABLE local_pending_operations (
          id TEXT PRIMARY KEY,
          requester_id TEXT NOT NULL REFERENCES users(id),
          action_type TEXT NOT NULL,
          entity_type TEXT NOT NULL,
          entity_id TEXT NOT NULL,
          payload_json TEXT NOT NULL,
          status TEXT NOT NULL DEFAULT 'pending'
            CHECK(status IN ('pending','approved','rejected')),
          review_note TEXT,
          reviewed_by TEXT REFERENCES users(id),
          reviewed_at TEXT,
          created_at TEXT NOT NULL
        )
      ''');
      await db.execute(
        'CREATE INDEX idx_local_pending_status_date ON local_pending_operations(status, created_at)',
      );
      await db.update(
        'app_settings',
        {
          'value': '2',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: "key = 'database_schema_version'",
      );
    }
  }

  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action,
  ) async {
    final db = await database;
    return db.transaction(action);
  }

  Future<void> close() async {
    final current = _database;
    _database = null;
    if (current != null && current.isOpen) {
      await current.close();
    }
  }
}
