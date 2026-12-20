using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using AssetFlow.Api.Data;
using AssetFlow.Api.Endpoints;
using AssetFlow.Api.Security;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;

var builder = WebApplication.CreateBuilder(args);

var configuredPath = Environment.GetEnvironmentVariable("ASSETFLOW_DB_PATH");
if (string.IsNullOrWhiteSpace(configuredPath))
    configuredPath = builder.Configuration["Database:Path"];

var localDataRoot = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
if (string.IsNullOrWhiteSpace(localDataRoot))
    localDataRoot = AppContext.BaseDirectory;
var databasePath = Path.GetFullPath(string.IsNullOrWhiteSpace(configuredPath)
    ? Path.Combine(localDataRoot, "AssetFlow", "data", "asset-flow.db")
    : configuredPath);
var databaseDirectory = Path.GetDirectoryName(databasePath)!;
Directory.CreateDirectory(databaseDirectory);

var sqliteConnectionString = new Microsoft.Data.Sqlite.SqliteConnectionStringBuilder
{
    DataSource = databasePath,
    Mode = Microsoft.Data.Sqlite.SqliteOpenMode.ReadWriteCreate,
    Cache = Microsoft.Data.Sqlite.SqliteCacheMode.Shared,
    ForeignKeys = true,
    Pooling = true,
    DefaultTimeout = 30
}.ToString();

builder.Services.AddProblemDetails();
builder.Services.AddOpenApi();
builder.Services.AddDbContext<AssetFlowDbContext>(options => options.UseSqlite(sqliteConnectionString));

var signingKey = JwtSigningKeyProvider.GetOrCreate(databaseDirectory);
var attachmentStorageDirectory = Environment.GetEnvironmentVariable("ASSETFLOW_ATTACHMENTS_DIR");
if (string.IsNullOrWhiteSpace(attachmentStorageDirectory))
    attachmentStorageDirectory = Path.Combine(databaseDirectory, "attachments");
attachmentStorageDirectory = Path.GetFullPath(attachmentStorageDirectory);
var attachmentEncryptionKey = HMACSHA256.HashData(
    signingKey, Encoding.UTF8.GetBytes("AssetFlow.AttachmentFiles.v1"));
var issuer = builder.Configuration["Jwt:Issuer"] ?? "AssetFlow.Api";
var audience = builder.Configuration["Jwt:Audience"] ?? "AssetFlow.Clients";
builder.Services.AddSingleton(_ => new JwtTokenIssuer(signingKey, builder.Configuration));
builder.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme)
    .AddJwtBearer(options =>
    {
        options.MapInboundClaims = false;
        options.TokenValidationParameters = new TokenValidationParameters
        {
            ValidateIssuer = true,
            ValidIssuer = issuer,
            ValidateAudience = true,
            ValidAudience = audience,
            ValidateIssuerSigningKey = true,
            IssuerSigningKey = new SymmetricSecurityKey(signingKey),
            ValidateLifetime = true,
            ClockSkew = TimeSpan.FromSeconds(30),
            NameClaimType = "name",
            RoleClaimType = "role"
        };
    });
builder.Services.AddAuthorization(options =>
{
    options.AddPolicy("Administrator", policy => policy.RequireRole("director"));
});

var allowedOrigins = builder.Configuration.GetSection("Cors:AllowedOrigins").Get<string[]>() ?? [];
builder.Services.AddCors(options => options.AddDefaultPolicy(policy =>
{
    if (allowedOrigins.Length > 0)
        policy.WithOrigins(allowedOrigins).AllowAnyHeader().AllowAnyMethod();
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
app.UseAuthentication();
app.UseAuthorization();

app.MapGet("/health/live", () =>
    Results.Ok(new { status = "healthy", service = "asset-flow-api" })).WithName("Liveness");

app.MapGet("/health/ready", async (AssetFlowDbContext db, CancellationToken cancellationToken) =>
{
    try
    {
        await db.Database.CanConnectAsync(cancellationToken);
        return Results.Ok(new { status = "ready", database = "sqlite", schemaVersion = 21 });
    }
    catch
    {
        return Results.Problem(title: "SQLite database unavailable",
            statusCode: StatusCodes.Status503ServiceUnavailable);
    }
}).WithName("Readiness");

app.MapAuthEndpoints();
app.MapUserEndpoints();
app.MapDataEndpoints();
app.MapApprovalEndpoints();
app.MapCustodyEndpoints();
app.MapNetworkCableEndpoints();
app.MapNetworkRouteSegmentEndpoints();
app.MapInventoryEndpoints();
app.MapEmployeeEndpoints();
app.MapAssetAccessoryEndpoints();
app.MapDeviceComponentEndpoints();
app.MapAttachmentEndpoints(attachmentStorageDirectory, attachmentEncryptionKey);

app.Run();

public partial class Program { }
