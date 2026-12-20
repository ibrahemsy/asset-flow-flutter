-- Asset Flow SQLite schema v20; aligned with the current Flutter local schema.
-- Includes assets, employees, custody, inventory, accessories/components, maintenance,
-- network rooms/outlets/jacks/cables/routes/racks/patch panels, approvals and audit.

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
      );

CREATE TABLE local_password_recovery (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL UNIQUE,
        password_hash TEXT NOT NULL,
        password_salt TEXT NOT NULL,
        password_iterations INTEGER NOT NULL DEFAULT 600000 CHECK (password_iterations >= 120000),
        updated_at TEXT NOT NULL,
        FOREIGN KEY(user_id) REFERENCES app_users(id) ON DELETE CASCADE
      );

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
      );

CREATE TABLE custody_cards (
        id TEXT PRIMARY KEY,
        card_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        employee_name TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'active',
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

CREATE TABLE movements (
        id TEXT PRIMARY KEY,
        reference_number TEXT,
        type TEXT NOT NULL,
        device_id TEXT,
        date TEXT NOT NULL,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE RESTRICT
      );

CREATE TABLE maintenance_tickets (
        id TEXT PRIMARY KEY,
        ticket_number TEXT,
        device_id TEXT,
        status TEXT NOT NULL,
        report_date TEXT NOT NULL,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE RESTRICT
      );

CREATE TABLE phone_directory (
        id TEXT PRIMARY KEY,
        phone_number TEXT NOT NULL,
        employee_name TEXT NOT NULL,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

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
      );

CREATE TABLE telecom_networks (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

CREATE TABLE network_switches (
        id TEXT PRIMARY KEY,
        switch_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL,
        ports_count INTEGER NOT NULL CHECK (ports_count > 0),
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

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
      );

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
      );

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
      );

CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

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
      );

CREATE TABLE IF NOT EXISTS network_buildings (
        id TEXT PRIMARY KEY,
        building_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL,
        address TEXT,
        data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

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
      );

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
      );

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
      );

CREATE TABLE IF NOT EXISTS network_outlet_jacks (
        id TEXT PRIMARY KEY,
        outlet_id TEXT NOT NULL,
        jack_number INTEGER NOT NULL CHECK(jack_number > 0),
        usage_type TEXT NOT NULL DEFAULT 'lan'
          CHECK(usage_type IN ('lan','internet','shared','ip_phone','cctv','private','spare','other')),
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
      );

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
        usage_type TEXT NOT NULL DEFAULT 'lan'
          CHECK(usage_type IN ('lan','internet','shared','ip_phone','cctv','private','spare','other')),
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
      );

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
      );

CREATE TABLE IF NOT EXISTS network_racks (
        id TEXT PRIMARY KEY, rack_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL, building_id TEXT, room_id TEXT,
        rack_units INTEGER NOT NULL DEFAULT 42 CHECK(rack_units > 0),
        data_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        FOREIGN KEY(building_id) REFERENCES network_buildings(id) ON DELETE RESTRICT,
        FOREIGN KEY(room_id) REFERENCES network_rooms(id) ON DELETE RESTRICT
      );

CREATE TABLE IF NOT EXISTS network_patch_panels (
        id TEXT PRIMARY KEY, panel_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL, rack_id TEXT, rack_unit INTEGER,
        ports_count INTEGER NOT NULL CHECK(ports_count > 0),
        data_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        FOREIGN KEY(rack_id) REFERENCES network_racks(id) ON DELETE RESTRICT,
        CHECK(rack_unit IS NULL OR rack_unit > 0)
      );

CREATE TABLE IF NOT EXISTS network_patch_panel_ports (
        id TEXT PRIMARY KEY, panel_id TEXT NOT NULL, port_number INTEGER NOT NULL CHECK(port_number > 0),
        label TEXT, status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','spare','faulty','disabled')),
        data_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        FOREIGN KEY(panel_id) REFERENCES network_patch_panels(id) ON DELETE RESTRICT,
        UNIQUE(panel_id, port_number)
      );

