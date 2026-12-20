# Asset Flow — Flutter + ASP.NET Core + SQLite

The selected database engine is **SQLite**. There is no PostgreSQL service, Docker database container, Supabase, or Firebase dependency.

## Runtime layout

- Flutter clients: Windows desktop, Android, iOS and Web.
- ASP.NET Core / .NET 10: shared HTTP API.
- SQLite: the API's shared authoritative database file.
- Flutter clients keep an encrypted local SQLite database (SQLite3MC on Windows, Android and iOS; encrypted SQLite3MC WebAssembly over IndexedDB on Web) and use this API as the central authoritative store when connected.
- The sync service handles paginated resource exchange, attachment upload/download with SHA-256 checks, recovery of missing/corrupt local attachment files, and durable offline attachment-deletion tombstones.
- Custody handover, return, transfer and replacement are staged in a local outbox and replayed through atomic idempotent API endpoints using a stable operation UUID. Generic CRUD is not used to apply custody ownership transitions.

The API creates its database directory and SQLite file automatically. By default it uses the operating system's LocalApplicationData directory under `AssetFlow/data/asset-flow.db`. Override this with `ASSETFLOW_DB_PATH` or `Database:Path`.

## Run locally

Install the .NET 10 SDK, then:

```powershell
dotnet restore backend/src/AssetFlow.Api/AssetFlow.Api.csproj
dotnet run --project backend/src/AssetFlow.Api/AssetFlow.Api.csproj
```

The first successful startup applies the embedded SQLite schema migrations and creates a durable `schema_migrations` history. The JWT signing key is generated once beside the database file and reused across restarts. Protect and back up both files together. You may supply `ASSETFLOW_JWT_SIGNING_KEY` (at least 32 UTF-8 bytes) to manage the signing key yourself.

## API foundation

- `POST /api/v1/auth/bootstrap`: one-time first administrator creation.
- `POST /api/v1/auth/login`: PBKDF2-HMAC-SHA256 login, compatible with the Flutter local password format.
- `GET /api/v1/auth/me`: current authenticated account.
- `GET /api/v1/meta/resources`: supported data resource names.
- `GET /api/v1/data/{resource}` and `GET /api/v1/data/{resource}/{id}`: authenticated reads.
- `POST /api/v1/data/{resource}` and `PUT /api/v1/data/{resource}/{id}`: authenticated writes for director/technician.
- `GET /health/live` and `GET /health/ready`: process and SQLite health.

The data API only accepts a fixed allowlist of domain tables; identifiers are never taken directly from user input. Writes are parameterized, transactional and accompanied by audit entries. Hard deletes are intentionally disabled to preserve custody and asset history.

## Integration status

This is an integrated application foundation, not yet a signed production release. The current branch implements the central API, local encrypted SQLite on the clients, offline custody replay, and attachment synchronization. Production acceptance still requires end-to-end UI coverage across roles and devices, a conflict policy stronger than generic timestamp-based merge for concurrent edits, tested database/attachment backup and restoration, clean install/upgrade acceptance, and real deployment behind HTTPS with strict CORS and firewall policy. Android and iOS distribution also require the owner's signing credentials.
