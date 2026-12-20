using System.Data.Common;
using System.Text.Json;
using AssetFlow.Api.Data;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class DeviceComponentEndpoints
{
    public static IEndpointRouteBuilder MapDeviceComponentEndpoints(this IEndpointRouteBuilder endpoints)
    {
        var group = endpoints.MapGroup("/api/v1/components").RequireAuthorization();
        group.MapGet("/", ListAsync);
        group.MapPost("/", RegisterAsync);
        group.MapGet("/{id}/history", HistoryAsync);
        group.MapPost("/{id}/actions", ApplyActionAsync);
        return endpoints;
    }

    private static async Task<IResult> RegisterAsync(
        RegisterComponentRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        if (string.IsNullOrWhiteSpace(request.DeviceId) ||
            string.IsNullOrWhiteSpace(request.Name) ||
            string.IsNullOrWhiteSpace(request.ComponentType))
            return Results.BadRequest(new { message = "DeviceId, Name and ComponentType are required." });

        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            if (connection is not SqliteConnection sqlite)
                return Results.Problem(title: "The configured database provider is not SQLite.", statusCode: 500);
            await using var tx = sqlite.BeginTransaction(deferred: false);
            try
            {
                var device = await ReadDeviceAsync(connection, tx, request.DeviceId, ct);
                if (device is null)
                    return await Rollback(tx, Results.NotFound(new { message = "Target device not found." }));
                var id = string.IsNullOrWhiteSpace(request.Id) ? Guid.NewGuid().ToString("D") : request.Id.Trim();
                var number = string.IsNullOrWhiteSpace(request.ComponentNumber)
                    ? "CMP-" + Guid.NewGuid().ToString("N")[..10].ToUpperInvariant()
                    : request.ComponentNumber.Trim();
                var now = DateTimeOffset.UtcNow;
                var status = request.InitialStatus == "in_stock" ? "in_stock" : "installed";
                var installedAt = status == "installed" ? now.ToString("O") : null;
                await ExecuteAsync(connection, tx, """
                    INSERT INTO device_components
                    (id,component_number,device_id,component_type,name,manufacturer,model,serial_number,part_number,
                     specifications_json,condition,status,installed_at,removed_at,created_at,updated_at)
                    VALUES($id,$number,$device,$type,$name,$manufacturer,$model,$serial,$part,
                     $specifications,$condition,$status,$installed,NULL,$created,$updated);
                    """, ct,
                    ("$id", id), ("$number", number), ("$device", request.DeviceId),
                    ("$type", request.ComponentType.Trim()), ("$name", request.Name.Trim()),
                    ("$manufacturer", request.Manufacturer), ("$model", request.Model),
                    ("$serial", request.SerialNumber), ("$part", request.PartNumber),
                    ("$specifications", JsonSerializer.Serialize(request.Specifications ?? new Dictionary<string, object?>())),
                    ("$condition", request.Condition ?? "سليم"), ("$status", status),
                    ("$installed", installedAt), ("$created", now.ToString("O")), ("$updated", now.ToString("O")));

                await InsertMovementAsync(connection, tx, id, request.DeviceId, "register",
                    null, status, request.Reason ?? "Register component", context, now, ct);
                await AuditAsync(connection, tx, context, id, "register_component",
                    new { componentNumber = number, request.DeviceId, status }, now, ct);
                await tx.CommitAsync(ct);
                return Results.Created("/api/v1/components/" + id, new { id, componentNumber = number, status });
            }
            catch (SqliteException error)
            {
                await tx.RollbackAsync(ct);
                return error.SqliteErrorCode == 19
                    ? Results.Conflict(new { message = "Component number or serial number already exists, or violates a reference rule." })
                    : Results.Problem(title: "Component registration failed.", statusCode: 500);
            }
            catch
            {
                await tx.RollbackAsync(ct);
                throw;
            }
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> ApplyActionAsync(
        string id, ComponentActionRequest request, HttpContext context,
        AssetFlowDbContext db, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        if (string.IsNullOrWhiteSpace(request.Reason))
            return Results.BadRequest(new { message = "Reason is required." });
        var action = request.Action.Trim().ToLowerInvariant();
        if (action is not ("install" or "remove" or "replace" or "repair" or "condition_update" or "retire"))
            return Results.BadRequest(new { message = "Unsupported component action." });

        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            if (connection is not SqliteConnection sqlite)
                return Results.Problem(title: "The configured database provider is not SQLite.", statusCode: 500);
            await using var tx = sqlite.BeginTransaction(deferred: false);
            try
            {
                var current = await ReadComponentAsync(connection, tx, id, ct);
                if (current is null) return await Rollback(tx, Results.NotFound());
                if (current.Status == "retired")
                    return await Rollback(tx, Results.Conflict(new { message = "Retired components are immutable." }));

                var now = DateTimeOffset.UtcNow;
                var relatedId = request.ReplacementComponentId;
                ComponentRecord? replacement = null;
                string targetDeviceId = current.DeviceId;

                if (action == "install")
                {
                    if (current.Status is not ("in_stock" or "removed"))
                        return await Rollback(tx, Results.Conflict(new { message = "Only an in-stock or removed component can be installed." }));
                    if (string.IsNullOrWhiteSpace(request.DeviceId))
                        return await Rollback(tx, Results.BadRequest(new { message = "DeviceId is required for installation." }));
                    if (await ReadDeviceAsync(connection, tx, request.DeviceId, ct) is null)
                        return await Rollback(tx, Results.NotFound(new { message = "Target device not found." }));
                    targetDeviceId = request.DeviceId;
                }
                else if (action == "remove" && current.Status != "installed")
                {
                    return await Rollback(tx, Results.Conflict(new { message = "Only an installed component can be removed." }));
                }
                else if (action == "replace")
                {
                    if (current.Status != "installed" || string.IsNullOrWhiteSpace(relatedId))
                        return await Rollback(tx, Results.BadRequest(new { message = "Replacement requires an installed component and replacement component id." }));
                    replacement = await ReadComponentAsync(connection, tx, relatedId, ct);
                    if (replacement is null || replacement.Status is not ("in_stock" or "removed"))
                        return await Rollback(tx, Results.Conflict(new { message = "Replacement component is not available." }));
                    targetDeviceId = current.DeviceId;
                }
                else if (action == "repair")
                {
                    if (current.Status is not ("removed" or "in_stock" or "maintenance" or "damaged"))
                        return await Rollback(tx, Results.Conflict(new { message = "Remove the component from service before recording repair." }));
                }

                if (action == "install")
                {
                    await ExecuteAsync(connection, tx, """
                        UPDATE device_components SET device_id=$device,status='installed',condition=$condition,
                          installed_at=$installed,removed_at=NULL,updated_at=$updated WHERE id=$id;
                        """, ct,
                        ("$device", targetDeviceId), ("$condition", request.Condition ?? current.Condition),
                        ("$installed", now.ToString("O")), ("$updated", now.ToString("O")), ("$id", id));
                    await InsertMovementAsync(connection, tx, id, targetDeviceId, "install",
                        current.Status, "installed", request.Reason, context, now, ct, relatedId);
                }
                else if (action == "remove")
                {
                    await ExecuteAsync(connection, tx,
                        "UPDATE device_components SET status='removed',removed_at=$removed,updated_at=$updated WHERE id=$id;",
                        ct, ("$removed", now.ToString("O")), ("$updated", now.ToString("O")), ("$id", id));
                    await InsertMovementAsync(connection, tx, id, current.DeviceId, "remove",
                        "installed", "removed", request.Reason, context, now, ct);
                }
                else if (action == "replace")
                {
                    await ExecuteAsync(connection, tx,
                        "UPDATE device_components SET status='removed',removed_at=$removed,updated_at=$updated WHERE id=$id;",
                        ct, ("$removed", now.ToString("O")), ("$updated", now.ToString("O")), ("$id", current.Id));
                    await ExecuteAsync(connection, tx, """
                        UPDATE device_components SET device_id=$device,status='installed',
                          condition=$condition,installed_at=$installed,removed_at=NULL,updated_at=$updated WHERE id=$id;
                        """, ct, ("$device", targetDeviceId), ("$condition", request.Condition ?? replacement!.Condition),
                        ("$installed", now.ToString("O")), ("$updated", now.ToString("O")), ("$id", replacement!.Id));
                    await InsertMovementAsync(connection, tx, current.Id, targetDeviceId, "replace",
                        "installed", "removed", request.Reason, context, now, ct, replacement.Id);
                    await InsertMovementAsync(connection, tx, replacement!.Id, targetDeviceId, "replace",
                        replacement.Status, "installed", request.Reason, context, now, ct, current.Id);
                }
                else
                {
                    var newStatus = action switch
                    {
                        "repair" => "in_stock",
                        "retire" => "retired",
                        _ => current.Status
                    };
                    var newCondition = request.Condition ?? (action == "repair" ? "سليم" : current.Condition);
                    await ExecuteAsync(connection, tx,
                        "UPDATE device_components SET status=$status,condition=$condition,removed_at=$removed,updated_at=$updated WHERE id=$id;",
                        ct, ("$status", newStatus), ("$condition", newCondition),
                        ("$removed", action == "retire" && current.Status == "installed" ? now.ToString("O") : current.RemovedAt),
                        ("$updated", now.ToString("O")), ("$id", id));
                    var movementType = action switch
                    {
                        "repair" => "repair",
                        "retire" => "retire",
                        _ => "condition_update"
                    };
                    await InsertMovementAsync(connection, tx, id, current.DeviceId, movementType,
                        current.Status, newStatus, request.Reason, context, now, ct);
                }

                await AuditAsync(connection, tx, context, id, "component_" + action,
                    new { request.Reason, request.Condition, request.DeviceId, request.ReplacementComponentId, targetDeviceId }, now, ct);
                await tx.CommitAsync(ct);
                return Results.Ok(new { componentId = id, action, relatedComponentId = replacement?.Id, deviceId = targetDeviceId });
            }
            catch (SqliteException error)
            {
                await tx.RollbackAsync(ct);
                return error.SqliteErrorCode == 19
                    ? Results.Conflict(new { message = "Component serial or reference data conflicts with an existing record." })
                    : Results.Problem(title: "Component transaction failed.", statusCode: 500);
            }
            catch
            {
                await tx.RollbackAsync(ct);
                throw;
            }
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> ListAsync(
        string? deviceId, string? status, int? limit, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT * FROM device_components
                WHERE ($device IS NULL OR device_id=$device)
                  AND ($status IS NULL OR status=$status)
                ORDER BY component_type,name COLLATE NOCASE LIMIT $limit;
                """;
            Add(command, "$device", deviceId);
            Add(command, "$status", status);
            Add(command, "$limit", Math.Clamp(limit ?? 200, 1, 1000));
            return Results.Ok(await ReadRowsAsync(command, ct));
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> HistoryAsync(string id, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = "SELECT * FROM device_component_movements WHERE component_id=$id ORDER BY created_at;";
            Add(command, "$id", id);
            return Results.Ok(await ReadRowsAsync(command, ct));
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<ComponentRecord?> ReadComponentAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = """
            SELECT id,component_number,device_id,condition,status,removed_at
            FROM device_components WHERE id=$id;
            """;
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new ComponentRecord(reader.GetString(0), reader.GetString(1), reader.GetString(2),
                reader.GetString(3), reader.GetString(4), reader.IsDBNull(5) ? null : reader.GetString(5))
            : null;
    }

    private static async Task<string?> ReadDeviceAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = "SELECT id FROM devices WHERE id=$id;";
        Add(command, "$id", id);
        return await command.ExecuteScalarAsync(ct) as string;
    }

    private static async Task InsertMovementAsync(
        DbConnection c, DbTransaction tx, string componentId, string deviceId,
        string type, string? fromStatus, string? toStatus, string reason,
        HttpContext context, DateTimeOffset now, CancellationToken ct, string? relatedId = null)
    {
        await ExecuteAsync(c, tx, """
            INSERT INTO device_component_movements
            (id,movement_number,component_id,device_id,movement_type,from_status,to_status,reason,
             actor_id,actor_username,related_component_id,data_json,created_at)
            VALUES($id,$number,$component,$device,$type,$from,$to,$reason,$actor,$username,$related,$data,$created);
            """, ct, ("$id", Guid.NewGuid().ToString("D")),
            ("$number", "CMP-" + Guid.NewGuid().ToString("N")[..8].ToUpperInvariant()),
            ("$component", componentId), ("$device", deviceId), ("$type", type),
            ("$from", fromStatus), ("$to", toStatus), ("$reason", reason),
            ("$actor", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"),
            ("$related", relatedId), ("$data", "{}"), ("$created", now.ToString("O")));
    }

    private static async Task AuditAsync(
        DbConnection c, DbTransaction tx, HttpContext context, string id,
        string action, object details, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            INSERT INTO audit_logs(id,user_id,username,action,entity_type,entity_id,details_json,created_at)
            VALUES($id,$user,$username,$action,'device_components',$entity,$details,$created);
            """, ct, ("$id", Guid.NewGuid().ToString("D")),
            ("$user", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"),
            ("$action", action), ("$entity", id),
            ("$details", JsonSerializer.Serialize(details)), ("$created", now.ToString("O")));
    }

    private static async Task<int> ExecuteAsync(
        DbConnection c, DbTransaction tx, string sql, CancellationToken ct,
        params (string Name, object? Value)[] values)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = sql;
        foreach (var (name, value) in values) Add(command, name, value);
        return await command.ExecuteNonQueryAsync(ct);
    }

    private static async Task<List<Dictionary<string, object?>>> ReadRowsAsync(DbCommand command, CancellationToken ct)
    {
        await using var reader = await command.ExecuteReaderAsync(ct);
        var rows = new List<Dictionary<string, object?>>();
        while (await reader.ReadAsync(ct))
        {
            var row = new Dictionary<string, object?>();
            for (var i = 0; i < reader.FieldCount; i++)
                row[reader.GetName(i)] = reader.IsDBNull(i) ? null : reader.GetValue(i);
            rows.Add(row);
        }
        return rows;
    }

    private static void Add(DbCommand command, string name, object? value)
    {
        var parameter = command.CreateParameter();
        parameter.ParameterName = name;
        parameter.Value = value ?? DBNull.Value;
        command.Parameters.Add(parameter);
    }

    private static async Task<IResult> Rollback(SqliteTransaction tx, IResult result)
    {
        await tx.RollbackAsync();
        return result;
    }

    private static bool CanWrite(HttpContext context) =>
        context.User.IsInRole("director") || context.User.IsInRole("technician");

    private sealed record ComponentRecord(string Id, string Number, string DeviceId,
        string Condition, string Status, string? RemovedAt);
}

public sealed record RegisterComponentRequest(
    string DeviceId, string ComponentType, string Name,
    string? ComponentNumber, string? Manufacturer, string? Model,
    string? SerialNumber, string? PartNumber, string? Condition,
    string? InitialStatus, Dictionary<string, object?>? Specifications, string? Reason,
    string? Id = null);

public sealed record ComponentActionRequest(
    string Action, string? DeviceId, string? ReplacementComponentId,
    string? Condition, string Reason);
