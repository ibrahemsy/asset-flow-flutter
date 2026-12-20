# Flutter Web platform readiness

## Current status

The application currently targets native Flutter runtimes. It is not yet a browser-compatible application and must not be advertised as a working Web release.

The current startup and persistence path uses:
- `dart:io` in the application entry point and local services.
- `path_provider` and filesystem paths for the database and attachments.
- `sqflite` on mobile and `sqflite_common_ffi` on Windows/Linux.
- SQLite3MC native SQLite encryption for the Windows desktop database.

Those APIs do not provide a browser implementation. A Web build requires a deliberate storage and file-access adapter, not merely enabling the Flutter Web target.

## Required Web implementation

1. Introduce platform-neutral repository and storage interfaces so screens and domain services do not depend directly on `dart:io`, `File`, `Directory`, or native database factories.
2. Implement a browser database adapter backed by IndexedDB or a maintained SQLite-WASM/OPFS solution, with schema versioning, migrations, transaction semantics, and browser quota/error handling.
3. Implement browser attachment storage using IndexedDB/OPFS and browser file input/download APIs. Preserve authenticated attachment encryption and integrity checks where supported.
4. Replace direct filesystem backup/restore flows with browser upload/download adapters and explicit recovery UX.
5. Add browser-specific authentication/session protections, CSP guidance, and a clear warning that data stored in one browser profile is not automatically synchronized with other devices.
6. Add Web integration tests for first-run setup, login, CRUD, attachments, backup/restore, refresh persistence, offline behavior, and quota failures.
7. Only then enable a release workflow that runs `flutter build web --release` and publishes the verified `build/web` output.

## Data and security constraints

- The Web edition must remain local-first if that is the selected product mode; browser-local data is isolated to that browser profile and device.
- Do not silently fall back from encrypted native storage to plaintext browser storage.
- Do not claim feature parity until backup/restore, attachments, scanning, printing, and data recovery have browser implementations and tests.
- Native Windows encryption behavior must remain unchanged while the Web adapter is developed.
