# Asset Flow backend foundation

This directory starts the ASP.NET Core / PostgreSQL backend for the Flutter clients.

## Local development

1. Set `ASSETFLOW_DB_PASSWORD` to a strong local password.
2. Start PostgreSQL: `docker compose -f infra/docker-compose.postgres.yml up -d`.
3. Set `ConnectionStrings__AssetFlow` to the matching connection string.
4. Run `dotnet run --project backend/src/AssetFlow.Api`.

Endpoints:
- `GET /health/live`: process liveness.
- `GET /health/ready`: PostgreSQL connectivity.

The current commit is a backend foundation, not a completed API. Domain tables and migrations, authentication/authorization, business endpoints, audit events, file storage, and Flutter repository integration must be implemented and tested before production use. Do not expose the development connection string or database port publicly.
