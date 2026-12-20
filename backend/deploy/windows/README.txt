ASSET FLOW API — WINDOWS x64 (SELF-CONTAINED)

Requirements:
- Windows 10/11 x64.
- No separate .NET runtime installation is required by this self-contained build.
- Flutter clients connect to this API; the server creates and uses a local SQLite database.

Start:
1. Extract this package to a permanent folder, for example C:\AssetFlow\Server.
2. Run Start-AssetFlow.ps1 from PowerShell.
3. Keep the PowerShell window open while the API is running.
4. The API listens only on http://127.0.0.1:5080 (loopback; not directly reachable from other devices).
5. The first administrator is created once through POST /api/v1/auth/bootstrap or the Flutter central-server setup workflow.

Data:
- data\asset-flow.db : authoritative SQLite database.
- data\asset-flow.jwt-key : automatically generated JWT signing key (created on first run).
- data\attachments\ : encrypted attachment files.
Back up the complete data folder together. Do not delete or replace the JWT key: existing API tokens depend on it.

Network and security:
- Do not publish the HTTP endpoint directly to the internet.
- When the PowerShell launcher asks for the Flutter Web origin, enter only the exact origin, such as https://assets.example.org (no path). Leave it blank only when no cross-origin Web client is used.
- For browser/mobile clients from other machines, configure a trusted HTTPS reverse proxy, TLS certificate and firewall. Set additional allowed origins in the server environment when needed. Do not use a wildcard for credentialed production deployments.
- The API is a development/deployment foundation. Review authentication, authorization, synchronization and operational security before production use.

Database:
- SQLite only. No PostgreSQL, SQL Server, Supabase, Firebase or Docker database service is required.
