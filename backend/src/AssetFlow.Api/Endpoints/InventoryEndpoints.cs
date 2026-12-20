using System.Data.Common;
using System.Text.Json;
using AssetFlow.Api.Data;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class InventoryEndpoints
{
    public static IEndpointRouteBuilder MapInventoryEndpoints(this IEndpointRouteBuilder endpoints)
    {
        var group = endpoints.MapGroup("/api/v1/inventory").RequireAuthorization();
        group.MapGet("/balances", ListBalancesAsync);
        group.MapGet("/items/{itemId}/serials", ListSerialsAsync);
        group.MapPost("/movements", ApplyMovementAsync);
        return endpoints;
    }

    private static async Task<IResult> ApplyMovementAsync(
        InventoryMovementRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();

        var kind = request.MovementType.Trim().ToLowerInvariant();
        if (kind is not ("receipt" or "return" or "issue" or "transfer" or "adjustment_in" or "adjustment_out"))
            return Results.BadRequest(new { message = "MovementType must be receipt, return, issue, transfer, adjustment_in or adjustment_out." });
        if (request.Quantity <= 0)
            return Results.BadRequest(new { message = "Quantity must be greater than zero." });
        if (string.IsNullOrWhiteSpace(request.ItemId) || string.IsNullOrWhiteSpace(request.Reason))
            return Results.BadRequest(new { message = "ItemId and Reason are required." });
        if ((kind is "receipt" or "return") && string.IsNullOrWhiteSpace(request.DestinationWarehouseId))
            return Results.BadRequest(new { message = "DestinationWarehouseId is required for receipt or return." });
        if ((kind is "issue" or "adjustment_in" or "adjustment_out") && string.IsNullOrWhiteSpace(request.SourceWarehouseId))
            return Results.BadRequest(new { message = "SourceWarehouseId is required." });
        if (kind == "transfer" &&
            (string.IsNullOrWhiteSpace(request.SourceWarehouseId) ||
             string.IsNullOrWhiteSpace(request.DestinationWarehouseId) ||
             request.SourceWarehouseId == request.DestinationWarehouseId))
            return Results.BadRequest(new { message = "Transfer requires two different warehouses." });

        var serials = (request.SerialNumbers ?? []).Select(s => s.Trim())
            .Where(s => s.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        if ((request.SerialNumbers?.Count ?? 0) != serials.Length)
            return Results.BadRequest(new { message = "Serial numbers cannot be empty or duplicated." });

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
                var item = await ReadItemAsync(connection, tx, request.ItemId, ct);
                if (item is null || !item.IsActive)
                    return await Rollback(tx, Results.NotFound(new { message = "Active stock item not found." }));

                if (item.TrackSerial)
                {
                    if (request.Quantity != decimal.Truncate(request.Quantity) ||
                        request.Quantity != serials.Length)
                        return await Rollback(tx, Results.BadRequest(new
                        {
                            message = "For serial-tracked items, quantity must equal the number of supplied serial numbers."
                        }));
                }
                else if (serials.Length > 0)
                {
                    return await Rollback(tx, Results.BadRequest(new { message = "Serial numbers are only accepted for serial-tracked items." }));
                }

                var sourceWarehouse = string.IsNullOrWhiteSpace(request.SourceWarehouseId)
                    ? null : await ReadWarehouseAsync(connection, tx, request.SourceWarehouseId, ct);
                var destinationWarehouse = string.IsNullOrWhiteSpace(request.DestinationWarehouseId)
                    ? null : await ReadWarehouseAsync(connection, tx, request.DestinationWarehouseId, ct);

                if ((kind is "issue" or "transfer" or "adjustment_in" or "adjustment_out") &&
                    (sourceWarehouse is null || !sourceWarehouse.IsActive))
                    return await Rollback(tx, Results.NotFound(new { message = "Active source warehouse not found." }));
                if ((kind is "receipt" or "return" or "transfer") &&
                    (destinationWarehouse is null || !destinationWarehouse.IsActive))
                    return await Rollback(tx, Results.NotFound(new { message = "Active destination warehouse not found." }));

                var now = DateTimeOffset.UtcNow;
                var movementNumber = "STK-" + now.ToString("yyyyMMdd") + "-" +
                    Guid.NewGuid().ToString("N")[..8].ToUpperInvariant();
                var actorId = context.User.FindFirst("sub")?.Value;
                var actorName = context.User.Identity?.Name ?? "unknown";

                if (kind is "receipt" or "return")
                {
                    await EnsureBalanceAsync(connection, tx, item.Id, destinationWarehouse!.Id, now, ct);
                    if (kind == "return" && item.TrackSerial)
                    {
                        var validation = await ValidateReturnSerialsAsync(connection, tx, item.Id, serials, ct);
                        if (validation is not null)
                            return await Rollback(tx, Results.Conflict(new { message = validation }));
                    }
                    await ExecuteAsync(connection, tx,
                        "UPDATE stock_balances SET quantity=quantity+$quantity,updated_at=$now WHERE item_id=$item AND warehouse_id=$warehouse;",
                        ct, ("$quantity", request.Quantity), ("$now", now.ToString("O")),
                        ("$item", item.Id), ("$warehouse", destinationWarehouse.Id));
                    if (item.TrackSerial)
                    {
                        foreach (var serial in serials)
                        {
                            if (kind == "return")
                                await ReturnSerialAsync(connection, tx, item.Id, serial, destinationWarehouse.Id,
                                    movementNumber, request.Notes, now, ct);
                            else
                                await AddSerialAsync(connection, tx, item.Id, destinationWarehouse.Id, serial,
                                    movementNumber, request.Notes, now, ct);
                        }
                    }
                }
                else if (kind == "issue")
                {
                    var balance = await ReadBalanceAsync(connection, tx, item.Id, sourceWarehouse!.Id, ct);
                    if (balance is null || balance.Quantity - balance.Reserved < request.Quantity)
                        return await Rollback(tx, Results.Conflict(new { message = "Insufficient unreserved stock." }));
                    if (item.TrackSerial)
                    {
                        var validation = await ValidateSerialsAsync(connection, tx, item.Id,
                            sourceWarehouse.Id, serials, "available", ct);
                        if (validation is not null)
                            return await Rollback(tx, Results.Conflict(new { message = validation }));
                    }

                    await ExecuteAsync(connection, tx,
                        "UPDATE stock_balances SET quantity=quantity-$quantity,updated_at=$now WHERE item_id=$item AND warehouse_id=$warehouse;",
                        ct, ("$quantity", request.Quantity), ("$now", now.ToString("O")),
                        ("$item", item.Id), ("$warehouse", sourceWarehouse.Id));
                    if (item.TrackSerial)
                        foreach (var serial in serials)
                            await UpdateSerialAsync(connection, tx, item.Id, serial, null, "issued",
                                request.DeviceId, request.EmployeeId, movementNumber, now, ct);
                }
                else if (kind == "transfer")
                {
                    var balance = await ReadBalanceAsync(connection, tx, item.Id, sourceWarehouse!.Id, ct);
                    if (balance is null || balance.Quantity - balance.Reserved < request.Quantity)
                        return await Rollback(tx, Results.Conflict(new { message = "Insufficient unreserved stock for transfer." }));
                    if (item.TrackSerial)
                    {
                        var validation = await ValidateSerialsAsync(connection, tx, item.Id,
                            sourceWarehouse.Id, serials, "available", ct);
                        if (validation is not null)
                            return await Rollback(tx, Results.Conflict(new { message = validation }));
                    }

                    await EnsureBalanceAsync(connection, tx, item.Id, destinationWarehouse!.Id, now, ct);
                    await ExecuteAsync(connection, tx,
                        "UPDATE stock_balances SET quantity=quantity-$quantity,updated_at=$now WHERE item_id=$item AND warehouse_id=$warehouse;",
                        ct, ("$quantity", request.Quantity), ("$now", now.ToString("O")),
                        ("$item", item.Id), ("$warehouse", sourceWarehouse.Id));
                    await ExecuteAsync(connection, tx,
                        "UPDATE stock_balances SET quantity=quantity+$quantity,updated_at=$now WHERE item_id=$item AND warehouse_id=$warehouse;",
                        ct, ("$quantity", request.Quantity), ("$now", now.ToString("O")),
                        ("$item", item.Id), ("$warehouse", destinationWarehouse.Id));
                    if (item.TrackSerial)
                        foreach (var serial in serials)
                            await UpdateSerialAsync(connection, tx, item.Id, serial, destinationWarehouse.Id,
                                "available", null, null, movementNumber, now, ct);
                }
                else
                {
                    var balance = await ReadBalanceAsync(connection, tx, item.Id, sourceWarehouse!.Id, ct);
                    var currentQuantity = balance?.Quantity ?? 0m;
                    var reserved = balance?.Reserved ?? 0m;
                    if (kind == "adjustment_out" && currentQuantity - reserved < request.Quantity)
                        return await Rollback(tx, Results.Conflict(new { message = "Adjustment would reduce quantity below reserved stock." }));
                    if (item.TrackSerial)
                        return await Rollback(tx, Results.BadRequest(new
                        {
                            message = "Use receipt/issue with explicit serial numbers for serial-tracked items; bulk adjustments are disabled."
                        }));

                    await EnsureBalanceAsync(connection, tx, item.Id, sourceWarehouse.Id, now, ct);
                    var delta = kind == "adjustment_in" ? request.Quantity : -request.Quantity;
                    await ExecuteAsync(connection, tx,
                        "UPDATE stock_balances SET quantity=quantity+$delta,updated_at=$now WHERE item_id=$item AND warehouse_id=$warehouse;",
                        ct, ("$delta", delta), ("$now", now.ToString("O")),
                        ("$item", item.Id), ("$warehouse", sourceWarehouse.Id));
                }

                var dbMovementType = kind switch
                {
                    "adjustment_in" => "adjustment_in",
                    "adjustment_out" => "adjustment_out",
                    "transfer" => "transfer_out",
                    "return" => "receipt",
                    _ => kind
                };
                await ExecuteAsync(connection, tx, """
                    INSERT INTO stock_movements
                    (id,movement_number,movement_type,item_id,source_warehouse_id,destination_warehouse_id,
                     quantity,reference_number,reason,actor_id,actor_username,data_json,created_at)
                    VALUES($id,$number,$type,$item,$source,$destination,$quantity,$reference,$reason,$actor,$username,$data,$created);
                    """, ct,
                    ("$id", Guid.NewGuid().ToString("D")), ("$number", movementNumber),
                    ("$type", dbMovementType), ("$item", item.Id),
                    ("$source", kind is "receipt" or "return" ? null : sourceWarehouse?.Id),
                    ("$destination", kind == "issue" || kind.StartsWith("adjustment", StringComparison.Ordinal) ? null : destinationWarehouse?.Id),
                    ("$quantity", request.Quantity), ("$reference", request.ReferenceNumber),
                    ("$reason", request.Reason.Trim()), ("$actor", actorId), ("$username", actorName),
                    ("$data", JsonSerializer.Serialize(new { operation = kind, request.Notes, serials, request.DeviceId, request.EmployeeId })),
                    ("$created", now.ToString("O")));

                if (kind == "transfer")
                {
                    await ExecuteAsync(connection, tx, """
                        INSERT INTO stock_movements
                        (id,movement_number,movement_type,item_id,source_warehouse_id,destination_warehouse_id,
                         quantity,reference_number,reason,actor_id,actor_username,data_json,created_at)
                        VALUES($id,$number,'transfer_in',$item,$source,$destination,$quantity,$reference,$reason,$actor,$username,$data,$created);
                        """, ct,
                        ("$id", Guid.NewGuid().ToString("D")), ("$number", movementNumber),
                        ("$item", item.Id), ("$source", sourceWarehouse!.Id), ("$destination", destinationWarehouse!.Id),
                        ("$quantity", request.Quantity), ("$reference", request.ReferenceNumber),
                        ("$reason", request.Reason.Trim()), ("$actor", actorId), ("$username", actorName),
                        ("$data", JsonSerializer.Serialize(new { operation = "transfer_in", request.Notes, serials })),
                        ("$created", now.ToString("O")));
                }

                await InsertAuditAsync(connection, tx, context, movementNumber, item.Id, kind,
                    new { request.Quantity, request.SourceWarehouseId, request.DestinationWarehouseId, serials },
                    now, ct);
                await tx.CommitAsync(ct);
                return Results.Created("/api/v1/inventory/movements/" + movementNumber,
                    new { movementNumber, movementType = dbMovementType, itemId = item.Id, request.Quantity });
            }
            catch (SqliteException error)
            {
                await tx.RollbackAsync(ct);
                return error.SqliteErrorCode == 19
                    ? Results.Conflict(new { message = "The inventory operation violates a stock or serial-number constraint." })
                    : Results.Problem(title: "Inventory transaction failed.", statusCode: 500);
            }
            catch
            {
                await tx.RollbackAsync(ct);
                throw;
            }
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> ListBalancesAsync(
        string? warehouseId, string? itemId, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT b.id,b.warehouse_id,w.name AS warehouse_name,b.item_id,i.item_code,i.name AS item_name,
                       i.unit,b.quantity,b.reserved_quantity,(b.quantity-b.reserved_quantity) AS available_quantity,
                       i.minimum_quantity,b.updated_at
                FROM stock_balances b
                JOIN warehouses w ON w.id=b.warehouse_id
                JOIN stock_items i ON i.id=b.item_id
                WHERE ($warehouse IS NULL OR b.warehouse_id=$warehouse)
                  AND ($item IS NULL OR b.item_id=$item)
                ORDER BY w.name,i.name;
                """;
            Add(command, "$warehouse", warehouseId);
            Add(command, "$item", itemId);
            var rows = await ReadRowsAsync(command, ct);
            return Results.Ok(rows);
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> ListSerialsAsync(
        string itemId, string? warehouseId, string? status, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT id,item_id,serial_number,warehouse_id,status,assigned_device_id,assigned_employee,
                       assigned_employee_id,last_movement_number,notes,created_at,updated_at
                FROM stock_item_serials
                WHERE item_id=$item AND ($warehouse IS NULL OR warehouse_id=$warehouse)
                  AND ($status IS NULL OR status=$status)
                ORDER BY serial_number COLLATE NOCASE;
                """;
            Add(command, "$item", itemId);
            Add(command, "$warehouse", warehouseId);
            Add(command, "$status", status);
            return Results.Ok(await ReadRowsAsync(command, ct));
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<StockItem?> ReadItemAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var cmd = c.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = "SELECT id,unit,track_serial,is_active FROM stock_items WHERE id=$id;";
        Add(cmd, "$id", id);
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new StockItem(reader.GetString(0), reader.GetString(1), reader.GetInt64(2) == 1, reader.GetInt64(3) == 1)
            : null;
    }

    private static async Task<Warehouse?> ReadWarehouseAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var cmd = c.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = "SELECT id,name,is_active FROM warehouses WHERE id=$id;";
        Add(cmd, "$id", id);
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new Warehouse(reader.GetString(0), reader.GetString(1), reader.GetInt64(2) == 1)
            : null;
    }

    private static async Task<StockBalance?> ReadBalanceAsync(
        DbConnection c, DbTransaction tx, string item, string warehouse, CancellationToken ct)
    {
        await using var cmd = c.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = "SELECT quantity,reserved_quantity FROM stock_balances WHERE item_id=$item AND warehouse_id=$warehouse;";
        Add(cmd, "$item", item);
        Add(cmd, "$warehouse", warehouse);
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new StockBalance(Convert.ToDecimal(reader.GetValue(0)), Convert.ToDecimal(reader.GetValue(1)))
            : null;
    }

    private static async Task EnsureBalanceAsync(
        DbConnection c, DbTransaction tx, string item, string warehouse, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            INSERT OR IGNORE INTO stock_balances(id,warehouse_id,item_id,quantity,reserved_quantity,updated_at)
            VALUES($id,$warehouse,$item,0,0,$now);
            """, ct, ("$id", Guid.NewGuid().ToString("D")), ("$warehouse", warehouse),
            ("$item", item), ("$now", now.ToString("O")));
    }

    private static async Task AddSerialAsync(
        DbConnection c, DbTransaction tx, string item, string warehouse, string serial,
        string movement, string? notes, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            INSERT INTO stock_item_serials
            (id,item_id,serial_number,warehouse_id,status,assigned_device_id,assigned_employee,
             assigned_employee_id,last_movement_number,notes,created_at,updated_at)
            VALUES($id,$item,$serial,$warehouse,'available',NULL,NULL,NULL,$movement,$notes,$created,$updated);
            """, ct, ("$id", Guid.NewGuid().ToString("D")), ("$item", item), ("$serial", serial),
            ("$warehouse", warehouse), ("$movement", movement), ("$notes", notes),
            ("$created", now.ToString("O")), ("$updated", now.ToString("O")));
    }

    private static async Task<string?> ValidateReturnSerialsAsync(
        DbConnection c, DbTransaction tx, string item, IReadOnlyCollection<string> serials,
        CancellationToken ct)
    {
        foreach (var serial in serials)
        {
            await using var cmd = c.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = """
                SELECT 1 FROM stock_item_serials
                WHERE item_id=$item AND serial_number=$serial COLLATE NOCASE
                  AND status IN ('issued','installed','maintenance','damaged')
                  AND warehouse_id IS NULL LIMIT 1;
                """;
            Add(cmd, "$item", item);
            Add(cmd, "$serial", serial);
            if (await cmd.ExecuteScalarAsync(ct) is null)
                return $"Serial number {serial} is not in an issued/installed state that can be returned.";
        }
        return null;
    }

    private static Task<int> ReturnSerialAsync(
        DbConnection c, DbTransaction tx, string item, string serial, string warehouse,
        string movement, string? notes, DateTimeOffset now, CancellationToken ct) =>
        ExecuteAsync(c, tx, """
            UPDATE stock_item_serials SET warehouse_id=$warehouse,status='available',
              assigned_device_id=NULL,assigned_employee=NULL,assigned_employee_id=NULL,
              last_movement_number=$movement,notes=COALESCE($notes,notes),updated_at=$now
            WHERE item_id=$item AND serial_number=$serial COLLATE NOCASE;
            """, ct, ("$warehouse", warehouse), ("$movement", movement), ("$notes", notes),
            ("$now", now.ToString("O")), ("$item", item), ("$serial", serial));

    private static async Task<string?> ValidateSerialsAsync(
        DbConnection c, DbTransaction tx, string item, string warehouse,
        IReadOnlyCollection<string> serials, string expectedStatus, CancellationToken ct)
    {
        foreach (var serial in serials)
        {
            await using var cmd = c.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = """
                SELECT 1 FROM stock_item_serials
                WHERE item_id=$item AND serial_number=$serial COLLATE NOCASE
                  AND warehouse_id=$warehouse AND status=$status LIMIT 1;
                """;
            Add(cmd, "$item", item);
            Add(cmd, "$serial", serial);
            Add(cmd, "$warehouse", warehouse);
            Add(cmd, "$status", expectedStatus);
            if (await cmd.ExecuteScalarAsync(ct) is null)
                return $"Serial number {serial} is not available in the selected warehouse.";
        }
        return null;
    }

    private static async Task UpdateSerialAsync(
        DbConnection c, DbTransaction tx, string item, string serial, string? warehouse,
        string status, string? deviceId, string? employeeId, string movement,
        DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            UPDATE stock_item_serials
            SET warehouse_id=$warehouse,status=$status,assigned_device_id=$device,
                assigned_employee_id=$employee,last_movement_number=$movement,updated_at=$now
            WHERE item_id=$item AND serial_number=$serial COLLATE NOCASE;
            """, ct, ("$warehouse", warehouse), ("$status", status), ("$device", deviceId),
            ("$employee", employeeId), ("$movement", movement), ("$now", now.ToString("O")),
            ("$item", item), ("$serial", serial));
    }

    private static async Task InsertAuditAsync(
        DbConnection c, DbTransaction tx, HttpContext context, string movementNumber,
        string itemId, string type, object details, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            INSERT INTO audit_logs(id,user_id,username,action,entity_type,entity_id,details_json,created_at)
            VALUES($id,$user,$username,$action,'stock_items',$entity,$details,$created);
            """, ct, ("$id", Guid.NewGuid().ToString("D")),
            ("$user", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"),
            ("$action", "inventory_" + type + ":" + movementNumber), ("$entity", itemId),
            ("$details", JsonSerializer.Serialize(details)), ("$created", now.ToString("O")));
    }

    private static async Task<List<Dictionary<string, object?>>> ReadRowsAsync(DbCommand command, CancellationToken ct)
    {
        await using var reader = await command.ExecuteReaderAsync(ct);
        var rows = new List<Dictionary<string, object?>>();
        while (await reader.ReadAsync(ct))
        {
            var row = new Dictionary<string, object?>(StringComparer.OrdinalIgnoreCase);
            for (var i = 0; i < reader.FieldCount; i++)
                row[reader.GetName(i)] = reader.IsDBNull(i) ? null : reader.GetValue(i);
            rows.Add(row);
        }
        return rows;
    }

    private static async Task<int> ExecuteAsync(
        DbConnection c, DbTransaction tx, string sql, CancellationToken ct,
        (string Name, object? Value) parameter) =>
        await ExecuteAsync(c, tx, sql, ct, new[] { parameter });

    private static async Task<int> ExecuteAsync(
        DbConnection c, DbTransaction tx, string sql, CancellationToken ct,
        params (string Name, object? Value)[] parameters)
    {
        await using var cmd = c.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = sql;
        foreach (var (name, value) in parameters) Add(cmd, name, value);
        return await cmd.ExecuteNonQueryAsync(ct);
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

    private sealed record StockItem(string Id, string Unit, bool TrackSerial, bool IsActive);
    private sealed record Warehouse(string Id, string Name, bool IsActive);
    private sealed record StockBalance(decimal Quantity, decimal Reserved);
}

public sealed record InventoryMovementRequest(
    string MovementType,
    string ItemId,
    decimal Quantity,
    string? SourceWarehouseId,
    string? DestinationWarehouseId,
    string? ReferenceNumber,
    string Reason,
    IReadOnlyList<string>? SerialNumbers,
    string? DeviceId,
    string? EmployeeId,
    string? Notes);
