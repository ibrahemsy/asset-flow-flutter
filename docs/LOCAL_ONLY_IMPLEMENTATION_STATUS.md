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
- First-administrator fields have explicit Enter-key focus traversal, with a widget test covering movement from name to username, password, and password confirmation.
- The local workspace is wired into the app root. It displays local dashboard counts, provides device create/edit/delete operations through SQLite, and exposes local user administration to the director account. USB keyboard-wedge scanners can enter barcode text into the focused barcode field.
- Local attachment storage records relative paths, byte sizes, and SHA-256 checksums; it rejects unsafe paths.
- ZIP backup/restore includes SQLite and attachments, rejects unsafe/duplicate archive paths and oversized expansions, validates SQLite integrity and the Asset Flow user table before touching live data, and uses a staged file swap with rollback copies of the prior database, WAL/SHM sidecars, and attachments. Restore cancellation is reported separately from success; recovery files are retained if automatic rollback itself fails.
- Custody schema v3 adds numbered custody documents and per-device document lines, with a migration from earlier local database versions.
- Local custody workflows now support multi-device handover, partial or full return, employee-to-employee transfer, and device replacement. Each operation validates current ownership/availability and atomically updates device assignment, document items, movement history, and audit log.
- A custody workspace screen lists documents, previews their contents, and exports a self-contained Arabic RTL HTML print form with device identifiers, condition/accessories, notes, and printed signature lines.
- Director workspace includes an audit-history view (latest 500 records by default). Any active local account can submit create, edit, or delete requests through `LocalApprovalService`; directors preview the payload and approve or reject it. Approved mutations, request status, and audit history are committed in one SQLite transaction. Rejection reasons are retained.
- Viewer workspace includes forms for requesting new records and per-record actions for edit/delete requests. The approval service validates table/column allow-lists, required fields, switch port counts, and payload/entity consistency before accepting or applying a request.
- The `supabase_flutter` SDK dependency and the old Supabase provider/service entry points have been removed from the local-only branch. `main.dart` starts only the local SQLite application. Supabase-era screens that are not connected to the local runtime remain isolated from analysis while their workflows are migrated or retired.
- Local repository boundary allow-lists tables/columns, verifies active operator identity and role on every write/delete, restricts approval records to directors, wraps writes and audit events in transactions, and uses parameterized values. Network-port mutation services independently enforce active director/technician roles.

## Not yet complete

This is still an integration build, not a production-certified release. The disconnected legacy screens remain in the repository as inactive source and are excluded from analysis; they must be either migrated to local services or retired in a deliberate cleanup. The `pubspec.lock` file will be normalized by the CI dependency-resolution step after removal of the Supabase SDK from `pubspec.yaml`. Camera-based barcode scanning, physical Windows 10/11 keyboard/focus acceptance testing, printer acceptance testing, and full offline acceptance testing still require validation on a real Windows 10/11 machine. Automated widget coverage verifies the first-administrator form's Enter-key focus traversal but cannot replace physical-device acceptance. The custody print export is local HTML intended to be opened and printed; electronic signature capture and direct native printer integration are not yet implemented. SQLite, attachments, and ZIP backups are not encrypted. Windows release CI for the current branch revision must pass before a new runnable package can be published.

## Security and operational notes

- Do not store the SQLite database in the installation directory.
- Keep application data in the per-user application-support folder.
- Backups must include the database and attachment directory and must be validated before replacing live data.
- The first administrator can be created only while the users table is empty.
- This change does not delete any external Supabase project or its data.
