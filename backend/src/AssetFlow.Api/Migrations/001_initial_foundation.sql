-- Asset Flow SQLite initial schema.
-- Column names intentionally match the EF Core entity property names.

CREATE TABLE IF NOT EXISTS employees (
  "Id" TEXT NOT NULL PRIMARY KEY,
  "EmployeeNumber" TEXT NOT NULL,
  "FullName" TEXT NOT NULL,
  "Department" TEXT,
  "JobTitle" TEXT,
  "Phone" TEXT,
  "Email" TEXT,
  "IsActive" INTEGER NOT NULL,
  "CreatedAt" TEXT NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS "IX_employees_EmployeeNumber" ON employees("EmployeeNumber");

CREATE TABLE IF NOT EXISTS assets (
  "Id" TEXT NOT NULL PRIMARY KEY,
  "AssetTag" TEXT NOT NULL,
  "Name" TEXT NOT NULL,
  "Category" TEXT,
  "Brand" TEXT,
  "Model" TEXT,
  "SerialNumber" TEXT,
  "Status" TEXT NOT NULL,
  "Location" TEXT,
  "PurchaseDate" TEXT,
  "PurchaseCost" TEXT,
  "Notes" TEXT,
  "CreatedAt" TEXT NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS "IX_assets_AssetTag" ON assets("AssetTag");
CREATE INDEX IF NOT EXISTS "IX_assets_SerialNumber" ON assets("SerialNumber");

CREATE TABLE IF NOT EXISTS asset_assignments (
  "Id" TEXT NOT NULL PRIMARY KEY,
  "AssetId" TEXT NOT NULL REFERENCES assets("Id") ON DELETE RESTRICT,
  "Asset" TEXT,
  "EmployeeId" TEXT NOT NULL REFERENCES employees("Id") ON DELETE RESTRICT,
  "Employee" TEXT,
  "DocumentNumber" TEXT NOT NULL,
  "ActionType" TEXT NOT NULL,
  "AssignedAt" TEXT NOT NULL,
  "ReturnedAt" TEXT,
  "ConditionOnIssue" TEXT,
  "ConditionOnReturn" TEXT,
  "Notes" TEXT
);
CREATE INDEX IF NOT EXISTS "IX_asset_assignments_AssetId_ReturnedAt" ON asset_assignments("AssetId", "ReturnedAt");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_asset_assignments_one_active_per_asset" ON asset_assignments("AssetId") WHERE "ReturnedAt" IS NULL;
CREATE INDEX IF NOT EXISTS "IX_asset_assignments_EmployeeId" ON asset_assignments("EmployeeId");

CREATE TABLE IF NOT EXISTS network_rooms (
  "Id" TEXT NOT NULL PRIMARY KEY,
  "Building" TEXT NOT NULL,
  "Floor" TEXT,
  "RoomCode" TEXT NOT NULL,
  "RoomName" TEXT
);
CREATE UNIQUE INDEX IF NOT EXISTS "IX_network_rooms_Building_Floor_RoomCode" ON network_rooms("Building", "Floor", "RoomCode");

CREATE TABLE IF NOT EXISTS network_outlets (
  "Id" TEXT NOT NULL PRIMARY KEY,
  "RoomId" TEXT NOT NULL REFERENCES network_rooms("Id") ON DELETE RESTRICT,
  "Room" TEXT,
  "OutletCode" TEXT NOT NULL,
  "UsageType" TEXT NOT NULL,
  "Description" TEXT
);
CREATE UNIQUE INDEX IF NOT EXISTS "IX_network_outlets_RoomId_OutletCode" ON network_outlets("RoomId", "OutletCode");

CREATE TABLE IF NOT EXISTS network_devices (
  "Id" TEXT NOT NULL PRIMARY KEY,
  "Name" TEXT NOT NULL,
  "DeviceType" TEXT NOT NULL,
  "ManagementAddress" TEXT,
  "PortCount" INTEGER,
  "Location" TEXT
);
CREATE INDEX IF NOT EXISTS "IX_network_devices_ManagementAddress" ON network_devices("ManagementAddress");

CREATE TABLE IF NOT EXISTS network_cables (
  "Id" TEXT NOT NULL PRIMARY KEY,
  "CableType" TEXT NOT NULL,
  "FromEndpoint" TEXT NOT NULL,
  "ToEndpoint" TEXT NOT NULL,
  "LengthMeters" TEXT,
  "IsEstimatedLength" INTEGER NOT NULL,
  "Notes" TEXT
);

CREATE TABLE IF NOT EXISTS audit_events (
  "Id" TEXT NOT NULL PRIMARY KEY,
  "ActorUserId" TEXT,
  "EventType" TEXT NOT NULL,
  "EntityType" TEXT NOT NULL,
  "EntityId" TEXT,
  "OccurredAt" TEXT NOT NULL,
  "PayloadJson" TEXT NOT NULL DEFAULT '{}'
);
CREATE INDEX IF NOT EXISTS "IX_audit_events_OccurredAt" ON audit_events("OccurredAt" DESC);
