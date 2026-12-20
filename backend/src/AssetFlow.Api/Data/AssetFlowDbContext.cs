using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Data;

/// <summary>
/// Owns the shared SQLite connection for the ASP.NET Core API.
/// The SQL schema is versioned with embedded SQLite migrations so it stays
/// compatible with the Flutter app's v20 local data model.
/// </summary>
public sealed class AssetFlowDbContext(DbContextOptions<AssetFlowDbContext> options) : DbContext(options)
{
}
