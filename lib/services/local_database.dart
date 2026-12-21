import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'local_database_platform_stub.dart'
    if (dart.library.io) 'local_database_platform_io.dart'
    if (dart.library.js_interop) 'local_database_platform_web.dart' as platform;

import 'local_database_encryption_coordinator_stub.dart'
    if (dart.library.io) 'local_database_encryption_coordinator.dart'
    if (dart.library.js_interop) 'local_database_encryption_coordinator_web.dart';
import 'local_database_key_store.dart';

/// Encrypted local SQLite database. Native platforms use SQLite3MC
/// filesystem encryption; Web uses SQLite3MC's encrypted IndexedDB VFS.
/// No hosted database service is required at runtime.
class LocalDatabase {
  static const int _schemaVersion = 23;
  LocalDatabase._()
      : _databasePathOverride = null,
        _encryptionEnabled = platform.isEncryptionSupported,
        _keyStore = LocalDatabaseKeyStore(),
        _initializeFactoryOverride = null;

  LocalDatabase.forTesting(
    String databasePath, {
    bool enableEncryption = false,
    LocalDatabaseKeyStore? keyStore,
    Future<void> Function()? initializeFactory,
  })  : _databasePathOverride = databasePath,
        _encryptionEnabled = enableEncryption,
        _keyStore = keyStore ?? LocalDatabaseKeyStore(),
        _initializeFactoryOverride = initializeFactory;

  final String? _databasePathOverride;
  final bool _encryptionEnabled;
  final LocalDatabaseKeyStore _keyStore;
  final Future<void> Function()? _initializeFactoryOverride;

  bool get encryptionEnabled => _encryptionEnabled;

  Future<String?> readEncryptionKey() => _keyStore.readActiveKey();

  Future<void> stageRestoredEncryptionKey(String key) =>
      _keyStore.stageRestoredKey(key);

  Future<void> promoteRestoredEncryptionKey() =>
      _keyStore.promotePendingKey();

  Future<void> clearEncryptionKeys() => _keyStore.clearAllKeys();
  static final LocalDatabase instance = LocalDatabase._();
  Database? _database;
  Future<Database>? _opening;

  Future<Database> get database async {
    if (_database != null) return _database!;
    _opening ??= _open();
    try {
      _database = await _opening!;
      return _database!;
    } finally {
      _opening = null;
    }
  }

  Future<Database> _open() async {
    final initializeFactory =
        _initializeFactoryOverride ?? platform.initializeDatabaseFactory;
    await initializeFactory();

    final filePath = _databasePathOverride ?? await platform.defaultDatabasePath();
    await platform.ensureDatabaseDirectory(filePath);

    Future<void> configure(Database db) async {
      await db.execute('PRAGMA foreign_keys = ON');
      // The encrypted IndexedDB VFS is not a conventional filesystem and
      // does not support the native WAL journaling mode.
      if (!platform.isWebPlatform) {
        await db.execute('PRAGMA journal_mode = WAL');
      }
      await db.execute('PRAGMA busy_timeout = 5000');
    }

    if (_encryptionEnabled) {
      if (!platform.isEncryptionSupported) {
        throw UnsupportedError('Encrypted SQLite is not supported on this platform.');
      }
      final coordinator = LocalDatabaseEncryptionCoordinator(
        databaseFactory: databaseFactory,
        keyStore: _keyStore,
        onConfigure: configure,
        onCreate: _createSchema,
        onUpgrade: _upgradeSchema,
        schemaVersion: _schemaVersion,
      );
      return coordinator.open(filePath);
    }

    return databaseFactory.openDatabase(
      filePath,
      options: OpenDatabaseOptions(
        version: _schemaVersion,
        onConfigure: configure,
        onCreate: _createSchema,
        onUpgrade: _upgradeSchema,
      ),
    );
  }

