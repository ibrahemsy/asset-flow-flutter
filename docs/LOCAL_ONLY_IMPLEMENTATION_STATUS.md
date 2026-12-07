# Local-only implementation status

## Product boundary

The target is a Windows desktop application whose operational data remains on the computer. No cloud identity, cloud database, remote API, cloud synchronization, or network connection is required for normal use. SQLite is the source of truth.

## Implemented foundations

- SQLite database file under the operating system application-support directory.
- Initial relational tables for users, devices, custody cards, movements, maintenance, directory, networks, switches/ports, approvals, audit, and settings.
- Local account service with one-time first-administrator bootstrap.
- Passwords are stored as PBKDF2-HMAC-SHA256 derived hashes with per-user cryptographically random salts (120,000 iterations); plaintext passwords are never persisted.
- Local role values are constrained by the database; privileged user creation verifies an active local director account.
- Windows app startup now initializes SQLite FFI and routes first launch to local administrator creation; subsequent launches use local username/password login.
- The local workspace is wired into the app root. It displays local dashboard counts, provides device create/edit/delete operations through SQLite, and exposes local user administration to the director account. USB keyboard-wedge scanners can enter barcode text into the focused barcode field.
- Local attachment storage records relative paths, byte sizes, and SHA-256 checksums; it rejects unsafe paths.
- ZIP backup/restore service includes the SQLite database and attachment folder, validates the archive paths and SQLite integrity before replacing live data, and stages the restore.
- Local repository boundary allow-lists tables/columns, wraps writes and audit events in transactions, and uses parameterized values.

## Not yet complete

The previous full-feature screens and AppProvider still contain Supabase imports and calls; the current local workspace intentionally replaces the runtime entry path but does not yet migrate every operational module. Custody, movements, maintenance, phone directory, networks, switches/ports, approvals, audit views, and complete role-aware workflows still need local CRUD integration. Camera barcode scanning, richer approval review actions, keyboard/focus acceptance testing, dependency cleanup, Windows packaging, and offline acceptance tests remain outstanding. Switch port registry and assignment are implemented as a local module. The application is an integration build, not a finished release. Supabase package/source cleanup is not complete, although the new runtime startup path does not initialize Supabase.

## Security and operational notes

- Do not store the SQLite database in the installation directory.
- Keep application data in the per-user application-support folder.
- Backups must include the database and attachment directory and must be validated before replacing live data.
- The first administrator can be created only while the users table is empty.
- This change does not delete any external Supabase project or its data.
