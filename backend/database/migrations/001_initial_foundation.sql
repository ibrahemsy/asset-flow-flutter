-- Asset Flow PostgreSQL baseline. Apply through a controlled migration process.
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS employees (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_number varchar(80) NOT NULL UNIQUE,
  full_name varchar(240) NOT NULL,
  department varchar(160), job_title varchar(160), phone varchar(80), email varchar(254),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS assets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  asset_tag varchar(100) NOT NULL UNIQUE,
  name varchar(240) NOT NULL,
  category varchar(120), brand varchar(120), model varchar(160), serial_number varchar(160),
  status varchar(40) NOT NULL DEFAULT 'available',
  location varchar(240), purchase_date date, purchase_cost numeric(14,2), notes text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_assets_serial_number ON assets(serial_number);

CREATE TABLE IF NOT EXISTS asset_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  asset_id uuid NOT NULL REFERENCES assets(id) ON DELETE RESTRICT,
  employee_id uuid NOT NULL REFERENCES employees(id) ON DELETE RESTRICT,
  document_number varchar(100) NOT NULL,
  action_type varchar(30) NOT NULL,
  assigned_at timestamptz NOT NULL DEFAULT now(),
  returned_at timestamptz,
  condition_on_issue text, condition_on_return text, notes text
);
CREATE INDEX IF NOT EXISTS ix_asset_assignments_asset_open ON asset_assignments(asset_id) WHERE returned_at IS NULL;
CREATE INDEX IF NOT EXISTS ix_asset_assignments_employee ON asset_assignments(employee_id);

CREATE TABLE IF NOT EXISTS network_rooms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  building varchar(160) NOT NULL, floor varchar(80), room_code varchar(80) NOT NULL,
  room_name varchar(200),
  CONSTRAINT uq_network_room UNIQUE(building, floor, room_code)
);
CREATE TABLE IF NOT EXISTS network_outlets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES network_rooms(id) ON DELETE RESTRICT,
  outlet_code varchar(80) NOT NULL,
  usage_type varchar(30) NOT NULL,
  description text,
  CONSTRAINT uq_network_outlet UNIQUE(room_id, outlet_code)
);
CREATE TABLE IF NOT EXISTS network_devices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name varchar(200) NOT NULL,
  device_type varchar(30) NOT NULL,
  management_address varchar(160), port_count integer, location varchar(240)
);
CREATE INDEX IF NOT EXISTS ix_network_devices_management_address ON network_devices(management_address);
CREATE TABLE IF NOT EXISTS network_cables (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  cable_type varchar(40) NOT NULL,
  from_endpoint varchar(200) NOT NULL,
  to_endpoint varchar(200) NOT NULL,
  length_meters numeric(10,2),
  is_estimated_length boolean NOT NULL DEFAULT false,
  notes varchar(1000)
);

CREATE TABLE IF NOT EXISTS audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid,
  event_type varchar(100) NOT NULL,
  entity_type varchar(100) NOT NULL,
  entity_id uuid,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  payload jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE INDEX IF NOT EXISTS ix_audit_events_occurred_at ON audit_events(occurred_at DESC);

-- Future migrations must add users/roles/permissions, approval workflows,
-- attachments, maintenance, inventory, network port topology, and tenancy
-- before the service is exposed as a production system.
