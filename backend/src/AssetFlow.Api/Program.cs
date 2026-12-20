using System.Reflection;
using AssetFlow.Api.Data;
using Microsoft.EntityFrameworkCore;

var builder = WebApplication.CreateBuilder(args);

var configuredPath = Environment.GetEnvironmentVariable("ASSETFLOW_DB_PATH");
if (string.IsNullOrWhiteSpace(configuredPath))
    configuredPath = builder.Configuration["Database:Path"];
var defaultRoot = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
if (string.IsNullOrWhiteSpace(defaultRoot))
    defaultRoot = AppContext.BaseDirectory;
var databasePath = Path.GetFullPath(string.IsNullOrWhiteSpace(configuredPath)
    ? Path.Combine(defaultRoot, "AssetFlow", "data", "asset-flow.db")
    : configuredPath);
Directory.CreateDirectory(Path.GetDirectoryName(databasePath)!);

var connectionString = new Microsoft.Data.Sqlite.SqliteConnectionStringBuilder
{
    DataSource = databasePath,
    Mode = Microsoft.Data.Sqlite.SqliteOpenMode.ReadWriteCreate,
    Cache = Microsoft.Data.Sqlite.SqliteCacheMode.Shared,
    ForeignKeys = true,
    DefaultTimeout = 30
}.ToString();

builder.Services.AddProblemDetails();
builder.Services.AddOpenApi();
builder.Services.AddDbContext<AssetFlowDbContext>(options => options.UseSqlite(connectionString));

var allowedOrigins = builder.Configuration.GetSection("Cors:AllowedOrigins").Get<string[]>() ?? [];
builder.Services.AddCors(options => options.AddDefaultPolicy(policy =>
{
    if (allowedOrigins.Length > 0) policy.WithOrigins(allowedOrigins).AllowAnyHeader().AllowAnyMethod();
}));

var app = builder.Build();

await using (var scope = app.Services.CreateAsyncScope())
{
    var db = scope.ServiceProvider.GetRequiredService<AssetFlowDbContext>();
    await SqliteMigrationRunner.ApplyAsync(db.Database.GetDbConnection(), Assembly.GetExecutingAssembly());
}

app.UseExceptionHandler();
app.UseCors();
if (app.Environment.IsDevelopment()) app.MapOpenApi();

app.MapGet("/health/live", () => Results.Ok(new { status = "healthy", service = "asset-flow-api" }))
    .WithName("Liveness");
app.MapGet("/health/ready", async (AssetFlowDbContext db, CancellationToken cancellationToken) =>
{
    try
    {
        await db.Database.CanConnectAsync(cancellationToken);
        return Results.Ok(new { status = "ready", database = "sqlite" });
    }
    catch (Exception)
    {
        return Results.Problem(title: "Database unavailable", statusCode: StatusCodes.Status503ServiceUnavailable);
    }
}).WithName("Readiness");

app.Run();

public partial class Program { }
