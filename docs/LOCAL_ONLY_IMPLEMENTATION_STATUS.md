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
- ZIP backup/restore includes SQLite and attachments, rejects unsafe/duplicate archive paths and oversized expansions, validates SQLite integrity and the Asset Flow user table before touching live data, and uses a staged file swap with rollback copies of the prior database, WAL/SHM sidecars, and attachments. Restore cancellation is reported separately from success; recovery files are retained if automatic rollback itself fails.
- Custody schema v3 adds numbered custody documents and per-device document lines, with a migration from earlier local database versions.
- Local custody workflows now support multi-device handover, partial or full return, employee-to-employee transfer, and device replacement. Each operation validates current ownership/availability and atomically updates device assignment, document items, movement history, and audit log.
- A custody workspace screen lists documents, previews their contents, and exports a self-contained Arabic RTL HTML print form with device identifiers, condition/accessories, notes, and printed signature lines.
- Director workspace includes an audit-history view (latest 500 records by default). Local approval requests can be submitted by any active local account through `LocalApprovalService`; director review applies approved upsert/delete payloads and updates the request and audit history in one SQLite transaction. The director workspace exposes approve/reject actions and records rejection reasons.
- Local repository boundary allow-lists tables/columns, verifies active operator identity and role on every write/delete, restricts approval records to directors, wraps writes and audit events in transactions, and uses parameterized values. Network-port mutation services independently enforce active director/technician roles.

## Not yet complete

The previous full-feature screens and AppProvider still contain Supabase imports and calls; the current local workspace intentionally replaces the runtime entry path but does not yet migrate every operational module. Movements and maintenance still need full local workflow integration; phone directory, networks, switches/ports, and approvals need further role-aware workflow completion. Custody workflows are now implemented locally, but still need acceptance testing on a real Windows installation. Camera barcode scanning, keyboard/focus acceptance testing, full Supabase source/dependency cleanup, and full offline acceptance testing remain outstanding. The custody print export is HTML intended to be opened locally and printed from the browser; electronic signature capture and direct native printer integration are not yet implemented. Switch port registry and assignment are implemented as a local module. The application is an integration build, not a finished production release. Supabase package/source cleanup is not complete, although the new runtime startup path does not initialize Supabase. The Windows x64 CI build and automated tests pass; this does not replace manual acceptance testing on Windows.

## Security and operational notes

- Do not store the SQLite database in the installation directory.
- Keep application data in the per-user application-support folder.
- Backups must include the database and attachment directory and must be validated before replacing live data.
- The first administrator can be created only while the users table is empty.
- This change does not delete any external Supabase project or its data.
