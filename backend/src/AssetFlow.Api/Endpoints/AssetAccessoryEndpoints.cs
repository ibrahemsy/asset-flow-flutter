using System.Data.Common;
using System.Text.Json;
using AssetFlow.Api.Data;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class AssetAccessoryEndpoints
{
    public static IEndpointRouteBuilder MapAssetAccessoryEndpoints(this IEndpointRouteBuilder endpoints)
    {
        var group = endpoints.MapGroup("/api/v1/accessories").RequireAuthorization();
        group.MapGet("/", ListAsync);
        group.MapGet("/{id}/history", HistoryAsync);
        group.MapPost("/{id}/actions", ApplyActionAsync);
        return endpoints;
    }

    private static async Task<IResult> ApplyActionAsync(
        string id, AccessoryActionRequest request, HttpContext context,
        AssetFlowDbContext db, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        if (string.IsNullOrWhiteSpace(request.Reason))
            return Results.BadRequest(new { message = "Reason is required for every accessory movement." });

        var action = request.Action.Trim().ToLowerInvariant();
        if (action is not ("attach" or "detach" or "issue_to_employee" or "return_to_warehouse" or "maintenance" or "condition_update" or "retire" or "replace"))
            return Results.BadRequest(new { message = "Unsupported accessory action." });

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
                var current = await ReadAccessoryAsync(connection, tx, id, ct);
                if (current is null) return await Rollback(tx, Results.NotFound());
                if (current.Status == "retired" && action != "condition_update")
                    return await Rollback(tx, Results.Conflict(new { message = "A retired accessory cannot be moved." }));

                var now = DateTimeOffset.UtcNow;
                var actorId = context.User.FindFirst("sub")?.Value;
                var actorName = context.User.Identity?.Name ?? "unknown";
                AccessoryRecord? replacement = null;
                AccessoryTarget? targetDevice = null;
                AccessoryEmployee? targetEmployee = null;
                AccessoryWarehouse? targetWarehouse = null;

                if (action is "attach")
                {
                    if (current.Status != "available" || !string.IsNullOrWhiteSpace(current.DeviceId))
                        return await Rollback(tx, Results.Conflict(new { message = "Only an available, unattached accessory can be attached." }));
                    targetDevice = string.IsNullOrWhiteSpace(request.DeviceId) ? null :
                        await ReadDeviceAsync(connection, tx, request.DeviceId, ct);
                    if (targetDevice is null)
                        return await Rollback(tx, Results.NotFound(new { message = "Target device not found." }));
                    if (IsUnavailableDevice(targetDevice.Status))
                        return await Rollback(tx, Results.Conflict(new { message = "Cannot attach an accessory to a retired or unavailable device." }));
                }
                else if (action is "detach")
                {
                    if (current.Status != "attached" || string.IsNullOrWhiteSpace(current.DeviceId))
                        return await Rollback(tx, Results.Conflict(new { message = "Accessory is not currently attached to a device." }));
                }
                else if (action is "issue_to_employee")
                {
                    if (current.Status != "available" || !string.IsNullOrWhiteSpace(current.DeviceId))
                        return await Rollback(tx, Results.Conflict(new { message = "Only an available, unattached accessory can be issued to an employee." }));
                    targetEmployee = string.IsNullOrWhiteSpace(request.EmployeeId) ? null :
                        await ReadEmployeeAsync(connection, tx, request.EmployeeId, ct);
                    if (targetEmployee is null || !targetEmployee.IsActive)
                        return await Rollback(tx, Results.NotFound(new { message = "Active target employee not found." }));
                }
                else if (action is "return_to_warehouse")
                {
                    targetWarehouse = string.IsNullOrWhiteSpace(request.WarehouseId) ? null :
                        await ReadWarehouseAsync(connection, tx, request.WarehouseId, ct);
                    if (targetWarehouse is null || !targetWarehouse.IsActive)
                        return await Rollback(tx, Results.NotFound(new { message = "Active destination warehouse not found." }));
                }
                else if (action is "replace")
                {
                    if (current.Status != "attached" || string.IsNullOrWhiteSpace(current.DeviceId) ||
                        string.IsNullOrWhiteSpace(request.ReplacementAccessoryId))
                        return await Rollback(tx, Results.BadRequest(new { message = "Replacement requires an attached old accessory and a replacement accessory id." }));
                    replacement = await ReadAccessoryAsync(connection, tx, request.ReplacementAccessoryId, ct);
                    if (replacement is null || replacement.Status != "available" ||
                        !string.IsNullOrWhiteSpace(replacement.DeviceId))
                        return await Rollback(tx, Results.Conflict(new { message = "Replacement accessory is not available." }));
                    targetDevice = await ReadDeviceAsync(connection, tx, current.DeviceId, ct);
                    if (targetDevice is null)
                        return await Rollback(tx, Results.NotFound(new { message = "The device currently holding the old accessory no longer exists." }));
                }
                else if (action is "maintenance" or "condition_update")
                {
                    if (string.IsNullOrWhiteSpace(request.Condition))
                        return await Rollback(tx, Results.BadRequest(new { message = "Condition is required for this action." }));
                    if (action == "maintenance" && request.Condition != "maintenance")
                        return await Rollback(tx, Results.BadRequest(new { message = "Maintenance action must set condition to maintenance." }));
                    if (current.Status == "attached" &&
                        (action == "maintenance" || request.Condition is "maintenance" or "damaged"))
                        return await Rollback(tx, Results.Conflict(new { message = "Detach the accessory before marking it damaged or sending it to maintenance." }));
                }
                else if (action == "retire" && current.Status == "attached")
                {
                    return await Rollback(tx, Results.Conflict(new { message = "Detach the accessory before retiring it." }));
                }

                if (action == "attach")
                {
                    await UpdateAccessoryAsync(connection, tx, current.Id, "attached",
                        targetDevice!.Id, targetDevice.AssignedEmployeeName, targetDevice.AssignedEmployeeId,
                        null, request.Condition ?? current.Condition, now, ct);
                    await InsertMovementAsync(connection, tx, current.Id, "attach",
                        null, targetDevice.Id, current.AssignedEmployee, targetDevice.AssignedEmployeeName,
                        null, targetDevice.AssignedEmployeeId, null, null,
                        request.Condition ?? current.Condition, request.Reason, actorId, actorName, now, ct);
                }
                else if (action == "detach")
                {
                    await UpdateAccessoryAsync(connection, tx, current.Id, "available",
                        null, null, null, current.WarehouseId, request.Condition ?? current.Condition, now, ct);
                    await InsertMovementAsync(connection, tx, current.Id, "detach",
                        current.DeviceId, null, current.AssignedEmployee, null,
                        current.AssignedEmployeeId, null, current.WarehouseId, null,
                        request.Condition ?? current.Condition, request.Reason, actorId, actorName, now, ct);
                }
                else if (action == "issue_to_employee")
                {
                    await UpdateAccessoryAsync(connection, tx, current.Id, "available", null,
                        targetEmployee!.Name, targetEmployee.Id, null,
                        request.Condition ?? current.Condition, now, ct);
                    await InsertMovementAsync(connection, tx, current.Id, "issue_to_employee",
                        null, null, current.AssignedEmployee, targetEmployee.Name,
                        current.AssignedEmployeeId, targetEmployee.Id, current.WarehouseId, null,
                        request.Condition ?? current.Condition, request.Reason, actorId, actorName, now, ct);
                }
                else if (action == "return_to_warehouse")
                {
                    await UpdateAccessoryAsync(connection, tx, current.Id, "available", null,
                        null, null, targetWarehouse!.Id, request.Condition ?? current.Condition, now, ct);
                    await InsertMovementAsync(connection, tx, current.Id, "return_to_warehouse",
                        current.DeviceId, null, current.AssignedEmployee, null,
                        current.AssignedEmployeeId, null, targetWarehouse.Id, null,
                        request.Condition ?? current.Condition, request.Reason, actorId, actorName, now, ct);
                }
                else if (action == "replace")
                {
                    await UpdateAccessoryAsync(connection, tx, current.Id, "available", null,
                        null, null, null, current.Condition, now, ct);
                    await UpdateAccessoryAsync(connection, tx, replacement!.Id, "attached",
                        targetDevice!.Id, targetDevice.AssignedEmployeeName, targetDevice.AssignedEmployeeId,
                        null, request.Condition ?? replacement.Condition, now, ct);
                    await InsertMovementAsync(connection, tx, current.Id, "replace",
                        targetDevice.Id, null, current.AssignedEmployee, targetDevice.AssignedEmployeeName,
                        current.AssignedEmployeeId, targetDevice.AssignedEmployeeId, null, replacement.Id,
                        current.Condition, request.Reason, actorId, actorName, now, ct);
                    await InsertMovementAsync(connection, tx, replacement.Id, "replace",
                        null, targetDevice.Id, null, targetDevice.AssignedEmployeeName,
                        null, targetDevice.AssignedEmployeeId, null, current.Id,
                        request.Condition ?? replacement.Condition, request.Reason, actorId, actorName, now, ct);
                }
                else
                {
                    var newStatus = action == "retire" ? "retired" :
                        action == "maintenance" ? "maintenance" :
                        request.Condition switch
                        {
                            "damaged" => "damaged",
                            "maintenance" => "maintenance",
                            _ => current.Status == "attached" ? "attached" : "available"
                        };
                    await UpdateAccessoryAsync(connection, tx, current.Id, newStatus,
                        current.DeviceId, current.AssignedEmployee, current.AssignedEmployeeId,
                        current.WarehouseId, request.Condition ?? current.Condition, now, ct);
                    await InsertMovementAsync(connection, tx, current.Id,
                        action == "retire" ? "retire" : action == "maintenance" ? "maintenance" : "condition_update",
                        current.DeviceId, current.DeviceId, current.AssignedEmployee, current.AssignedEmployee,
                        current.AssignedEmployeeId, current.AssignedEmployeeId, current.WarehouseId, null,
                        request.Condition ?? current.Condition, request.Reason, actorId, actorName, now, ct);
                }

                await InsertAuditAsync(connection, tx, context, current.Id, action,
                    new { request.Reason, request.Condition, request.DeviceId, request.EmployeeId, request.WarehouseId, request.ReplacementAccessoryId },
                    now, ct);
                await tx.CommitAsync(ct);
                return Results.Ok(new
                {
                    accessoryId = current.Id, action, status = action == "replace" ? "available" :
                        action == "retire" ? "retired" :
                        action == "maintenance" ? "maintenance" :
                        action == "attach" ? "attached" : "available",
                    replacementAccessoryId = replacement?.Id,
                    deviceId = targetDevice?.Id,
                    employeeId = targetEmployee?.Id,
                    warehouseId = targetWarehouse?.Id
                });
            }
            catch (AccessoryReferenceException error)
            {
                await tx.RollbackAsync(ct);
                var includeDiagnostic = context.RequestServices.GetRequiredService<IHostEnvironment>().IsDevelopment();
                return Results.Conflict(new
                {
                    message = "Accessory movement references an entity that does not exist.",
                    diagnostic = includeDiagnostic ? error.Message : null
                });
            }
            catch (SqliteException error)
            {
                await tx.RollbackAsync(ct);
                var includeDiagnostic = context.RequestServices.GetRequiredService<IHostEnvironment>().IsDevelopment();
                return error.SqliteErrorCode == 19
                    ? Results.Conflict(new
                    {
                        message = "The accessory action violates a data integrity rule.",
                        diagnostic = includeDiagnostic ? error.Message : null
                    })
                    : Results.Problem(title: "Accessory transaction failed.", statusCode: 500);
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
        string? status, string? deviceId, string? employeeId, int? limit,
        AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT * FROM asset_accessories
                WHERE ($status IS NULL OR status=$status)
                  AND ($device IS NULL OR device_id=$device)
                  AND ($employee IS NULL OR assigned_employee_id=$employee)
                ORDER BY name COLLATE NOCASE LIMIT $limit;
                """;
            Add(command, "$status", status);
            Add(command, "$device", deviceId);
            Add(command, "$employee", employeeId);
            Add(command, "$limit", Math.Clamp(limit ?? 200, 1, 1000));
            return Results.Ok(await ReadRowsAsync(command, ct));
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> HistoryAsync(
        string id, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var exists = connection.CreateCommand();
            exists.CommandText = "SELECT 1 FROM asset_accessories WHERE id=$id;";
            Add(exists, "$id", id);
            if (await exists.ExecuteScalarAsync(ct) is null) return Results.NotFound();

            await using var history = connection.CreateCommand();
            history.CommandText = "SELECT * FROM accessory_movements WHERE accessory_id=$id ORDER BY created_at;";
            Add(history, "$id", id);
            return Results.Ok(await ReadRowsAsync(history, ct));
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<AccessoryRecord?> ReadAccessoryAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = """
            SELECT id,status,device_id,assigned_employee,assigned_employee_id,warehouse_id,condition
            FROM asset_accessories WHERE id=$id;
            """;
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new AccessoryRecord(reader.GetString(0), reader.GetString(1),
                Nullable(reader, 2), Nullable(reader, 3), Nullable(reader, 4),
                Nullable(reader, 5), Nullable(reader, 6) ?? "سليم")
            : null;
    }

    private static async Task<AccessoryTarget?> ReadDeviceAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = "SELECT id,status,assigned_employee,assigned_employee_id FROM devices WHERE id=$id;";
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new AccessoryTarget(reader.GetString(0), Nullable(reader, 1),
                Nullable(reader, 2), Nullable(reader, 3))
            : null;
    }

    private static async Task<AccessoryEmployee?> ReadEmployeeAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = "SELECT id,full_name,status FROM employees WHERE id=$id;";
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new AccessoryEmployee(reader.GetString(0), reader.GetString(1),
                reader.GetString(2).Equals("active", StringComparison.OrdinalIgnoreCase))
            : null;
    }

    private static async Task<AccessoryWarehouse?> ReadWarehouseAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = "SELECT id,is_active FROM warehouses WHERE id=$id;";
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new AccessoryWarehouse(reader.GetString(0), reader.GetInt64(1) == 1)
            : null;
    }

    private static async Task UpdateAccessoryAsync(
        DbConnection c, DbTransaction tx, string id, string status,
        string? deviceId, string? employeeName, string? employeeId, string? warehouseId,
        string condition, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            UPDATE asset_accessories SET status=$status,device_id=$device,assigned_employee=$employee,
              assigned_employee_id=$employeeId,warehouse_id=$warehouse,condition=$condition,updated_at=$updated
            WHERE id=$id;
            """, ct, ("$status", status), ("$device", deviceId), ("$employee", employeeName),
            ("$employeeId", employeeId), ("$warehouse", warehouseId), ("$condition", condition),
            ("$updated", now.ToString("O")), ("$id", id));
    }

    private static async Task ValidateMovementReferencesAsync(
        DbConnection c, DbTransaction tx,
        string accessoryId, string? fromDeviceId, string? toDeviceId,
        string? fromEmployeeId, string? toEmployeeId, string? warehouseId, string? actorId,
        CancellationToken ct)
    {
        await RequireReferenceAsync(c, tx, "asset_accessories", "id", accessoryId, ct);
        await RequireReferenceAsync(c, tx, "devices", "id", fromDeviceId, ct);
        await RequireReferenceAsync(c, tx, "devices", "id", toDeviceId, ct);
        await RequireReferenceAsync(c, tx, "employees", "id", fromEmployeeId, ct);
        await RequireReferenceAsync(c, tx, "employees", "id", toEmployeeId, ct);
        await RequireReferenceAsync(c, tx, "warehouses", "id", warehouseId, ct);
        await RequireReferenceAsync(c, tx, "app_users", "id", actorId, ct);
    }

    private static async Task RequireReferenceAsync(
        DbConnection c, DbTransaction tx, string table, string column, string? value,
        CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(value)) return;
        var allowed = table is "asset_accessories" or "devices" or "employees" or "warehouses" or "app_users";
        if (!allowed) throw new InvalidOperationException("Unexpected foreign-key table.");
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = $"SELECT 1 FROM \"{table}\" WHERE \"{column}\"=$id LIMIT 1;";
        Add(command, "$id", value);
        if (await command.ExecuteScalarAsync(ct) is null)
            throw new AccessoryReferenceException($"Missing {table}.{column} reference: '{value}'.");
    }

    private static async Task InsertMovementAsync(
        DbConnection c, DbTransaction tx, string accessoryId, string movementType,
        string? fromDevice, string? toDevice, string? fromEmployee, string? toEmployee,
        string? fromEmployeeId, string? toEmployeeId, string? warehouseId, string? relatedAccessoryId,
        string? condition, string reason, string? actorId, string actorName,
        DateTimeOffset now, CancellationToken ct)
    {
        await ValidateMovementReferencesAsync(
            c, tx, accessoryId, fromDevice, toDevice, fromEmployeeId, toEmployeeId,
            warehouseId, actorId, ct);
        var movementNumber = "ACC-" + now.ToString("yyyyMMdd") + "-" +
            Guid.NewGuid().ToString("N")[..8].ToUpperInvariant();
        await ExecuteAsync(c, tx, """
            INSERT INTO accessory_movements
            (id,movement_number,accessory_id,movement_type,from_device_id,to_device_id,from_employee,to_employee,
             warehouse_id,condition,reason,actor_id,actor_username,custody_document_id,data_json,created_at,
             from_employee_id,to_employee_id)
            VALUES($id,$number,$accessory,$type,$fromDevice,$toDevice,$fromEmployee,$toEmployee,
             $warehouse,$condition,$reason,$actor,$actorName,NULL,$data,$created,$fromEmployeeId,$toEmployeeId);
            """, ct, ("$id", Guid.NewGuid().ToString("D")), ("$number", movementNumber),
            ("$accessory", accessoryId), ("$type", movementType), ("$fromDevice", fromDevice),
            ("$toDevice", toDevice), ("$fromEmployee", fromEmployee), ("$toEmployee", toEmployee),
            ("$warehouse", warehouseId), ("$condition", condition), ("$reason", reason),
            ("$actor", actorId), ("$actorName", actorName),
            ("$data", JsonSerializer.Serialize(new { relatedAccessoryId })),
            ("$created", now.ToString("O")), ("$fromEmployeeId", fromEmployeeId),
            ("$toEmployeeId", toEmployeeId));
    }

    private static async Task InsertAuditAsync(
        DbConnection c, DbTransaction tx, HttpContext context, string id,
        string action, object details, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            INSERT INTO audit_logs(id,user_id,username,action,entity_type,entity_id,details_json,created_at)
            VALUES($id,$user,$username,$action,'asset_accessories',$entity,$details,$created);
            """, ct, ("$id", Guid.NewGuid().ToString("D")),
            ("$user", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"),
            ("$action", "accessory_" + action), ("$entity", id),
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

    private static string? Nullable(DbDataReader reader, int ordinal)
    {
        if (reader.IsDBNull(ordinal)) return null;
        var value = Convert.ToString(reader.GetValue(ordinal))?.Trim();
        return string.IsNullOrWhiteSpace(value) ? null : value;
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

    private static bool IsUnavailableDevice(string? status) =>
        status?.Equals("retired", StringComparison.OrdinalIgnoreCase) == true ||
        status?.Equals("maintenance", StringComparison.OrdinalIgnoreCase) == true ||
        status?.Equals("damaged", StringComparison.OrdinalIgnoreCase) == true ||
        status?.Contains("تالف", StringComparison.OrdinalIgnoreCase) == true;

    private sealed class AccessoryReferenceException(string message) : Exception(message);

    private sealed record AccessoryRecord(string Id, string Status, string? DeviceId,
        string? AssignedEmployee, string? AssignedEmployeeId, string? WarehouseId, string Condition);
    private sealed record AccessoryTarget(string Id, string? Status,
        string? AssignedEmployeeName, string? AssignedEmployeeId);
    private sealed record AccessoryEmployee(string Id, string Name, bool IsActive);
    private sealed record AccessoryWarehouse(string Id, bool IsActive);
}

public sealed record AccessoryActionRequest(
    string Action,
    string? DeviceId,
    string? EmployeeId,
    string? WarehouseId,
    string? ReplacementAccessoryId,
    string? Condition,
    string Reason);
