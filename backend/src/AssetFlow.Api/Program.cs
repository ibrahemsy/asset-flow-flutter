using AssetFlow.Api.Data;
using Microsoft.EntityFrameworkCore;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddProblemDetails();
builder.Services.AddOpenApi();
builder.Services.AddDbContext<AssetFlowDbContext>(options =>
    options.UseNpgsql(builder.Configuration.GetConnectionString("AssetFlow")
        ?? throw new InvalidOperationException("ConnectionStrings:AssetFlow is required.")));

var allowedOrigins = builder.Configuration.GetSection("Cors:AllowedOrigins").Get<string[]>() ?? [];
builder.Services.AddCors(options => options.AddDefaultPolicy(policy =>
{
    if (allowedOrigins.Length > 0) policy.WithOrigins(allowedOrigins).AllowAnyHeader().AllowAnyMethod();
}));

var app = builder.Build();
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
        return Results.Ok(new { status = "ready", database = "connected" });
    }
    catch (Exception)
    {
        return Results.Problem(title: "Database unavailable", statusCode: StatusCodes.Status503ServiceUnavailable);
    }
}).WithName("Readiness");

app.Run();

public partial class Program { }