CREATE TABLE IF NOT EXISTS network_cable_routes (
        id TEXT PRIMARY KEY, route_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL, description TEXT, usage_type TEXT NOT NULL DEFAULT 'lan'
          CHECK(usage_type IN ('lan','internet','shared','ip_phone','cctv','private','spare','other')),
        status TEXT NOT NULL DEFAULT 'planned' CHECK(status IN ('planned','in_progress','completed','faulty','retired')),
        data_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL
      );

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
      );

CREATE TABLE IF NOT EXISTS network_cable_route_segment_history (
        id TEXT PRIMARY KEY, segment_id TEXT NOT NULL,
        action TEXT NOT NULL CHECK(action IN ('remove','recover_stock')),
        old_data_json TEXT NOT NULL DEFAULT '{}', new_data_json TEXT NOT NULL DEFAULT '{}',
        reason TEXT NOT NULL, stock_movement_number TEXT, actor_id TEXT,
        actor_username TEXT NOT NULL, created_at TEXT NOT NULL,
        FOREIGN KEY(segment_id) REFERENCES network_cable_route_segments(id) ON DELETE RESTRICT,
        FOREIGN KEY(actor_id) REFERENCES app_users(id) ON DELETE SET NULL
      );

CREATE TABLE departments (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL COLLATE NOCASE UNIQUE,
        parent_department_id TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0,1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(parent_department_id) REFERENCES departments(id) ON DELETE RESTRICT
      );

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
      );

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
      );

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
      );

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
      );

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
      );

CREATE TABLE asset_type_definitions (
        id TEXT PRIMARY KEY,
        type_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        display_name TEXT NOT NULL,
        description TEXT,
        field_schema_json TEXT NOT NULL DEFAULT '[]',
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0,1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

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
      );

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
      );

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
      );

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
      );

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
      );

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
      );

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
      );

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
      );

-- Stable foreign keys added by the Flutter schema migrations.
ALTER TABLE devices ADD COLUMN assigned_employee_id TEXT REFERENCES employees(id) ON DELETE SET NULL;
ALTER TABLE asset_accessories ADD COLUMN assigned_employee_id TEXT REFERENCES employees(id) ON DELETE SET NULL;
ALTER TABLE custody_documents ADD COLUMN employee_from_id TEXT REFERENCES employees(id) ON DELETE SET NULL;
ALTER TABLE custody_documents ADD COLUMN employee_to_id TEXT REFERENCES employees(id) ON DELETE SET NULL;
ALTER TABLE accessory_movements ADD COLUMN from_employee_id TEXT REFERENCES employees(id) ON DELETE SET NULL;
ALTER TABLE accessory_movements ADD COLUMN to_employee_id TEXT REFERENCES employees(id) ON DELETE SET NULL;
ALTER TABLE network_cable_route_segments ADD COLUMN stock_item_id TEXT REFERENCES stock_items(id) ON DELETE RESTRICT;
ALTER TABLE network_cable_route_segments ADD COLUMN stock_warehouse_id TEXT REFERENCES warehouses(id) ON DELETE RESTRICT;
ALTER TABLE network_cable_route_segments ADD COLUMN stock_movement_number TEXT;

