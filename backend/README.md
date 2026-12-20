# Asset Flow — Flutter + ASP.NET Core + SQLite

The selected database engine is **SQLite**. There is no PostgreSQL service, Docker database container, Supabase, or Firebase dependency.

## Runtime layout

- Flutter clients: Windows desktop, Android, iOS and Web.
- ASP.NET Core / .NET 10: shared HTTP API.
- SQLite: the API's shared authoritative database file.
- Flutter retains its local SQLite database for the current offline-first Windows/mobile workflows. A client synchronization adapter is a separate integration step; the current UI still uses local repositories directly.

The API creates its database directory and SQLite file automatically. By default it uses the operating system's LocalApplicationData directory under `AssetFlow/data/asset-flow.db`. Override this with `ASSETFLOW_DB_PATH` or `Database:Path`.

## Run locally

Install the .NET 10 SDK, then:

```powershell
dotnet restore backend/src/AssetFlow.Api/AssetFlow.Api.csproj
dotnet run --project backend/src/AssetFlow.Api/AssetFlow.Api.csproj
```

The first successful startup applies the embedded v20-aligned schema migration and creates a durable `schema_migrations` history. The JWT signing key is generated once beside the database file and reused across restarts. Protect and back up both files together. You may supply `ASSETFLOW_JWT_SIGNING_KEY` (at least 32 UTF-8 bytes) to manage the signing key yourself.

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

This is a working server foundation, not a complete release. The Flutter app currently has a rich local-only schema (assets/devices, employees, custody documents, approvals, attachments, maintenance, stock, components/accessories, and network cabling). The server migration mirrors those tables. Full business workflows, approval application, admin user management, document signing/printing from server data, browser-compatible Flutter storage, and API/offline synchronization still need implementation and end-to-end testing before production rollout.
