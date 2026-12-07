# Local-only implementation status

## Product boundary

The target is a Windows desktop application whose operational data remains on the computer. No cloud identity, cloud database, remote API, cloud synchronization, or network connection is required for normal use. SQLite is the source of truth.

## Implemented foundations

- SQLite database file under the operating system application-support directory.
- Initial relational tables for users, devices, custody cards, movements, maintenance, directory, networks, switches/ports, approvals, audit, and settings.
- Local account service with one-time first-administrator bootstrap.
- Passwords are stored as PBKDF2-HMAC-SHA256 derived hashes with per-user cryptographically random salts (120,000 iterations); plaintext passwords are never persisted.
- Local role values are constrained by the database; privileged user creation verifies an active local director account.
- First-run administrator setup and offline username/password login screens are implemented as local UI components (integration into the application startup/provider is still pending).
- Local attachment storage records relative paths, byte sizes, and SHA-256 checksums; it rejects unsafe paths.
- ZIP backup/restore service includes the SQLite database and attachment folder, validates the archive paths and SQLite integrity before replacing live data, and stages the restore.
- Local repository boundary allow-lists tables/columns, wraps writes and audit events in transactions, and uses parameterized values.

## Not yet complete

The existing screens and AppProvider still have Supabase dependencies. The local services above are foundations and are not yet wired into the full UI. Backup/restore, complete CRUD mapping for every screen, scanner validation, Windows packaging, and offline acceptance tests remain outstanding. Do not treat this branch as a finished or runnable local-only release yet.

## Security and operational notes

- Do not store the SQLite database in the installation directory.
- Keep application data in the per-user application-support folder.
- Backups must include the database and attachment directory and must be validated before replacing live data.
- The first administrator can be created only while the users table is empty.
- This change does not delete any external Supabase project or its data.