  Future<void> _createSchema(Database db, int version) async {
    await db.execute('''
      CREATE TABLE app_users (
        id TEXT PRIMARY KEY,
        username TEXT NOT NULL COLLATE NOCASE UNIQUE,
        display_name TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        password_salt TEXT NOT NULL,
        password_iterations INTEGER NOT NULL DEFAULT 600000 CHECK (password_iterations >= 120000),
        role TEXT NOT NULL CHECK (role IN ('director','technician','viewer')),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0,1)),
        must_change_password INTEGER NOT NULL DEFAULT 1 CHECK (must_change_password IN (0,1)),
        failed_login_attempts INTEGER NOT NULL DEFAULT 0 CHECK (failed_login_attempts >= 0),
        locked_until TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE local_password_recovery (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL UNIQUE,
        password_hash TEXT NOT NULL,
        password_salt TEXT NOT NULL,
        password_iterations INTEGER NOT NULL DEFAULT 600000 CHECK (password_iterations >= 120000),
        updated_at TEXT NOT NULL,
        FOREIGN KEY(user_id) REFERENCES app_users(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE devices (
        id TEXT PRIMARY KEY,
        asset_number TEXT,
        barcode TEXT,
        serial_number TEXT,
        name TEXT NOT NULL,
        category TEXT,
        status TEXT,
        location TEXT,
        assigned_employee TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute("CREATE UNIQUE INDEX devices_asset_number_unique ON devices(asset_number) WHERE asset_number IS NOT NULL AND trim(asset_number) <> ''");
    await db.execute("CREATE UNIQUE INDEX devices_barcode_unique ON devices(barcode) WHERE barcode IS NOT NULL AND trim(barcode) <> ''");

    await db.execute('''
      CREATE TABLE custody_cards (
        id TEXT PRIMARY KEY,
        card_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        employee_name TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'active',
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE movements (
        id TEXT PRIMARY KEY,
        reference_number TEXT,
        type TEXT NOT NULL,
        device_id TEXT,
        date TEXT NOT NULL,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE maintenance_tickets (
        id TEXT PRIMARY KEY,
        ticket_number TEXT,
        device_id TEXT,
        status TEXT NOT NULL,
        report_date TEXT NOT NULL,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE phone_directory (
        id TEXT PRIMARY KEY,
        phone_number TEXT NOT NULL,
        employee_name TEXT NOT NULL,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE employees (
        id TEXT PRIMARY KEY,
        employee_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        full_name TEXT NOT NULL,
        department TEXT,
        department_id TEXT REFERENCES departments(id) ON DELETE RESTRICT,
        job_title TEXT,
        phone TEXT,
        email TEXT,
        status TEXT NOT NULL DEFAULT 'active',
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX employees_name_idx ON employees(full_name COLLATE NOCASE)');
    await _createDepartmentTables(db);

    await db.execute('''
      CREATE TABLE telecom_networks (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE network_switches (
        id TEXT PRIMARY KEY,
        switch_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL,
        ports_count INTEGER NOT NULL CHECK (ports_count > 0),
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE network_switch_ports (
        id TEXT PRIMARY KEY,
        switch_id TEXT NOT NULL,
        port_number INTEGER,
        device_id TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        FOREIGN KEY(switch_id) REFERENCES network_switches(id) ON DELETE CASCADE,
        FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE SET NULL,
        UNIQUE(switch_id, port_number),
        UNIQUE(device_id)
      )
    ''');

    await _createNetworkCablingSchema(db);
    await _createPatchPanelRouteSchema(db);
    await _createNetworkRouteSegmentHistorySchema(db);

    await db.execute('''
      CREATE TABLE pending_requests (
        id TEXT PRIMARY KEY,
        request_type TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT,
        requested_by TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK (status IN ('pending','approved','rejected')),
        reviewed_by TEXT,
        reviewed_at TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE audit_logs (
        id TEXT PRIMARY KEY,
        user_id TEXT,
        username TEXT NOT NULL,
        action TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT,
        details_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        FOREIGN KEY(user_id) REFERENCES app_users(id) ON DELETE SET NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE attachments (
        id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        original_name TEXT NOT NULL,
        relative_path TEXT NOT NULL UNIQUE,
        mime_type TEXT,
        size_bytes INTEGER NOT NULL CHECK (size_bytes >= 0),
        sha256 TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX attachments_entity_idx ON attachments(entity_type, entity_id)');
    await _createAttachmentDeletionOutboxSchema(db);
    await _createCustodyOperationOutboxSchema(db);
    await db.execute('CREATE INDEX movements_device_date_idx ON movements(device_id, date)');
    await db.execute('CREATE INDEX maintenance_device_idx ON maintenance_tickets(device_id)');
    await db.execute('CREATE INDEX ports_switch_idx ON network_switch_ports(switch_id)');
    await db.execute('CREATE INDEX pending_status_date_idx ON pending_requests(status, created_at)');
    await db.execute('CREATE INDEX audit_created_at_idx ON audit_logs(created_at)');
    await _createCustodySchema(db);
    await _createInventorySchema(db);
    await _createSerialTrackingSchema(db);
    await _createFlexibleCatalogSchema(db);
    await _createAccessorySchema(db);
    await _createDeviceComponentTables(db);
    await _upgradeEmployeeReferences(db);
    await _upgradeMovementEmployeeReferences(db);
    await _upgradeStockSerialEmployeeReferences(db);
    await db.execute('PRAGMA user_version = $_schemaVersion');
  }

  /// Structured offline cabling, outlets, room locations, and immutable link history.
  /// Endpoints are polymorphic so a cable can terminate at a device, outlet jack,
  /// or a physical switch port without duplicating device inventories.
  Future<void> _createAttachmentDeletionOutboxSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS attachment_deletion_outbox (
        id TEXT PRIMARY KEY,
        attachment_id TEXT NOT NULL UNIQUE,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        original_name TEXT NOT NULL,
        sha256 TEXT NOT NULL,
        deleted_at TEXT NOT NULL,
        actor_id TEXT,
        actor_username TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
        last_error TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS attachment_deletion_outbox_date_idx '
      'ON attachment_deletion_outbox(deleted_at)',
    );
  }

  Future<void> _createCustodyOperationOutboxSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS custody_operation_outbox (
        operation_id TEXT PRIMARY KEY,
        document_id TEXT NOT NULL,
        document_number TEXT NOT NULL,
        document_type TEXT NOT NULL CHECK (document_type IN ('handover','return','transfer','replacement')),
        request_json TEXT NOT NULL,
        actor_id TEXT NOT NULL,
        actor_username TEXT NOT NULL,
        created_at TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
        last_error TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS custody_operation_outbox_created_idx '
      'ON custody_operation_outbox(created_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS custody_operation_outbox_document_idx '
      'ON custody_operation_outbox(document_id)',
    );
  }

  Future<void> _createNetworkCablingSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_buildings (
        id TEXT PRIMARY KEY,
        building_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL,
        address TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_floors (
        id TEXT PRIMARY KEY,
        building_id TEXT NOT NULL,
        floor_number TEXT NOT NULL,
        name TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(building_id) REFERENCES network_buildings(id) ON DELETE RESTRICT,
        UNIQUE(building_id, floor_number)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_rooms (
        id TEXT PRIMARY KEY,
        floor_id TEXT NOT NULL,
        room_number TEXT NOT NULL COLLATE NOCASE,
        name TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(floor_id) REFERENCES network_floors(id) ON DELETE RESTRICT,
        UNIQUE(floor_id, room_number)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_outlets (
        id TEXT PRIMARY KEY,
        room_id TEXT NOT NULL,
        outlet_number TEXT NOT NULL COLLATE NOCASE,
        label TEXT,
        status TEXT NOT NULL DEFAULT 'active'
          CHECK(status IN ('active','spare','faulty','disabled')),
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(room_id) REFERENCES network_rooms(id) ON DELETE RESTRICT,
        UNIQUE(room_id, outlet_number)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_outlet_jacks (
        id TEXT PRIMARY KEY,
        outlet_id TEXT NOT NULL,
        jack_number INTEGER NOT NULL CHECK(jack_number > 0),
        usage_type TEXT NOT NULL DEFAULT 'lan',
        network_name TEXT,
        vlan_id TEXT,
        switch_id TEXT,
        switch_port_number INTEGER,
        status TEXT NOT NULL DEFAULT 'active'
          CHECK(status IN ('active','spare','faulty','disabled')),
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(outlet_id) REFERENCES network_outlets(id) ON DELETE RESTRICT,
        FOREIGN KEY(switch_id) REFERENCES network_switches(id) ON DELETE SET NULL,
        UNIQUE(outlet_id, jack_number)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_cables (
        id TEXT PRIMARY KEY,
        cable_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        connection_type TEXT NOT NULL CHECK(connection_type IN (
          'computer_to_outlet','outlet_to_switch','switch_to_switch',
          'switch_to_hub','hub_to_switch','hub_to_hub','device_to_device','other'
        )),
        endpoint_a_type TEXT NOT NULL CHECK(endpoint_a_type IN ('device','outlet_jack','outlet_back','switch_port')),
        endpoint_a_id TEXT NOT NULL,
        endpoint_a_port TEXT,
        endpoint_b_type TEXT NOT NULL CHECK(endpoint_b_type IN ('device','outlet_jack','outlet_back','switch_port')),
        endpoint_b_id TEXT NOT NULL,
        endpoint_b_port TEXT,
        cable_type TEXT NOT NULL DEFAULT 'Cat6',
        length_m REAL NOT NULL CHECK(length_m > 0),
        length_kind TEXT NOT NULL DEFAULT 'estimated'
          CHECK(length_kind IN ('actual','estimated')),
        usage_type TEXT NOT NULL DEFAULT 'lan',
        status TEXT NOT NULL DEFAULT 'installed'
          CHECK(status IN ('installed','spare','faulty','disconnected','removed')),
        stock_item_id TEXT,
        stock_warehouse_id TEXT,
        stock_movement_number TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(stock_item_id) REFERENCES stock_items(id) ON DELETE RESTRICT,
        FOREIGN KEY(stock_warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT,
        CHECK(NOT(endpoint_a_type = endpoint_b_type AND endpoint_a_id = endpoint_b_id
          AND COALESCE(endpoint_a_port,'') = COALESCE(endpoint_b_port,'')))
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_cable_history (
        id TEXT PRIMARY KEY,
        cable_id TEXT NOT NULL,
        action TEXT NOT NULL,
        old_data_json TEXT NOT NULL DEFAULT '{}',
        new_data_json TEXT NOT NULL DEFAULT '{}',
        reason TEXT,
        actor_id TEXT,
        actor_username TEXT NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY(cable_id) REFERENCES network_cables(id) ON DELETE RESTRICT,
        FOREIGN KEY(actor_id) REFERENCES app_users(id) ON DELETE SET NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS network_floors_building_idx ON network_floors(building_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_rooms_floor_idx ON network_rooms(floor_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_outlets_room_idx ON network_outlets(room_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_jacks_outlet_idx ON network_outlet_jacks(outlet_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_jacks_switch_idx ON network_outlet_jacks(switch_id, switch_port_number)');
    await db.execute('CREATE UNIQUE INDEX IF NOT EXISTS network_jacks_switch_port_unique ON network_outlet_jacks(switch_id, switch_port_number) WHERE switch_id IS NOT NULL AND switch_port_number IS NOT NULL');
    await db.execute('CREATE INDEX IF NOT EXISTS network_cables_endpoint_a_idx ON network_cables(endpoint_a_type, endpoint_a_id, endpoint_a_port)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_cables_endpoint_b_idx ON network_cables(endpoint_b_type, endpoint_b_id, endpoint_b_port)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_cables_status_idx ON network_cables(status, usage_type)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_cable_history_cable_date_idx ON network_cable_history(cable_id, created_at)');

    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS network_cable_no_double_connection_insert
      BEFORE INSERT ON network_cables
      WHEN NEW.status IN ('installed','faulty') AND EXISTS (
        SELECT 1 FROM network_cables c WHERE c.status IN ('installed','faulty') AND (
          (c.endpoint_a_type=NEW.endpoint_a_type AND c.endpoint_a_id=NEW.endpoint_a_id AND COALESCE(c.endpoint_a_port,'')=COALESCE(NEW.endpoint_a_port,''))
          OR (c.endpoint_b_type=NEW.endpoint_a_type AND c.endpoint_b_id=NEW.endpoint_a_id AND COALESCE(c.endpoint_b_port,'')=COALESCE(NEW.endpoint_a_port,''))
          OR (c.endpoint_a_type=NEW.endpoint_b_type AND c.endpoint_a_id=NEW.endpoint_b_id AND COALESCE(c.endpoint_a_port,'')=COALESCE(NEW.endpoint_b_port,''))
          OR (c.endpoint_b_type=NEW.endpoint_b_type AND c.endpoint_b_id=NEW.endpoint_b_id AND COALESCE(c.endpoint_b_port,'')=COALESCE(NEW.endpoint_b_port,''))
        )
      )
      BEGIN SELECT RAISE(ABORT, 'network endpoint already connected'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS network_cable_no_double_connection_update
      BEFORE UPDATE OF status, endpoint_a_type, endpoint_a_id, endpoint_a_port,
        endpoint_b_type, endpoint_b_id, endpoint_b_port ON network_cables
      WHEN NEW.status IN ('installed','faulty') AND EXISTS (
        SELECT 1 FROM network_cables c WHERE c.id <> NEW.id AND c.status IN ('installed','faulty') AND (
          (c.endpoint_a_type=NEW.endpoint_a_type AND c.endpoint_a_id=NEW.endpoint_a_id AND COALESCE(c.endpoint_a_port,'')=COALESCE(NEW.endpoint_a_port,''))
          OR (c.endpoint_b_type=NEW.endpoint_a_type AND c.endpoint_b_id=NEW.endpoint_a_id AND COALESCE(c.endpoint_b_port,'')=COALESCE(NEW.endpoint_a_port,''))
          OR (c.endpoint_a_type=NEW.endpoint_b_type AND c.endpoint_a_id=NEW.endpoint_b_id AND COALESCE(c.endpoint_a_port,'')=COALESCE(NEW.endpoint_b_port,''))
          OR (c.endpoint_b_type=NEW.endpoint_b_type AND c.endpoint_b_id=NEW.endpoint_b_id AND COALESCE(c.endpoint_b_port,'')=COALESCE(NEW.endpoint_b_port,''))
        )
      )
      BEGIN SELECT RAISE(ABORT, 'network endpoint already connected'); END
    ''');
  }

  Future<void> _createPatchPanelRouteSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_racks (
        id TEXT PRIMARY KEY, rack_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL, building_id TEXT, room_id TEXT,
        rack_units INTEGER NOT NULL DEFAULT 42 CHECK(rack_units > 0),
        data_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        FOREIGN KEY(building_id) REFERENCES network_buildings(id) ON DELETE RESTRICT,
        FOREIGN KEY(room_id) REFERENCES network_rooms(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_patch_panels (
        id TEXT PRIMARY KEY, panel_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL, rack_id TEXT, rack_unit INTEGER,
        ports_count INTEGER NOT NULL CHECK(ports_count > 0),
        data_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        FOREIGN KEY(rack_id) REFERENCES network_racks(id) ON DELETE RESTRICT,
        CHECK(rack_unit IS NULL OR rack_unit > 0)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_patch_panel_ports (
        id TEXT PRIMARY KEY, panel_id TEXT NOT NULL, port_number INTEGER NOT NULL CHECK(port_number > 0),
        label TEXT, status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','spare','faulty','disabled')),
        data_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        FOREIGN KEY(panel_id) REFERENCES network_patch_panels(id) ON DELETE RESTRICT,
        UNIQUE(panel_id, port_number)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_cable_routes (
        id TEXT PRIMARY KEY, route_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL, description TEXT, usage_type TEXT NOT NULL DEFAULT 'lan',
        status TEXT NOT NULL DEFAULT 'planned' CHECK(status IN ('planned','in_progress','completed','faulty','retired')),
        data_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_cable_route_segments (
        id TEXT PRIMARY KEY, route_id TEXT NOT NULL, sequence_number INTEGER NOT NULL CHECK(sequence_number > 0),
        cable_number TEXT NOT NULL, from_type TEXT NOT NULL CHECK(from_type IN ('device','outlet_jack','outlet_back','switch_port','patch_panel_port')),
        from_id TEXT NOT NULL, from_port TEXT, to_type TEXT NOT NULL CHECK(to_type IN ('device','outlet_jack','outlet_back','switch_port','patch_panel_port')),
        to_id TEXT NOT NULL, to_port TEXT, cable_type TEXT NOT NULL,
        length_m REAL NOT NULL CHECK(length_m > 0), length_kind TEXT NOT NULL CHECK(length_kind IN ('actual','estimated')),
        status TEXT NOT NULL DEFAULT 'installed' CHECK(status IN ('installed','spare','faulty','disconnected','removed')),
        stock_item_id TEXT REFERENCES stock_items(id) ON DELETE RESTRICT,
        stock_warehouse_id TEXT REFERENCES warehouses(id) ON DELETE RESTRICT,
        stock_movement_number TEXT,
        data_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL,
        FOREIGN KEY(route_id) REFERENCES network_cable_routes(id) ON DELETE RESTRICT,
        UNIQUE(route_id, sequence_number), UNIQUE(cable_number)
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS network_patch_panels_rack_idx ON network_patch_panels(rack_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_patch_ports_panel_idx ON network_patch_panel_ports(panel_id, port_number)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_route_segments_route_idx ON network_cable_route_segments(route_id, sequence_number)');
  }

  Future<void> _createNetworkRouteSegmentHistorySchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS network_cable_route_segment_history (
        id TEXT PRIMARY KEY, segment_id TEXT NOT NULL,
        action TEXT NOT NULL CHECK(action IN ('remove','recover_stock')),
        old_data_json TEXT NOT NULL DEFAULT '{}', new_data_json TEXT NOT NULL DEFAULT '{}',
        reason TEXT NOT NULL, stock_movement_number TEXT, actor_id TEXT,
        actor_username TEXT NOT NULL, created_at TEXT NOT NULL,
        FOREIGN KEY(segment_id) REFERENCES network_cable_route_segments(id) ON DELETE RESTRICT,
        FOREIGN KEY(actor_id) REFERENCES app_users(id) ON DELETE SET NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS network_route_segment_history_idx ON network_cable_route_segment_history(segment_id, created_at)');
  }


  /// Rebuild the network classification tables without fixed-value CHECK
  /// constraints. User-defined usage labels are valid data and must survive
  /// upgrades, including existing cable and route history.
  Future<void> _upgradeFlexibleNetworkUsageTypes(Database db) async {
    // Jacks have no referencing child table, so they can be copied directly.
    await db.execute('CREATE TEMP TABLE _network_jacks_backup AS SELECT * FROM network_outlet_jacks');
    await db.execute('DROP TABLE network_outlet_jacks');
    await db.execute('''
      CREATE TABLE network_outlet_jacks (
        id TEXT PRIMARY KEY,
        outlet_id TEXT NOT NULL,
        jack_number INTEGER NOT NULL CHECK(jack_number > 0),
        usage_type TEXT NOT NULL DEFAULT 'lan',
        network_name TEXT,
        vlan_id TEXT,
        switch_id TEXT,
        switch_port_number INTEGER,
        status TEXT NOT NULL DEFAULT 'active'
          CHECK(status IN ('active','spare','faulty','disabled')),
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(outlet_id) REFERENCES network_outlets(id) ON DELETE RESTRICT,
        FOREIGN KEY(switch_id) REFERENCES network_switches(id) ON DELETE SET NULL,
        UNIQUE(outlet_id, jack_number)
      )
    ''');
    await db.execute('INSERT INTO network_outlet_jacks SELECT * FROM _network_jacks_backup');
    await db.execute('DROP TABLE _network_jacks_backup');
    await db.execute('CREATE INDEX IF NOT EXISTS network_jacks_outlet_idx ON network_outlet_jacks(outlet_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_jacks_switch_idx ON network_outlet_jacks(switch_id, switch_port_number)');
    await db.execute('CREATE UNIQUE INDEX IF NOT EXISTS network_jacks_switch_port_unique ON network_outlet_jacks(switch_id, switch_port_number) WHERE switch_id IS NOT NULL AND switch_port_number IS NOT NULL');

    // Preserve immutable cable history while rebuilding its referenced table.
    await db.execute('CREATE TEMP TABLE _network_cable_history_backup AS SELECT * FROM network_cable_history');
    await db.execute('DROP TABLE network_cable_history');
    await db.execute('CREATE TEMP TABLE _network_cables_backup AS SELECT * FROM network_cables');
    await db.execute('DROP TABLE network_cables');
    await db.execute('''
      CREATE TABLE network_cables (
        id TEXT PRIMARY KEY,
        cable_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        connection_type TEXT NOT NULL CHECK(connection_type IN (
          'computer_to_outlet','outlet_to_switch','switch_to_switch',
          'switch_to_hub','hub_to_switch','hub_to_hub','device_to_device','other'
        )),
        endpoint_a_type TEXT NOT NULL CHECK(endpoint_a_type IN ('device','outlet_jack','outlet_back','switch_port')),
        endpoint_a_id TEXT NOT NULL,
        endpoint_a_port TEXT,
        endpoint_b_type TEXT NOT NULL CHECK(endpoint_b_type IN ('device','outlet_jack','outlet_back','switch_port')),
        endpoint_b_id TEXT NOT NULL,
        endpoint_b_port TEXT,
        cable_type TEXT NOT NULL DEFAULT 'Cat6',
        length_m REAL NOT NULL CHECK(length_m > 0),
        length_kind TEXT NOT NULL DEFAULT 'estimated'
          CHECK(length_kind IN ('actual','estimated')),
        usage_type TEXT NOT NULL DEFAULT 'lan',
        status TEXT NOT NULL DEFAULT 'installed'
          CHECK(status IN ('installed','spare','faulty','disconnected','removed')),
        stock_item_id TEXT,
        stock_warehouse_id TEXT,
        stock_movement_number TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(stock_item_id) REFERENCES stock_items(id) ON DELETE RESTRICT,
        FOREIGN KEY(stock_warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT,
        CHECK(NOT(endpoint_a_type = endpoint_b_type AND endpoint_a_id = endpoint_b_id
          AND COALESCE(endpoint_a_port,'') = COALESCE(endpoint_b_port,'')))
      )
    ''');
    await db.execute('INSERT INTO network_cables SELECT * FROM _network_cables_backup');
    await db.execute('DROP TABLE _network_cables_backup');
    await db.execute('''
      CREATE TABLE network_cable_history (
        id TEXT PRIMARY KEY,
        cable_id TEXT NOT NULL,
        action TEXT NOT NULL,
        old_data_json TEXT NOT NULL DEFAULT '{}',
        new_data_json TEXT NOT NULL DEFAULT '{}',
        reason TEXT,
        actor_id TEXT,
        actor_username TEXT NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY(cable_id) REFERENCES network_cables(id) ON DELETE RESTRICT,
        FOREIGN KEY(actor_id) REFERENCES app_users(id) ON DELETE SET NULL
      )
    ''');
    await db.execute('INSERT INTO network_cable_history SELECT * FROM _network_cable_history_backup');
    await db.execute('DROP TABLE _network_cable_history_backup');
    await db.execute('CREATE INDEX IF NOT EXISTS network_cables_endpoint_a_idx ON network_cables(endpoint_a_type, endpoint_a_id, endpoint_a_port)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_cables_endpoint_b_idx ON network_cables(endpoint_b_type, endpoint_b_id, endpoint_b_port)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_cables_status_idx ON network_cables(status, usage_type)');
    await db.execute('CREATE INDEX IF NOT EXISTS network_cable_history_cable_date_idx ON network_cable_history(cable_id, created_at)');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS network_cable_no_double_connection_insert
      BEFORE INSERT ON network_cables
      WHEN NEW.status IN ('installed','faulty') AND EXISTS (
        SELECT 1 FROM network_cables c WHERE c.status IN ('installed','faulty') AND (
          (c.endpoint_a_type=NEW.endpoint_a_type AND c.endpoint_a_id=NEW.endpoint_a_id AND COALESCE(c.endpoint_a_port,'')=COALESCE(NEW.endpoint_a_port,''))
          OR (c.endpoint_b_type=NEW.endpoint_a_type AND c.endpoint_b_id=NEW.endpoint_a_id AND COALESCE(c.endpoint_b_port,'')=COALESCE(NEW.endpoint_a_port,''))
          OR (c.endpoint_a_type=NEW.endpoint_b_type AND c.endpoint_a_id=NEW.endpoint_b_id AND COALESCE(c.endpoint_a_port,'')=COALESCE(NEW.endpoint_b_port,''))
          OR (c.endpoint_b_type=NEW.endpoint_b_type AND c.endpoint_b_id=NEW.endpoint_b_id AND COALESCE(c.endpoint_b_port,'')=COALESCE(NEW.endpoint_b_port,''))
        )
      )
      BEGIN SELECT RAISE(ABORT, 'network endpoint already connected'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS network_cable_no_double_connection_update
      BEFORE UPDATE OF status, endpoint_a_type, endpoint_a_id, endpoint_a_port,
        endpoint_b_type, endpoint_b_id, endpoint_b_port ON network_cables
      WHEN NEW.status IN ('installed','faulty') AND EXISTS (
        SELECT 1 FROM network_cables c WHERE c.id <> NEW.id AND c.status IN ('installed','faulty') AND (
          (c.endpoint_a_type=NEW.endpoint_a_type AND c.endpoint_a_id=NEW.endpoint_a_id AND COALESCE(c.endpoint_a_port,'')=COALESCE(NEW.endpoint_a_port,''))
          OR (c.endpoint_b_type=NEW.endpoint_a_type AND c.endpoint_b_id=NEW.endpoint_a_id AND COALESCE(c.endpoint_b_port,'')=COALESCE(NEW.endpoint_a_port,''))
          OR (c.endpoint_a_type=NEW.endpoint_b_type AND c.endpoint_a_id=NEW.endpoint_b_id AND COALESCE(c.endpoint_a_port,'')=COALESCE(NEW.endpoint_b_port,''))
          OR (c.endpoint_b_type=NEW.endpoint_b_type AND c.endpoint_b_id=NEW.endpoint_b_id AND COALESCE(c.endpoint_b_port,'')=COALESCE(NEW.endpoint_b_port,''))
        )
      )
      BEGIN SELECT RAISE(ABORT, 'network endpoint already connected'); END
    ''');

    // Route segments and their audit history reference the route hierarchy.
    // Drop children first, then restore every row after rebuilding the parent.
    await db.execute('CREATE TEMP TABLE _network_route_segment_history_backup AS SELECT * FROM network_cable_route_segment_history');
    await db.execute('DROP TABLE network_cable_route_segment_history');
    await db.execute('CREATE TEMP TABLE _network_route_segments_backup AS SELECT * FROM network_cable_route_segments');
    await db.execute('DROP TABLE network_cable_route_segments');
    await db.execute('CREATE TEMP TABLE _network_cable_routes_backup AS SELECT * FROM network_cable_routes');
    await db.execute('DROP TABLE network_cable_routes');
    await db.execute('''
      CREATE TABLE network_cable_routes (
        id TEXT PRIMARY KEY,
        route_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL,
        description TEXT,
        usage_type TEXT NOT NULL DEFAULT 'lan',
        status TEXT NOT NULL DEFAULT 'planned'
          CHECK(status IN ('planned','in_progress','completed','faulty','retired')),
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('INSERT INTO network_cable_routes SELECT * FROM _network_cable_routes_backup');
    await db.execute('DROP TABLE _network_cable_routes_backup');
    await db.execute('''
      CREATE TABLE network_cable_route_segments (
        id TEXT PRIMARY KEY,
        route_id TEXT NOT NULL,
        sequence_number INTEGER NOT NULL CHECK(sequence_number > 0),
        cable_number TEXT NOT NULL,
        from_type TEXT NOT NULL CHECK(from_type IN ('device','outlet_jack','outlet_back','switch_port','patch_panel_port')),
        from_id TEXT NOT NULL,
        from_port TEXT,
        to_type TEXT NOT NULL CHECK(to_type IN ('device','outlet_jack','outlet_back','switch_port','patch_panel_port')),
        to_id TEXT NOT NULL,
        to_port TEXT,
        cable_type TEXT NOT NULL,
        length_m REAL NOT NULL CHECK(length_m > 0),
        length_kind TEXT NOT NULL CHECK(length_kind IN ('actual','estimated')),
        status TEXT NOT NULL DEFAULT 'installed' CHECK(status IN ('installed','spare','faulty','disconnected','removed')),
        stock_item_id TEXT REFERENCES stock_items(id) ON DELETE RESTRICT,
        stock_warehouse_id TEXT REFERENCES warehouses(id) ON DELETE RESTRICT,
        stock_movement_number TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        FOREIGN KEY(route_id) REFERENCES network_cable_routes(id) ON DELETE RESTRICT,
        UNIQUE(route_id, sequence_number),
        UNIQUE(cable_number)
      )
    ''');
    await db.execute('INSERT INTO network_cable_route_segments SELECT * FROM _network_route_segments_backup');
    await db.execute('DROP TABLE _network_route_segments_backup');
    await db.execute('CREATE INDEX IF NOT EXISTS network_route_segments_route_idx ON network_cable_route_segments(route_id, sequence_number)');
    await _createNetworkRouteSegmentHistorySchema(db);
    await db.execute('INSERT INTO network_cable_route_segment_history SELECT * FROM _network_route_segment_history_backup');
    await db.execute('DROP TABLE _network_route_segment_history_backup');
  }

  Future<void> _upgradeSchema(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE attachments (
          id TEXT PRIMARY KEY,
          entity_type TEXT NOT NULL,
          entity_id TEXT NOT NULL,
          original_name TEXT NOT NULL,
          relative_path TEXT NOT NULL UNIQUE,
          mime_type TEXT,
          size_bytes INTEGER NOT NULL CHECK (size_bytes >= 0),
          sha256 TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
      await db.execute('CREATE INDEX attachments_entity_idx ON attachments(entity_type, entity_id)');
    }
    if (oldVersion < 3) await _createCustodySchema(db);
    if (oldVersion < 4) {
      await db.execute(
        'ALTER TABLE app_users ADD COLUMN failed_login_attempts INTEGER NOT NULL DEFAULT 0 CHECK (failed_login_attempts >= 0)',
      );
      await db.execute('ALTER TABLE app_users ADD COLUMN locked_until TEXT');
    }
    if (oldVersion < 5) {
      // Preserve legacy hashes at their original work factor. They are
      // upgraded transparently after the next successful authentication.
      await db.execute(
        'ALTER TABLE app_users ADD COLUMN password_iterations INTEGER NOT NULL DEFAULT 120000 CHECK (password_iterations >= 120000)',
      );
    }
    if (oldVersion < 6) {
      await db.execute('''
        CREATE TABLE employees (
          id TEXT PRIMARY KEY,
          employee_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
          full_name TEXT NOT NULL,
          department TEXT,
          job_title TEXT,
          phone TEXT,
          email TEXT,
          status TEXT NOT NULL DEFAULT 'active',
          data_json TEXT NOT NULL DEFAULT '{}',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
      ''');
      await db.execute('CREATE INDEX employees_name_idx ON employees(full_name COLLATE NOCASE)');
    }
    if (oldVersion < 7) {
      await db.execute('''
        CREATE TABLE local_password_recovery (
          id TEXT PRIMARY KEY,
          user_id TEXT NOT NULL UNIQUE,
          password_hash TEXT NOT NULL,
          password_salt TEXT NOT NULL,
          password_iterations INTEGER NOT NULL DEFAULT 600000 CHECK (password_iterations >= 120000),
          updated_at TEXT NOT NULL,
          FOREIGN KEY(user_id) REFERENCES app_users(id) ON DELETE CASCADE
        )
      ''');
    }
    if (oldVersion < 8) await _createInventorySchema(db);
    if (oldVersion < 9) await _createFlexibleCatalogSchema(db);
    if (oldVersion < 10) await _createAccessorySchema(db);
    if (oldVersion < 11) await _upgradeAccessoryMovementTypes(db);
    if (oldVersion < 12) await _upgradeComponentsAndDepartments(db);
    if (oldVersion < 13) await _createSerialTrackingSchema(db);
    if (oldVersion < 14) await _upgradeEmployeeReferences(db);
    if (oldVersion < 15) await _upgradeMovementEmployeeReferences(db);
    if (oldVersion < 16) await _upgradeStockSerialEmployeeReferences(db);
    if (oldVersion < 17) await _createNetworkCablingSchema(db);
    if (oldVersion < 18) await _createPatchPanelRouteSchema(db);
    if (oldVersion < 19) {
      Future<void> addColumn(String name, String definition) async {
        final columns = await db.rawQuery('PRAGMA table_info(network_cable_route_segments)');
        if (!columns.any((row) => row['name'] == name)) {
          await db.execute('ALTER TABLE network_cable_route_segments ADD COLUMN $name $definition');
        }
      }
      await addColumn('stock_item_id', 'TEXT REFERENCES stock_items(id) ON DELETE RESTRICT');
      await addColumn('stock_warehouse_id', 'TEXT REFERENCES warehouses(id) ON DELETE RESTRICT');
      await addColumn('stock_movement_number', 'TEXT');
    }
    if (oldVersion < 20) await _createNetworkRouteSegmentHistorySchema(db);
    if (oldVersion < 21) await _createAttachmentDeletionOutboxSchema(db);
    if (oldVersion < 22) await _createCustodyOperationOutboxSchema(db);
    if (oldVersion >= 17 && oldVersion < 23) await _upgradeFlexibleNetworkUsageTypes(db);
    await db.execute('PRAGMA user_version = $newVersion');
  }



  /// Add stable employee foreign keys while preserving legacy display names.
  /// Backfill only unique name matches; ambiguous historical records remain unlinked.
  Future<void> _upgradeEmployeeReferences(Database db) async {
    Future<void> addColumnIfMissing(String table, String column, String definition) async {
      final info = await db.rawQuery('PRAGMA table_info($table)');
      if (!info.any((row) => row['name'] == column)) {
        await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
      }
    }

    await addColumnIfMissing('devices', 'assigned_employee_id', 'TEXT REFERENCES employees(id) ON DELETE SET NULL');
    await addColumnIfMissing('asset_accessories', 'assigned_employee_id', 'TEXT REFERENCES employees(id) ON DELETE SET NULL');
    await addColumnIfMissing('custody_documents', 'employee_from_id', 'TEXT REFERENCES employees(id) ON DELETE SET NULL');
    await addColumnIfMissing('custody_documents', 'employee_to_id', 'TEXT REFERENCES employees(id) ON DELETE SET NULL');
    await addColumnIfMissing('accessory_movements', 'from_employee_id', 'TEXT REFERENCES employees(id) ON DELETE SET NULL');
    await addColumnIfMissing('accessory_movements', 'to_employee_id', 'TEXT REFERENCES employees(id) ON DELETE SET NULL');

    for (final pair in [
      ['devices', 'assigned_employee', 'assigned_employee_id'],
      ['asset_accessories', 'assigned_employee', 'assigned_employee_id'],
      ['custody_documents', 'employee_from', 'employee_from_id'],
      ['custody_documents', 'employee_to', 'employee_to_id'],
      ['accessory_movements', 'from_employee', 'from_employee_id'],
      ['accessory_movements', 'to_employee', 'to_employee_id'],
    ]) {
      await db.execute('''
        UPDATE ${pair[0]} SET ${pair[2]} = (
          SELECT MIN(e.id) FROM employees e
          WHERE e.full_name = ${pair[0]}.${pair[1]} COLLATE NOCASE
          HAVING COUNT(*) = 1
        )
        WHERE ${pair[1]} IS NOT NULL AND trim(${pair[1]}) <> ''
          AND ${pair[2]} IS NULL
          AND (SELECT COUNT(*) FROM employees e
               WHERE e.full_name = ${pair[0]}.${pair[1]} COLLATE NOCASE) = 1
      ''');
    }

    await db.execute('CREATE INDEX IF NOT EXISTS devices_assigned_employee_id_idx ON devices(assigned_employee_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS accessories_assigned_employee_id_idx ON asset_accessories(assigned_employee_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS custody_employee_from_id_idx ON custody_documents(employee_from_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS custody_employee_to_id_idx ON custody_documents(employee_to_id)');
  }

  /// Link historical custody movement details only when the displayed
  /// employee name identifies exactly one row in the authoritative directory.
  /// Ambiguous names intentionally remain unlinked rather than being guessed.
  Future<void> _upgradeMovementEmployeeReferences(Database db) async {
    final employeeRows = await db.query(
      'employees',
      columns: ['id', 'full_name'],
    );
    final employeeIdsByName = <String, List<String>>{};
    for (final employee in employeeRows) {
      final name = employee['full_name']?.toString().trim() ?? '';
      final id = employee['id']?.toString() ?? '';
      if (name.isEmpty || id.isEmpty) continue;
      employeeIdsByName.putIfAbsent(name.toLowerCase(), () => <String>[]).add(id);
    }

    final rows = await db.query(
      'movements',
      columns: ['id', 'type', 'data_json'],
    );
    for (final row in rows) {
      final raw = row['data_json']?.toString() ?? '{}';
      dynamic decoded;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        continue;
      }
      if (decoded is! Map) continue;
      final details = Map<String, dynamic>.from(decoded);
      final type = row['type']?.toString();
      final identityPairs = switch (type) {
        'handover' || 'return' || 'replacement_return' || 'replacement_handover' =>
          const <(String, String)>[('employee', 'employee_id')],
        'transfer' => const <(String, String)>[
            ('from', 'from_employee_id'),
            ('to', 'to_employee_id'),
          ],
        _ => const <(String, String)>[],
      };
      var changed = false;
      for (final pair in identityPairs) {
        final name = details[pair.$1]?.toString().trim() ?? '';
        final existingId = details[pair.$2]?.toString().trim() ?? '';
        if (name.isEmpty || existingId.isNotEmpty) continue;
        final matches = employeeIdsByName[name.toLowerCase()];
        if (matches?.length == 1) {
          details[pair.$2] = matches!.single;
          changed = true;
        }
      }
      if (changed) {
        await db.update(
          'movements',
          {'data_json': jsonEncode(details)},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }
    }
  }

  Future<void> _upgradeComponentsAndDepartments(Database db) async {
    await _createDepartmentTables(db);
    await db.execute('ALTER TABLE employees ADD COLUMN department_id TEXT REFERENCES departments(id) ON DELETE RESTRICT');
    final existing = await db.query('employees', columns: ['department'], where: "department IS NOT NULL AND trim(department) <> ''");
    for (final row in existing) {
      final name = row['department'].toString().trim();
      final found = await db.query('departments', columns: ['id'], where: 'name = ? COLLATE NOCASE', whereArgs: [name], limit: 1);
      String departmentId;
      if (found.isNotEmpty) {
        departmentId = found.first['id'].toString();
      } else {
        departmentId = 'legacy-' + DateTime.now().microsecondsSinceEpoch.toString();
        final now = DateTime.now().toUtc().toIso8601String();
        await db.insert('departments', {
          'id': departmentId, 'code': 'LEGACY-' + departmentId.substring(7),
          'name': name, 'created_at': now, 'updated_at': now,
        });
      }
      await db.update('employees', {'department_id': departmentId}, where: 'department = ? COLLATE NOCASE', whereArgs: [name]);
    }
    await _createDeviceComponentTables(db);
  }

  Future<void> _createDepartmentTables(Database db) async {
    await db.execute('''
      CREATE TABLE departments (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL COLLATE NOCASE UNIQUE,
        parent_department_id TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0,1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(parent_department_id) REFERENCES departments(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE employee_department_movements (
        id TEXT PRIMARY KEY,
        employee_id TEXT NOT NULL,
        from_department TEXT,
        to_department TEXT NOT NULL,
        effective_date TEXT NOT NULL,
        reason TEXT NOT NULL,
        actor_id TEXT,
        actor_username TEXT NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY(employee_id) REFERENCES employees(id) ON DELETE RESTRICT,
        FOREIGN KEY(actor_id) REFERENCES app_users(id) ON DELETE SET NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX employee_department_history_idx ON employee_department_movements(employee_id, effective_date)',
    );
  }

  Future<void> _createDeviceComponentTables(Database db) async {
    await db.execute('''
      CREATE TABLE device_components (
        id TEXT PRIMARY KEY,
        component_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        device_id TEXT NOT NULL,
        component_type TEXT NOT NULL,
        name TEXT NOT NULL,
        manufacturer TEXT,
        model TEXT,
        serial_number TEXT,
        part_number TEXT,
        specifications_json TEXT NOT NULL DEFAULT '{}',
        condition TEXT NOT NULL DEFAULT 'سليم',
        status TEXT NOT NULL DEFAULT 'installed'
          CHECK (status IN ('installed','removed','in_stock','maintenance','damaged','retired')),
        installed_at TEXT,
        removed_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE device_component_movements (
        id TEXT PRIMARY KEY,
        movement_number TEXT NOT NULL,
        component_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        movement_type TEXT NOT NULL CHECK (movement_type IN ('register','install','remove','replace','repair','condition_update','retire')),
        from_status TEXT,
        to_status TEXT,
        reason TEXT NOT NULL,
        actor_id TEXT,
        actor_username TEXT NOT NULL,
        related_component_id TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        FOREIGN KEY(component_id) REFERENCES device_components(id) ON DELETE RESTRICT,
        FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE RESTRICT,
        FOREIGN KEY(related_component_id) REFERENCES device_components(id) ON DELETE RESTRICT,
        FOREIGN KEY(actor_id) REFERENCES app_users(id) ON DELETE SET NULL
      )
    ''');
    await db.execute('CREATE INDEX device_components_device_status_idx ON device_components(device_id, status, component_type)');
    await db.execute('CREATE INDEX device_components_serial_idx ON device_components(serial_number)');
    await db.execute('CREATE INDEX device_component_movements_history_idx ON device_component_movements(component_id, created_at)');
  }

  Future<void> _upgradeAccessoryMovementTypes(Database db) async {
    await db.execute('''
      CREATE TABLE accessory_movements_new (
        id TEXT PRIMARY KEY,
        movement_number TEXT NOT NULL,
        accessory_id TEXT NOT NULL,
        movement_type TEXT NOT NULL CHECK (movement_type IN (
          'register','attach','detach','replace','return_to_warehouse',
          'issue_to_employee','maintenance','condition_update','retire',
          'custody_handover','custody_return','custody_transfer','custody_replacement'
        )),
        from_device_id TEXT,
        to_device_id TEXT,
        from_employee TEXT,
        to_employee TEXT,
        warehouse_id TEXT,
        condition TEXT,
        reason TEXT NOT NULL,
        actor_id TEXT,
        actor_username TEXT NOT NULL,
        custody_document_id TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        FOREIGN KEY(accessory_id) REFERENCES asset_accessories(id) ON DELETE RESTRICT,
        FOREIGN KEY(from_device_id) REFERENCES devices(id) ON DELETE RESTRICT,
        FOREIGN KEY(to_device_id) REFERENCES devices(id) ON DELETE RESTRICT,
        FOREIGN KEY(warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT,
        FOREIGN KEY(actor_id) REFERENCES app_users(id) ON DELETE SET NULL,
        FOREIGN KEY(custody_document_id) REFERENCES custody_documents(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      INSERT INTO accessory_movements_new
      SELECT * FROM accessory_movements
    ''');
    await db.execute('DROP TABLE accessory_movements');
    await db.execute('ALTER TABLE accessory_movements_new RENAME TO accessory_movements');
    await db.execute('CREATE INDEX accessory_movements_accessory_date_idx ON accessory_movements(accessory_id, created_at)');
    await db.execute('CREATE INDEX accessory_movements_document_idx ON accessory_movements(custody_document_id)');
  }

  Future<void> _createAccessorySchema(Database db) async {
    await db.execute('''
      CREATE TABLE asset_accessories (
        id TEXT PRIMARY KEY,
        accessory_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        manufacturer TEXT,
        model TEXT,
        serial_number TEXT,
        barcode TEXT,
        condition TEXT NOT NULL DEFAULT 'سليم',
        status TEXT NOT NULL DEFAULT 'available'
          CHECK (status IN ('available','attached','maintenance','damaged','retired')),
        device_id TEXT,
        assigned_employee TEXT,
        warehouse_id TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE RESTRICT,
        FOREIGN KEY(warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE accessory_movements (
        id TEXT PRIMARY KEY,
        movement_number TEXT NOT NULL,
        accessory_id TEXT NOT NULL,
        movement_type TEXT NOT NULL CHECK (movement_type IN ('register','attach','detach','replace','return_to_warehouse','issue_to_employee','maintenance','condition_update','retire','custody_handover','custody_return','custody_transfer','custody_replacement')),
        from_device_id TEXT,
        to_device_id TEXT,
        from_employee TEXT,
        to_employee TEXT,
        warehouse_id TEXT,
        condition TEXT,
        reason TEXT NOT NULL,
        actor_id TEXT,
        actor_username TEXT NOT NULL,
        custody_document_id TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        FOREIGN KEY(accessory_id) REFERENCES asset_accessories(id) ON DELETE RESTRICT,
        FOREIGN KEY(from_device_id) REFERENCES devices(id) ON DELETE RESTRICT,
        FOREIGN KEY(to_device_id) REFERENCES devices(id) ON DELETE RESTRICT,
        FOREIGN KEY(warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT,
        FOREIGN KEY(actor_id) REFERENCES app_users(id) ON DELETE SET NULL,
        FOREIGN KEY(custody_document_id) REFERENCES custody_documents(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute('CREATE INDEX accessories_device_idx ON asset_accessories(device_id)');
    await db.execute('CREATE INDEX accessories_status_idx ON asset_accessories(status, category)');
    await db.execute('CREATE INDEX accessories_serial_idx ON asset_accessories(serial_number)');
    await db.execute('CREATE INDEX accessory_movements_accessory_date_idx ON accessory_movements(accessory_id, created_at)');
    await db.execute('CREATE INDEX accessory_movements_document_idx ON accessory_movements(custody_document_id)');
  }

  Future<void> _createFlexibleCatalogSchema(Database db) async {
    await db.execute('''
      CREATE TABLE asset_type_definitions (
        id TEXT PRIMARY KEY,
        type_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        display_name TEXT NOT NULL,
        description TEXT,
        field_schema_json TEXT NOT NULL DEFAULT '[]',
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0,1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX asset_type_definitions_name_idx ON asset_type_definitions(display_name COLLATE NOCASE)');
  }

  Future<void> _createInventorySchema(Database db) async {
    await db.execute('''
      CREATE TABLE warehouses (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL,
        warehouse_type TEXT NOT NULL DEFAULT 'general',
        location TEXT,
        manager_name TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0,1)),
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE stock_items (
        id TEXT PRIMARY KEY,
        item_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        unit TEXT NOT NULL DEFAULT 'قطعة',
        manufacturer TEXT,
        model TEXT,
        track_serial INTEGER NOT NULL DEFAULT 0 CHECK (track_serial IN (0,1)),
        minimum_quantity REAL NOT NULL DEFAULT 0 CHECK (minimum_quantity >= 0),
        compatibility_json TEXT NOT NULL DEFAULT '[]',
        data_json TEXT NOT NULL DEFAULT '{}',
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0,1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE stock_balances (
        id TEXT PRIMARY KEY,
        warehouse_id TEXT NOT NULL,
        item_id TEXT NOT NULL,
        quantity REAL NOT NULL DEFAULT 0 CHECK (quantity >= 0),
        reserved_quantity REAL NOT NULL DEFAULT 0 CHECK (reserved_quantity >= 0 AND reserved_quantity <= quantity),
        updated_at TEXT NOT NULL,
        UNIQUE(warehouse_id, item_id),
        FOREIGN KEY(warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT,
        FOREIGN KEY(item_id) REFERENCES stock_items(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE stock_movements (
        id TEXT PRIMARY KEY,
        movement_number TEXT NOT NULL,
        movement_type TEXT NOT NULL CHECK (movement_type IN ('receipt','issue','transfer_out','transfer_in','adjustment_in','adjustment_out')),
        item_id TEXT NOT NULL,
        source_warehouse_id TEXT,
        destination_warehouse_id TEXT,
        quantity REAL NOT NULL CHECK (quantity > 0),
        reference_number TEXT,
        reason TEXT,
        actor_id TEXT,
        actor_username TEXT NOT NULL,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        FOREIGN KEY(item_id) REFERENCES stock_items(id) ON DELETE RESTRICT,
        FOREIGN KEY(source_warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT,
        FOREIGN KEY(destination_warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT,
        FOREIGN KEY(actor_id) REFERENCES app_users(id) ON DELETE SET NULL
      )
    ''');
    await db.execute('CREATE INDEX stock_balances_item_idx ON stock_balances(item_id)');
    await db.execute('CREATE INDEX stock_movements_number_idx ON stock_movements(movement_number)');
    await db.execute('''
      CREATE TABLE stock_item_compatibility (
        id TEXT PRIMARY KEY,
        item_id TEXT NOT NULL,
        device_id TEXT,
        manufacturer TEXT,
        model TEXT,
        compatibility_kind TEXT NOT NULL DEFAULT 'exact_model'
          CHECK (compatibility_kind IN ('exact_model','model_series','device_instance')),
        notes TEXT,
        source TEXT,
        approved_by TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY(item_id) REFERENCES stock_items(id) ON DELETE RESTRICT,
        FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute('CREATE INDEX stock_item_compatibility_item_idx ON stock_item_compatibility(item_id)');
    await db.execute('CREATE INDEX stock_item_compatibility_model_idx ON stock_item_compatibility(manufacturer, model)');

    await db.execute('CREATE INDEX stock_movements_item_date_idx ON stock_movements(item_id, created_at)');
    await db.execute('CREATE INDEX stock_movements_warehouse_date_idx ON stock_movements(source_warehouse_id, destination_warehouse_id, created_at)');
  }

  Future<void> _createSerialTrackingSchema(Database db) async {
    await db.execute('''
      CREATE TABLE stock_item_serials (
        id TEXT PRIMARY KEY,
        item_id TEXT NOT NULL,
        serial_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        warehouse_id TEXT,
        status TEXT NOT NULL DEFAULT 'available'
          CHECK (status IN ('available','issued','installed','maintenance','damaged','retired')),
        assigned_device_id TEXT,
        assigned_employee TEXT,
        assigned_employee_id TEXT REFERENCES employees(id) ON DELETE SET NULL,
        last_movement_number TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(item_id) REFERENCES stock_items(id) ON DELETE RESTRICT,
        FOREIGN KEY(warehouse_id) REFERENCES warehouses(id) ON DELETE RESTRICT,
        FOREIGN KEY(assigned_device_id) REFERENCES devices(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute('CREATE INDEX stock_item_serials_item_status_idx ON stock_item_serials(item_id, status)');
    await db.execute('CREATE INDEX stock_item_serials_warehouse_idx ON stock_item_serials(warehouse_id, status)');
    await db.execute('CREATE INDEX stock_item_serials_device_idx ON stock_item_serials(assigned_device_id)');
    await db.execute('CREATE INDEX stock_item_serials_employee_idx ON stock_item_serials(assigned_employee_id)');
  }

  /// Add a stable employee foreign key to issued serial-tracked stock units.
  /// Existing name-only assignments are linked only when the employee name is
  /// unique; duplicate-name records remain unlinked instead of being guessed.
  Future<void> _upgradeStockSerialEmployeeReferences(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info(stock_item_serials)');
    if (!columns.any((row) => row['name'] == 'assigned_employee_id')) {
      await db.execute(
        'ALTER TABLE stock_item_serials ADD COLUMN assigned_employee_id '
        'TEXT REFERENCES employees(id) ON DELETE SET NULL',
      );
    }

    final employeeRows = await db.query(
      'employees',
      columns: ['id', 'full_name'],
    );
    final employeeIdsByName = <String, List<String>>{};
    for (final employee in employeeRows) {
      final name = employee['full_name']?.toString().trim() ?? '';
      final id = employee['id']?.toString() ?? '';
      if (name.isEmpty || id.isEmpty) continue;
      employeeIdsByName.putIfAbsent(name.toLowerCase(), () => <String>[]).add(id);
    }

    final serials = await db.query(
      'stock_item_serials',
      columns: ['id', 'assigned_employee', 'assigned_employee_id'],
    );
    for (final serial in serials) {
      final name = serial['assigned_employee']?.toString().trim() ?? '';
      if (name.isEmpty || serial['assigned_employee_id']?.toString().isNotEmpty == true) {
        continue;
      }
      final matches = employeeIdsByName[name.toLowerCase()];
      if (matches?.length == 1) {
        await db.update(
          'stock_item_serials',
          {'assigned_employee_id': matches!.single},
          where: 'id = ?',
          whereArgs: [serial['id']],
        );
      }
    }
    await db.execute(
      'CREATE INDEX IF NOT EXISTS stock_item_serials_employee_idx '
      'ON stock_item_serials(assigned_employee_id)',
    );
  }

  Future<void> _createCustodySchema(Database db) async {
    await db.execute("""
      CREATE TABLE custody_documents (
        id TEXT PRIMARY KEY,
        document_number TEXT NOT NULL UNIQUE,
        document_type TEXT NOT NULL CHECK (document_type IN ('handover','return','transfer','replacement')),
        employee_from TEXT,
        employee_to TEXT,
        document_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'completed',
        notes TEXT,
        issued_by TEXT NOT NULL,
        received_by TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL
      )
    """);
    await db.execute("""
      CREATE TABLE custody_document_items (
        id TEXT PRIMARY KEY,
        document_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        asset_number TEXT,
        device_name TEXT NOT NULL,
        serial_number TEXT,
        barcode TEXT,
        action TEXT NOT NULL,
        condition TEXT,
        accessories TEXT,
        notes TEXT,
        FOREIGN KEY(document_id) REFERENCES custody_documents(id) ON DELETE CASCADE,
        FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE RESTRICT
      )
    """);
    await db.execute('CREATE INDEX custody_documents_date_idx ON custody_documents(document_date)');
    await db.execute('CREATE INDEX custody_items_document_idx ON custody_document_items(document_id)');
    await db.execute('CREATE INDEX custody_items_device_idx ON custody_document_items(device_id)');
  }

  Future<T> transaction<T>(Future<T> Function(Transaction txn) action) async {
    final db = await database;
    return db.transaction(action);
  }

  Future<void> close() async {
    final db = _database;
    _database = null;
    if (db != null) await db.close();
  }
}
