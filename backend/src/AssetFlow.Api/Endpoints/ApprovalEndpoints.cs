using System.Data.Common;
using System.Text.Json;
using AssetFlow.Api.Data;

using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class ApprovalEndpoints
{
    public static IEndpointRouteBuilder MapApprovalEndpoints(this IEndpointRouteBuilder endpoints)
    {
        var group = endpoints.MapGroup("/api/v1/approvals").RequireAuthorization();
        group.MapGet("/", ListAsync);
        group.MapPost("/", CreateAsync);
        group.MapPost("/{id}/review", ReviewAsync).RequireAuthorization("Administrator");
        return endpoints;
    }

    private static async Task<IResult> ListAsync(
        int? limit, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = "SELECT * FROM pending_requests ORDER BY created_at DESC LIMIT $limit;";
            Add(command, "$limit", Math.Clamp(limit ?? 100, 1, 500));
            await using var reader = await command.ExecuteReaderAsync(ct);
            var rows = new List<Dictionary<string, object?>>();
            while (await reader.ReadAsync(ct))
            {
                var row = new Dictionary<string, object?>();
                for (var i = 0; i < reader.FieldCount; i++)
                    row[reader.GetName(i)] = reader.IsDBNull(i) ? null : reader.GetValue(i);
                rows.Add(row);
            }
            return Results.Ok(rows);
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> CreateAsync(
        CreateApprovalRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        if (context.User.IsInRole("viewer")) return Results.Forbid();
        if (string.IsNullOrWhiteSpace(request.RequestType) || string.IsNullOrWhiteSpace(request.EntityType))
            return Results.BadRequest(new { message = "requestType and entityType are required." });
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var tx = await connection.BeginTransactionAsync(ct);
            var id = Guid.NewGuid().ToString("D");
            var now = DateTimeOffset.UtcNow.ToString("O");
            await using var insert = connection.CreateCommand();
            insert.Transaction = tx;
            insert.CommandText = """
                INSERT INTO pending_requests(id,request_type,entity_type,entity_id,requested_by,status,
                  reviewed_by,reviewed_at,data_json,created_at)
                VALUES($id,$type,$entityType,$entityId,$requester,'pending',NULL,NULL,$data,$created);
                """;
            Add(insert, "$id", id);
            Add(insert, "$type", request.RequestType.Trim());
            Add(insert, "$entityType", request.EntityType.Trim());
            Add(insert, "$entityId", request.EntityId);
            Add(insert, "$requester", context.User.Identity?.Name ?? "unknown");
            Add(insert, "$data", request.Data.ValueKind == JsonValueKind.Undefined ? "{}" : request.Data.GetRawText());
            Add(insert, "$created", now);
            await insert.ExecuteNonQueryAsync(ct);
            await AuditAsync(connection, tx, context, "create_approval_request", id, new { request.RequestType, request.EntityType, request.EntityId }, ct);
            await tx.CommitAsync(ct);
            return Results.Created($"/api/v1/approvals/{id}", new { id, status = "pending" });
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> ReviewAsync(
        string id, ReviewApprovalRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        var decision = request.Decision.Trim().ToLowerInvariant();
        if (decision is not ("approved" or "rejected"))
            return Results.BadRequest(new { message = "Decision must be approved or rejected." });

        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var tx = await connection.BeginTransactionAsync(ct);
            await using var check = connection.CreateCommand();
            check.Transaction = tx;
            check.CommandText = "SELECT status FROM pending_requests WHERE id=$id;";
            Add(check, "$id", id);
            var status = await check.ExecuteScalarAsync(ct) as string;
            if (status is null) return Results.NotFound();
            if (status != "pending") return Results.Conflict(new { message = "This request has already been reviewed." });

            var now = DateTimeOffset.UtcNow.ToString("O");
            await using var update = connection.CreateCommand();
            update.Transaction = tx;
            update.CommandText = "UPDATE pending_requests SET status=$status,reviewed_by=$reviewer,reviewed_at=$now WHERE id=$id AND status='pending';";
            Add(update, "$status", decision);
            Add(update, "$reviewer", context.User.Identity?.Name ?? "unknown");
            Add(update, "$now", now);
            Add(update, "$id", id);
            if (await update.ExecuteNonQueryAsync(ct) != 1)
            {
                await tx.RollbackAsync(ct);
                return Results.Conflict(new { message = "The request changed while being reviewed." });
            }
            await AuditAsync(connection, tx, context, "review_approval_request", id,
                new { decision, reason = request.Reason }, ct);
            await tx.CommitAsync(ct);
            return Results.Ok(new { id, status = decision, reviewedAt = now });
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task AuditAsync(DbConnection connection, DbTransaction tx, HttpContext context,
        string action, string entityId, object details, CancellationToken ct)
    {
        await using var cmd = connection.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = """
            INSERT INTO audit_logs(id,user_id,username,action,entity_type,entity_id,details_json,created_at)
            VALUES($id,$user,$username,$action,'pending_requests',$entity,$details,$created);
            """;
        Add(cmd, "$id", Guid.NewGuid().ToString("D"));
        Add(cmd, "$user", context.User.FindFirst("sub")?.Value);
        Add(cmd, "$username", context.User.Identity?.Name ?? "unknown");
        Add(cmd, "$action", action);
        Add(cmd, "$entity", entityId);
        Add(cmd, "$details", JsonSerializer.Serialize(details));
        Add(cmd, "$created", DateTimeOffset.UtcNow.ToString("O"));
        await cmd.ExecuteNonQueryAsync(ct);
    }

    private static void Add(DbCommand command, string name, object? value)
    {
        var parameter = command.CreateParameter();
        parameter.ParameterName = name;
        parameter.Value = value ?? DBNull.Value;
        command.Parameters.Add(parameter);
    }
}

public sealed record CreateApprovalRequest(string RequestType, string EntityType, string? EntityId, JsonElement Data);
public sealed record ReviewApprovalRequest(string Decision, string? Reason);
