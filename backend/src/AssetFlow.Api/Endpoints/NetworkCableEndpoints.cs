using System.Data.Common;
using System.Text.Json;
using AssetFlow.Api.Data;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class NetworkCableEndpoints
{
    private static readonly HashSet<string> EndpointTypes =
        ["device", "outlet_jack", "outlet_back", "switch_port"];

    private static readonly Dictionary<string, (string A, string B)> ConnectionRules = new(StringComparer.OrdinalIgnoreCase)
    {
        ["computer_to_outlet"] = ("device", "outlet_jack"),
        ["outlet_to_switch"] = ("outlet_jack|outlet_back", "switch_port"),
        ["switch_to_switch"] = ("switch_port", "switch_port"),
        ["switch_to_hub"] = ("switch_port", "device"),
        ["hub_to_switch"] = ("device", "switch_port"),
        ["hub_to_hub"] = ("device", "device"),
        ["device_to_device"] = ("device", "device")
    };

    public static IEndpointRouteBuilder MapNetworkCableEndpoints(this IEndpointRouteBuilder endpoints)
    {
        var group = endpoints.MapGroup("/api/v1/network/cables").RequireAuthorization();
        group.MapGet("/", ListAsync);
        group.MapGet("/{id}", GetAsync);
        group.MapPost("/", CreateAsync);
        group.MapPut("/{id}", UpdateAsync);
        group.MapPost("/{id}/remove", RemoveAsync);
        return endpoints;
    }

    private static async Task<IResult> CreateAsync(
        CreateCableRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        var validation = ValidateDraft(request.ConnectionType, request.EndpointAType, request.EndpointAId,
            request.EndpointAPort, request.EndpointBType, request.EndpointBId, request.EndpointBPort,
            request.CableType, request.LengthMeters, request.LengthKind, request.UsageType, request.Status);
        if (validation is not null) return Results.BadRequest(new { message = validation });

        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            if (connection is not SqliteConnection sqlite)
                return Results.Problem(title: "The configured database provider is not SQLite.", statusCode: 500);
            await using var tx = sqlite.BeginTransaction(SqliteTransactionMode.Immediate);
            try
            {
                var endpointError = await ValidateEndpointsAsync(connection, tx, request.EndpointAType,
                    request.EndpointAId, request.EndpointAPort, request.EndpointBType, request.EndpointBId,
                    request.EndpointBPort, null, ct);
                if (endpointError is not null) return await Rollback(tx, Results.Conflict(new { message = endpointError }));

                var cableId = Guid.NewGuid().ToString("D");
                var cableNumber = string.IsNullOrWhiteSpace(request.CableNumber)
                    ? BuildCableNumber(DateTimeOffset.UtcNow) : request.CableNumber.Trim();
                var now = DateTimeOffset.UtcNow;
                string? stockMovementNumber = null;
                if (request.Status == "installed" && !string.IsNullOrWhiteSpace(request.StockItemId))
                {
                    if (string.IsNullOrWhiteSpace(request.StockWarehouseId))
                        return await Rollback(tx, Results.BadRequest(new { message = "StockWarehouseId is required when stock item is selected." }));
                    stockMovementNumber = await ConsumeStockAsync(connection, tx,
                        request.StockItemId, request.StockWarehouseId, request.LengthMeters,
                        cableNumber, context, now, ct);
                    if (stockMovementNumber is null)
                        return await Rollback(tx, Results.Conflict(new { message = "Insufficient cable stock or the selected stock item is not measured in meters." }));
                }

                var snapshot = BuildSnapshot(cableNumber, request.ConnectionType, request.EndpointAType,
                    request.EndpointAId, request.EndpointAPort, request.EndpointBType, request.EndpointBId,
                    request.EndpointBPort, request.CableType, request.LengthMeters, request.LengthKind,
                    request.UsageType, request.Status, request.StockItemId, request.StockWarehouseId, stockMovementNumber);

                await ExecuteAsync(connection, tx, """
                    INSERT INTO network_cables
                    (id,cable_number,connection_type,endpoint_a_type,endpoint_a_id,endpoint_a_port,
                     endpoint_b_type,endpoint_b_id,endpoint_b_port,cable_type,length_m,length_kind,
                     usage_type,status,stock_item_id,stock_warehouse_id,stock_movement_number,data_json,created_at,updated_at)
                    VALUES($id,$number,$connectionType,$aType,$aId,$aPort,$bType,$bId,$bPort,
                     $cableType,$length,$lengthKind,$usage,$status,$stockItem,$warehouse,$movement,$data,$created,$updated);
                    """, ct,
                    ("$id", cableId), ("$number", cableNumber), ("$connectionType", request.ConnectionType),
                    ("$aType", request.EndpointAType), ("$aId", request.EndpointAId), ("$aPort", request.EndpointAPort),
                    ("$bType", request.EndpointBType), ("$bId", request.EndpointBId), ("$bPort", request.EndpointBPort),
                    ("$cableType", request.CableType), ("$length", request.LengthMeters), ("$lengthKind", request.LengthKind),
                    ("$usage", request.UsageType), ("$status", request.Status),
                    ("$stockItem", request.StockItemId), ("$warehouse", request.StockWarehouseId),
                    ("$movement", stockMovementNumber), ("$data", JsonSerializer.Serialize(new { request.Notes })),
                    ("$created", now.ToString("O")), ("$updated", now.ToString("O")));

                await InsertHistoryAsync(connection, tx, cableId, "create", "{}", snapshot,
                    request.Notes ?? "Cable registered", context, now, ct);
                await InsertAuditAsync(connection, tx, "create_network_cable", cableId,
                    new { cableNumber, request.ConnectionType, request.LengthMeters, request.LengthKind }, context, now, ct);
                await tx.CommitAsync(ct);
                return Results.Created("/api/v1/network/cables/" + cableId,
                    new { id = cableId, cableNumber, stockMovementNumber });
            }
            catch (SqliteException error)
            {
                await tx.RollbackAsync(ct);
                return error.SqliteErrorCode == 19
                    ? Results.Conflict(new { message = "Cable number, endpoint or stock data conflicts with an existing record." })
                    : Results.Problem(title: "Cable registration failed.", statusCode: 500);
            }
            catch
            {
                await tx.RollbackAsync(ct);
                throw;
            }
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> UpdateAsync(
        string id, UpdateCableRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        if (request.LengthMeters is <= 0)
            return Results.BadRequest(new { message = "LengthMeters must be greater than zero." });
        if (request.LengthKind is not null and not ("actual" or "estimated"))
            return Results.BadRequest(new { message = "LengthKind must be actual or estimated." });
        if (request.Status is not null and not ("installed" or "spare" or "faulty" or "disconnected"))
            return Results.BadRequest(new { message = "Invalid cable status." });

        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            if (connection is not SqliteConnection sqlite)
                return Results.Problem(title: "The configured database provider is not SQLite.", statusCode: 500);
            await using var tx = sqlite.BeginTransaction(SqliteTransactionMode.Immediate);
            try
            {
                var old = await ReadCableAsync(connection, tx, id, ct);
                if (old is null) return await Rollback(tx, Results.NotFound());
                if (old.Status == "removed")
                    return await Rollback(tx, Results.Conflict(new { message = "Removed cable records are immutable; create a new cable record." }));

                var newLength = request.LengthMeters ?? old.LengthMeters;
                var newStatus = request.Status ?? old.Status;
                var newLengthKind = request.LengthKind ?? old.LengthKind;
                var newCableType = request.CableType ?? old.CableType;
                var newUsage = request.UsageType ?? old.UsageType;
                var newNotes = request.Notes ?? old.Notes;
                string? movementNumber = old.StockMovementNumber;

                if (old.Status == "installed" && newStatus == "installed" && old.StockItemId is not null && old.StockWarehouseId is not null &&
                    newLength != old.LengthMeters)
                {
                    await ReturnStockAsync(connection, tx, old.StockItemId, old.StockWarehouseId,
                        old.LengthMeters, old.CableNumber, context, DateTimeOffset.UtcNow, ct);
                    movementNumber = null;
                }
                if (newStatus == "installed" && old.StockItemId is not null && old.StockWarehouseId is not null &&
                    (old.Status != "installed" || newLength != old.LengthMeters))
                {
                    movementNumber = await ConsumeStockAsync(connection, tx,
                        old.StockItemId, old.StockWarehouseId, newLength,
                        old.CableNumber, context, DateTimeOffset.UtcNow, ct);
                    if (movementNumber is null)
                        return await Rollback(tx, Results.Conflict(new { message = "Insufficient stock to install the updated cable length." }));
                }

                var newSnapshot = BuildSnapshot(old.CableNumber, old.ConnectionType,
                    old.EndpointAType, old.EndpointAId, old.EndpointAPort,
                    old.EndpointBType, old.EndpointBId, old.EndpointBPort,
                    newCableType, newLength, newLengthKind, newUsage, newStatus,
                    old.StockItemId, old.StockWarehouseId, movementNumber, newNotes);

                var now = DateTimeOffset.UtcNow;
                await ExecuteAsync(connection, tx, """
                    UPDATE network_cables SET cable_type=$type,length_m=$length,length_kind=$lengthKind,
                      usage_type=$usage,status=$status,stock_movement_number=$movement,
                      data_json=$data,updated_at=$updated WHERE id=$id;
                    """, ct,
                    ("$type", newCableType), ("$length", newLength), ("$lengthKind", newLengthKind),
                    ("$usage", newUsage), ("$status", newStatus), ("$movement", movementNumber),
                    ("$data", JsonSerializer.Serialize(new { notes = newNotes })),
                    ("$updated", now.ToString("O")), ("$id", id));

                await InsertHistoryAsync(connection, tx, id, "update", old.RawJson, newSnapshot,
                    newNotes ?? "Cable updated", context, now, ct);
                await InsertAuditAsync(connection, tx, "update_network_cable", id,
                    new { newLength, newLengthKind, newCableType, newUsage, newStatus }, context, now, ct);
                await tx.CommitAsync(ct);
                return Results.Ok(new { id, updated = true, lengthMeters = newLength, status = newStatus });
            }
            catch
            {
                await tx.RollbackAsync(ct);
                throw;
            }
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> RemoveAsync(
        string id, RemoveCableRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        if (string.IsNullOrWhiteSpace(request.Reason))
            return Results.BadRequest(new { message = "A removal reason is required." });
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            if (connection is not SqliteConnection sqlite)
                return Results.Problem(title: "The configured database provider is not SQLite.", statusCode: 500);
            await using var tx = sqlite.BeginTransaction(SqliteTransactionMode.Immediate);
            try
            {
                var old = await ReadCableAsync(connection, tx, id, ct);
                if (old is null) return await Rollback(tx, Results.NotFound());
                if (old.Status == "removed") return await Rollback(tx, Results.Conflict(new { message = "Cable is already removed." }));

                var now = DateTimeOffset.UtcNow;
                string? movementNumber = null;
                if (request.RecoverStock && old.Status == "installed" &&
                    old.StockItemId is not null && old.StockWarehouseId is not null)
                {
                    movementNumber = await ReturnStockAsync(connection, tx,
                        old.StockItemId, old.StockWarehouseId, old.LengthMeters,
                        old.CableNumber, context, now, ct);
                    if (movementNumber is null)
                        return await Rollback(tx, Results.Conflict(new { message = "The linked stock balance could not be restored." }));
                }

                var newSnapshot = BuildSnapshot(old.CableNumber, old.ConnectionType,
                    old.EndpointAType, old.EndpointAId, old.EndpointAPort,
                    old.EndpointBType, old.EndpointBId, old.EndpointBPort,
                    old.CableType, old.LengthMeters, old.LengthKind, old.UsageType,
                    "removed", old.StockItemId, old.StockWarehouseId, movementNumber,
                    old.Notes);
                await ExecuteAsync(connection, tx,
                    "UPDATE network_cables SET status='removed',stock_movement_number=$movement,updated_at=$now WHERE id=$id;",
                    ct, ("$movement", movementNumber), ("$now", now.ToString("O")), ("$id", id));
                await InsertHistoryAsync(connection, tx, id, "remove", old.RawJson, newSnapshot,
                    request.Reason, context, now, ct);
                await InsertAuditAsync(connection, tx, "remove_network_cable", id,
                    new { request.Reason, stockMovementNumber = movementNumber }, context, now, ct);
                await tx.CommitAsync(ct);
                return Results.Ok(new { id, status = "removed", stockMovementNumber = movementNumber });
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
        string? status, string? usageType, int? limit, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT * FROM network_cables
                WHERE ($status IS NULL OR status=$status)
                  AND ($usage IS NULL OR usage_type=$usage)
                ORDER BY created_at DESC LIMIT $limit;
                """;
            Add(command, "$status", status);
            Add(command, "$usage", usageType);
            Add(command, "$limit", Math.Clamp(limit ?? 200, 1, 1000));
            var rows = await ReadRowsAsync(command, ct);
            return Results.Ok(rows);
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> GetAsync(string id, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = "SELECT * FROM network_cables WHERE id=$id OR cable_number=$id LIMIT 1;";
            Add(command, "$id", id);
            var rows = await ReadRowsAsync(command, ct);
            if (rows.Count == 0) return Results.NotFound();
            await using var history = connection.CreateCommand();
            history.CommandText = "SELECT * FROM network_cable_history WHERE cable_id=$id ORDER BY created_at;";
            Add(history, "$id", rows[0]["id"]);
            rows[0]["history"] = await ReadRowsAsync(history, ct);
            return Results.Ok(rows[0]);
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static string? ValidateDraft(
        string connectionType, string aType, string aId, string? aPort,
        string bType, string bId, string? bPort, string cableType,
        decimal length, string lengthKind, string usage, string status)
    {
        if (!EndpointTypes.Contains(aType) || !EndpointTypes.Contains(bType))
            return "Invalid cable endpoint type.";
        if (string.IsNullOrWhiteSpace(aId) || string.IsNullOrWhiteSpace(bId))
            return "Both cable endpoint IDs are required.";
        if (aType == bType && aId == bId && (aPort ?? "") == (bPort ?? ""))
            return "A cable cannot connect an endpoint to itself.";
        if (!ConnectionRules.TryGetValue(connectionType, out var rule) && connectionType != "other")
            return "Unsupported connection type.";
        if (rule.A is not null && !rule.A.Split('|').Contains(aType, StringComparer.OrdinalIgnoreCase))
            return "Endpoint A does not match the selected connection type.";
        if (rule.B is not null && !rule.B.Split('|').Contains(bType, StringComparer.OrdinalIgnoreCase))
            return "Endpoint B does not match the selected connection type.";
        if (length <= 0) return "Cable length must be greater than zero.";
        if (lengthKind is not ("actual" or "estimated")) return "LengthKind must be actual or estimated.";
        if (string.IsNullOrWhiteSpace(cableType)) return "CableType is required.";
        if (usage is not ("lan" or "internet" or "shared" or "ip_phone" or "cctv" or "private" or "spare" or "other"))
            return "Invalid cable usage type.";
        if (status is not ("installed" or "spare" or "faulty" or "disconnected" or "removed"))
            return "Invalid cable status.";
        if (aType == "switch_port" && string.IsNullOrWhiteSpace(aPort))
            return "Endpoint A switch port number is required.";
        if (bType == "switch_port" && string.IsNullOrWhiteSpace(bPort))
            return "Endpoint B switch port number is required.";
        return null;
    }

    private static async Task<string?> ValidateEndpointsAsync(
        DbConnection connection, DbTransaction tx,
        string aType, string aId, string? aPort,
        string bType, string bId, string? bPort, string? currentCableId, CancellationToken ct)
    {
        var endpointAExists = await EndpointExistsAsync(connection, tx, aType, aId, aPort, ct);
        if (!endpointAExists) return "Endpoint A does not exist.";
        var endpointBExists = await EndpointExistsAsync(connection, tx, bType, bId, bPort, ct);
        if (!endpointBExists) return "Endpoint B does not exist.";

        if (await IsEndpointConnectedAsync(connection, tx, aType, aId, aPort, currentCableId, ct))
            return "Endpoint A is already connected to another installed cable.";
        if (await IsEndpointConnectedAsync(connection, tx, bType, bId, bPort, currentCableId, ct))
            return "Endpoint B is already connected to another installed cable.";
        return null;
    }

    private static async Task<bool> EndpointExistsAsync(
        DbConnection connection, DbTransaction tx, string type, string id, string? port, CancellationToken ct)
    {
        var sql = type switch
        {
            "device" => "SELECT 1 FROM devices WHERE id=$id LIMIT 1;",
            "outlet_jack" => "SELECT 1 FROM network_outlet_jacks WHERE id=$id LIMIT 1;",
            "outlet_back" => "SELECT 1 FROM network_outlets WHERE id=$id LIMIT 1;",
            "switch_port" => "SELECT 1 FROM network_switch_ports WHERE switch_id=$id AND CAST(port_number AS TEXT)=$port LIMIT 1;",
            _ => "SELECT NULL;"
        };
        await using var command = connection.CreateCommand();
        command.Transaction = tx;
        command.CommandText = sql;
        Add(command, "$id", id);
        Add(command, "$port", port);
        return await command.ExecuteScalarAsync(ct) is not null;
    }

    private static async Task<bool> IsEndpointConnectedAsync(
        DbConnection connection, DbTransaction tx, string type, string id, string? port,
        string? currentCableId, CancellationToken ct)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = tx;
        command.CommandText = """
            SELECT 1 FROM network_cables
            WHERE status='installed' AND ($current IS NULL OR id<>$current) AND
            (
              (endpoint_a_type=$type AND endpoint_a_id=$id AND COALESCE(endpoint_a_port,'')=COALESCE($port,''))
              OR
              (endpoint_b_type=$type AND endpoint_b_id=$id AND COALESCE(endpoint_b_port,'')=COALESCE($port,''))
            ) LIMIT 1;
            """;
        Add(command, "$current", currentCableId);
        Add(command, "$type", type);
        Add(command, "$id", id);
        Add(command, "$port", port);
        return await command.ExecuteScalarAsync(ct) is not null;
    }

    private static async Task<string?> ConsumeStockAsync(
        DbConnection connection, DbTransaction tx, string itemId, string warehouseId,
        decimal length, string cableNumber, HttpContext context, DateTimeOffset now, CancellationToken ct)
    {
        await using var item = connection.CreateCommand();
        item.Transaction = tx;
        item.CommandText = "SELECT unit,is_active FROM stock_items WHERE id=$id;";
        Add(item, "$id", itemId);
        await using var reader = await item.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct)) return null;
        var unit = reader.IsDBNull(0) ? "" : reader.GetString(0);
        var isActive = reader.GetInt64(1) == 1;
        await reader.DisposeAsync();
        if (!isActive || !(unit.Equals("m", StringComparison.OrdinalIgnoreCase) ||
                           unit.Equals("meter", StringComparison.OrdinalIgnoreCase) ||
                           unit.Equals("metre", StringComparison.OrdinalIgnoreCase) ||
                           unit.Equals("متر", StringComparison.OrdinalIgnoreCase))) return null;

        await using var balance = connection.CreateCommand();
        balance.Transaction = tx;
        balance.CommandText = "SELECT quantity,reserved_quantity FROM stock_balances WHERE item_id=$item AND warehouse_id=$warehouse;";
        Add(balance, "$item", itemId);
        Add(balance, "$warehouse", warehouseId);
        await using var balanceReader = await balance.ExecuteReaderAsync(ct);
        if (!await balanceReader.ReadAsync(ct)) return null;
        var quantity = Convert.ToDecimal(balanceReader.GetValue(0));
        var reserved = Convert.ToDecimal(balanceReader.GetValue(1));
        await balanceReader.DisposeAsync();
        if (quantity - reserved < length) return null;

        await ExecuteAsync(connection, tx,
            "UPDATE stock_balances SET quantity=quantity-$length,updated_at=$now WHERE item_id=$item AND warehouse_id=$warehouse;",
            ct, ("$length", length), ("$now", now.ToString("O")), ("$item", itemId), ("$warehouse", warehouseId));

        var movement = "STK-" + now.ToString("yyyyMMdd") + "-" + Guid.NewGuid().ToString("N")[..8].ToUpperInvariant();
        await InsertStockMovementAsync(connection, tx, movement, "adjustment_out", itemId,
            warehouseId, null, length, cableNumber, "Cable installation stock consumption",
            context, now, ct);
        return movement;
    }

    private static async Task<string?> ReturnStockAsync(
        DbConnection connection, DbTransaction tx, string itemId, string warehouseId,
        decimal length, string cableNumber, HttpContext context, DateTimeOffset now, CancellationToken ct)
    {
        await using var balance = connection.CreateCommand();
        balance.Transaction = tx;
        balance.CommandText = "SELECT 1 FROM stock_balances WHERE item_id=$item AND warehouse_id=$warehouse;";
        Add(balance, "$item", itemId);
        Add(balance, "$warehouse", warehouseId);
        if (await balance.ExecuteScalarAsync(ct) is null) return null;

        await ExecuteAsync(connection, tx,
            "UPDATE stock_balances SET quantity=quantity+$length,updated_at=$now WHERE item_id=$item AND warehouse_id=$warehouse;",
            ct, ("$length", length), ("$now", now.ToString("O")), ("$item", itemId), ("$warehouse", warehouseId));
        var movement = "STK-" + now.ToString("yyyyMMdd") + "-" + Guid.NewGuid().ToString("N")[..8].ToUpperInvariant();
        await InsertStockMovementAsync(connection, tx, movement, "adjustment_in", itemId,
            null, warehouseId, length, cableNumber, "Cable recovery stock return",
            context, now, ct);
        return movement;
    }

    private static async Task InsertStockMovementAsync(
        DbConnection connection, DbTransaction tx, string movementNumber, string type,
        string itemId, string? sourceWarehouse, string? destinationWarehouse, decimal quantity,
        string referenceNumber, string reason, HttpContext context, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(connection, tx, """
            INSERT INTO stock_movements
            (id,movement_number,movement_type,item_id,source_warehouse_id,destination_warehouse_id,
             quantity,reference_number,reason,actor_id,actor_username,data_json,created_at)
            VALUES($id,$number,$type,$item,$source,$destination,$quantity,$reference,$reason,$actor,$username,$data,$created);
            """, ct,
            ("$id", Guid.NewGuid().ToString("D")), ("$number", movementNumber), ("$type", type),
            ("$item", itemId), ("$source", sourceWarehouse), ("$destination", destinationWarehouse),
            ("$quantity", quantity), ("$reference", referenceNumber), ("$reason", reason),
            ("$actor", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"),
            ("$data", "{}"), ("$created", now.ToString("O")));
    }

    private static async Task<CableRecord?> ReadCableAsync(
        DbConnection connection, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = tx;
        command.CommandText = "SELECT * FROM network_cables WHERE id=$id OR cable_number=$id LIMIT 1;";
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct)) return null;
        var row = new Dictionary<string, object?>();
        for (var i = 0; i < reader.FieldCount; i++)
            row[reader.GetName(i)] = reader.IsDBNull(i) ? null : reader.GetValue(i);
        var data = row["data_json"]?.ToString() ?? "{}";
        string? notes = null;
        try { notes = JsonDocument.Parse(data).RootElement.TryGetProperty("notes", out var note) ? note.GetString() : null; } catch { }
        return new CableRecord(
            row["id"]?.ToString() ?? "", row["cable_number"]?.ToString() ?? "",
            row["connection_type"]?.ToString() ?? "", row["endpoint_a_type"]?.ToString() ?? "",
            row["endpoint_a_id"]?.ToString() ?? "", row["endpoint_a_port"]?.ToString(),
            row["endpoint_b_type"]?.ToString() ?? "", row["endpoint_b_id"]?.ToString() ?? "",
            row["endpoint_b_port"]?.ToString(), row["cable_type"]?.ToString() ?? "",
            Convert.ToDecimal(row["length_m"]), row["length_kind"]?.ToString() ?? "estimated",
            row["usage_type"]?.ToString() ?? "lan", row["status"]?.ToString() ?? "installed",
            row["stock_item_id"]?.ToString(), row["stock_warehouse_id"]?.ToString(),
            row["stock_movement_number"]?.ToString(), notes, JsonSerializer.Serialize(row));
    }

    private static async Task InsertHistoryAsync(
        DbConnection connection, DbTransaction tx, string cableId, string action,
        string oldJson, string newJson, string reason, HttpContext context, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(connection, tx, """
            INSERT INTO network_cable_history
            (id,cable_id,action,old_data_json,new_data_json,reason,actor_id,actor_username,created_at)
            VALUES($id,$cable,$action,$old,$new,$reason,$actor,$username,$created);
            """, ct,
            ("$id", Guid.NewGuid().ToString("D")), ("$cable", cableId), ("$action", action),
            ("$old", oldJson), ("$new", newJson), ("$reason", reason),
            ("$actor", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"), ("$created", now.ToString("O")));
    }

    private static async Task InsertAuditAsync(
        DbConnection connection, DbTransaction tx, string action, string entityId,
        object details, HttpContext context, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(connection, tx, """
            INSERT INTO audit_logs(id,user_id,username,action,entity_type,entity_id,details_json,created_at)
            VALUES($id,$user,$username,$action,'network_cables',$entity,$details,$created);
            """, ct,
            ("$id", Guid.NewGuid().ToString("D")), ("$user", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"), ("$action", action),
            ("$entity", entityId), ("$details", JsonSerializer.Serialize(details)),
            ("$created", now.ToString("O")));
    }

    private static Dictionary<string, object?> BuildSnapshot(
        string number, string connectionType, string aType, string aId, string? aPort,
        string bType, string bId, string? bPort, string cableType, decimal length,
        string lengthKind, string usage, string status, string? stockItem, string? warehouse,
        string? movement, string? notes = null) => new()
    {
        ["cable_number"] = number, ["connection_type"] = connectionType,
        ["endpoint_a_type"] = aType, ["endpoint_a_id"] = aId, ["endpoint_a_port"] = aPort,
        ["endpoint_b_type"] = bType, ["endpoint_b_id"] = bId, ["endpoint_b_port"] = bPort,
        ["cable_type"] = cableType, ["length_m"] = length, ["length_kind"] = lengthKind,
        ["usage_type"] = usage, ["status"] = status, ["stock_item_id"] = stockItem,
        ["stock_warehouse_id"] = warehouse, ["stock_movement_number"] = movement, ["notes"] = notes
    } is var data ? JsonSerializer.Serialize(data) : "{}";

    private static string BuildCableNumber(DateTimeOffset now) =>
        "CBL-" + now.ToString("yyyyMMdd") + "-" + Guid.NewGuid().ToString("N")[..8].ToUpperInvariant();

    private static string BuildSnapshot(
        string number, string connectionType, string aType, string aId, string? aPort,
        string bType, string bId, string? bPort, string cableType, decimal length,
        string lengthKind, string usage, string status, string? stockItem, string? warehouse,
        string? movement, string? notes = null)
    {
        var data = new Dictionary<string, object?>
        {
            ["cable_number"] = number, ["connection_type"] = connectionType,
            ["endpoint_a_type"] = aType, ["endpoint_a_id"] = aId, ["endpoint_a_port"] = aPort,
            ["endpoint_b_type"] = bType, ["endpoint_b_id"] = bId, ["endpoint_b_port"] = bPort,
            ["cable_type"] = cableType, ["length_m"] = length, ["length_kind"] = lengthKind,
            ["usage_type"] = usage, ["status"] = status, ["stock_item_id"] = stockItem,
            ["stock_warehouse_id"] = warehouse, ["stock_movement_number"] = movement, ["notes"] = notes
        };
        return JsonSerializer.Serialize(data);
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

    private static async Task<int> ExecuteAsync(
        DbConnection connection, DbTransaction tx, string sql, CancellationToken ct,
        params (string Name, object? Value)[] parameters)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = tx;
        command.CommandText = sql;
        foreach (var (name, value) in parameters) Add(command, name, value);
        return await command.ExecuteNonQueryAsync(ct);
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

    private sealed record CableRecord(
        string Id, string CableNumber, string ConnectionType,
        string EndpointAType, string EndpointAId, string? EndpointAPort,
        string EndpointBType, string EndpointBId, string? EndpointBPort,
        string CableType, decimal LengthMeters, string LengthKind, string UsageType,
        string Status, string? StockItemId, string? StockWarehouseId, string? StockMovementNumber,
        string? Notes, string RawJson);
}

public sealed record CreateCableRequest(
    string? CableNumber,
    string ConnectionType,
    string EndpointAType,
    string EndpointAId,
    string? EndpointAPort,
    string EndpointBType,
    string EndpointBId,
    string? EndpointBPort,
    string CableType,
    decimal LengthMeters,
    string LengthKind,
    string UsageType,
    string Status,
    string? StockItemId,
    string? StockWarehouseId,
    string? Notes);

public sealed record UpdateCableRequest(
    decimal? LengthMeters,
    string? LengthKind,
    string? CableType,
    string? UsageType,
    string? Status,
    string? Notes);

public sealed record RemoveCableRequest(string Reason, bool RecoverStock = true);
