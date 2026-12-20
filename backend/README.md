# Asset Flow — ASP.NET Core + SQLite backend

The selected database engine is **SQLite**. There is no PostgreSQL server, Docker database container, Supabase, or Firebase dependency.

## Local development

Requirements: .NET 10 SDK.

Run the API:

```powershell
dotnet restore backend/src/AssetFlow.Api/AssetFlow.Api.csproj
dotnet run --project backend/src/AssetFlow.Api/AssetFlow.Api.csproj
```

By default, the database file is created at:

- Windows: `%LOCALAPPDATA%\AssetFlow\data\asset-flow.db`
- Linux/macOS: the platform LocalApplicationData directory, falling back to the application directory if unavailable.

Set `ASSETFLOW_DB_PATH` to select an explicit database file path. Keep the database in a persistent, backed-up directory. Do not place it in a temporary folder or a read-only installation directory.

## Current API

- `GET /health/live`: process liveness.
- `GET /health/ready`: SQLite connectivity.
- `/openapi/v1.json` in Development: OpenAPI document.

SQLite schema migrations are embedded in the API assembly and applied transactionally, with a `schema_migrations` history table.

## Important scope notice

This is the first backend foundation only. It does not yet contain production authentication, role/permission enforcement, the complete business API, all existing local application tables, attachment storage, audit coverage, or the Flutter API integration. Do not expose this API to untrusted networks until authentication, authorization, transport security, and the full endpoint test suite are implemented.