CREATE INDEX IF NOT EXISTS devices_assigned_employee_id_idx ON devices(assigned_employee_id);
CREATE INDEX IF NOT EXISTS accessories_assigned_employee_id_idx ON asset_accessories(assigned_employee_id);
CREATE INDEX IF NOT EXISTS custody_employee_from_id_idx ON custody_documents(employee_from_id);
CREATE INDEX IF NOT EXISTS custody_employee_to_id_idx ON custody_documents(employee_to_id);
CREATE INDEX IF NOT EXISTS network_jacks_switch_port_unique ON network_outlet_jacks(switch_id, switch_port_number) WHERE switch_id IS NOT NULL AND switch_port_number IS NOT NULL;
CREATE INDEX IF NOT EXISTS network_route_segment_history_idx ON network_cable_route_segment_history(segment_id, created_at);
CREATE INDEX IF NOT EXISTS stock_item_serials_employee_idx ON stock_item_serials(assigned_employee_id);
CREATE UNIQUE INDEX IF NOT EXISTS devices_asset_number_unique ON devices(asset_number) WHERE asset_number IS NOT NULL AND trim(asset_number) <> '';
CREATE UNIQUE INDEX IF NOT EXISTS devices_barcode_unique ON devices(barcode) WHERE barcode IS NOT NULL AND trim(barcode) <> '';
CREATE INDEX IF NOT EXISTS employees_name_idx ON employees(full_name COLLATE NOCASE);
CREATE INDEX IF NOT EXISTS attachments_entity_idx ON attachments(entity_type, entity_id);
CREATE INDEX IF NOT EXISTS movements_device_date_idx ON movements(device_id, date);
CREATE INDEX IF NOT EXISTS maintenance_device_idx ON maintenance_tickets(device_id);
CREATE INDEX IF NOT EXISTS ports_switch_idx ON network_switch_ports(switch_id);
CREATE INDEX IF NOT EXISTS pending_status_date_idx ON pending_requests(status, created_at);
CREATE INDEX IF NOT EXISTS audit_created_at_idx ON audit_logs(created_at);
CREATE INDEX IF NOT EXISTS employee_department_history_idx ON employee_department_movements(employee_id, effective_date);
CREATE INDEX IF NOT EXISTS device_components_device_status_idx ON device_components(device_id, status, component_type);
CREATE INDEX IF NOT EXISTS device_components_serial_idx ON device_components(serial_number);
CREATE INDEX IF NOT EXISTS device_component_movements_history_idx ON device_component_movements(component_id, created_at);
CREATE INDEX IF NOT EXISTS accessories_device_idx ON asset_accessories(device_id);
CREATE INDEX IF NOT EXISTS accessories_status_idx ON asset_accessories(status, category);
CREATE INDEX IF NOT EXISTS accessories_serial_idx ON asset_accessories(serial_number);
CREATE INDEX IF NOT EXISTS accessory_movements_accessory_date_idx ON accessory_movements(accessory_id, created_at);
CREATE INDEX IF NOT EXISTS accessory_movements_document_idx ON accessory_movements(custody_document_id);
CREATE INDEX IF NOT EXISTS asset_type_definitions_name_idx ON asset_type_definitions(display_name COLLATE NOCASE);
CREATE INDEX IF NOT EXISTS stock_balances_item_idx ON stock_balances(item_id);
CREATE INDEX IF NOT EXISTS stock_movements_number_idx ON stock_movements(movement_number);
CREATE INDEX IF NOT EXISTS stock_item_compatibility_item_idx ON stock_item_compatibility(item_id);
CREATE INDEX IF NOT EXISTS stock_item_compatibility_model_idx ON stock_item_compatibility(manufacturer, model);
CREATE INDEX IF NOT EXISTS stock_movements_item_date_idx ON stock_movements(item_id, created_at);
CREATE INDEX IF NOT EXISTS stock_movements_warehouse_date_idx ON stock_movements(source_warehouse_id, destination_warehouse_id, created_at);
CREATE INDEX IF NOT EXISTS stock_item_serials_item_status_idx ON stock_item_serials(item_id, status);
CREATE INDEX IF NOT EXISTS stock_item_serials_warehouse_idx ON stock_item_serials(warehouse_id, status);
CREATE INDEX IF NOT EXISTS stock_item_serials_device_idx ON stock_item_serials(assigned_device_id);
CREATE INDEX IF NOT EXISTS custody_documents_date_idx ON custody_documents(document_date);
CREATE INDEX IF NOT EXISTS custody_items_document_idx ON custody_document_items(document_id);
CREATE INDEX IF NOT EXISTS custody_items_device_idx ON custody_document_items(device_id);
