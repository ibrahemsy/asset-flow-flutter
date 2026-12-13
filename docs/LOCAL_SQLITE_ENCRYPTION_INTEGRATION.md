# Local SQLite encryption integration — staged foundation

This branch is intentionally isolated from the Windows release branch.

## Implemented in this stage
- Upgrade `sqflite_common_ffi` to the version used by the encryption capability spike.
- Add `sqlite3` with the SQLite3MC build-hook user definition.
- Add `flutter_secure_storage` and a two-slot key store (active + pending).
- Add unit tests for key generation, validation, recovery ordering, promotion, and restoration.
- Add a native capability test that checks SQLite3MC is actually loaded, encrypts a temporary test database, verifies the on-disk header is not plaintext SQLite, reopens with the correct key, and rejects a wrong key.

## Explicitly not enabled
The application still opens its production database through the existing unencrypted path. This branch does **not** yet encrypt the user's live database, attachments, or backups. Do not distribute this branch as a production release and do not copy it over the user's existing data directory.

## Required next stage
1. Confirm the Windows build hook compiles and ships the SQLite3MC native library in CI.
2. Implement a single database-open coordinator that applies the key before schema/version reads and validates each candidate read-only.
3. Implement a crash-safe plaintext-to-encrypted migration using a staged database copy, checkpointed WAL, verified encrypted candidate, and recoverable atomic swap.
4. Ensure recovery never deletes the plaintext source until encrypted integrity and schema checks pass.
5. Extend the authenticated backup envelope to include the database key (or a portable wrapped key) and restore it only after full archive validation.
6. Test interrupted migration, missing/corrupt key, wrong key, backup portability, and restore rollback.
7. Verify Windows credential storage behavior and review SQLite3MC licensing/notices.

The branch is a security foundation and test gate, not an assertion that production encryption is complete.
