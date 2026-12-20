using System.Data.Common;
using System.Text.Json;
using AssetFlow.Api.Data;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class NetworkRouteSegmentEndpoints
{
    private static readonly HashSet<string> EndpointTypes =
        ["device", "outlet_jack", "outlet_back", "switch_port", "patch_panel_port"];

    public static IEndpointRouteBuilder MapNetworkRouteSegmentEndpoints(this IEndpointRouteBuilder endpoints)
    {
        var group = endpoints.MapGroup("/api/v1/network/cable-routes").RequireAuthorization();
        group.MapPost("/{routeId}/segments", CreateAsync);
        group.MapPost("/segments/{segmentId}/remove", RemoveAsync);
        return endpoints;
    }

    private static async Task<IResult> CreateAsync(
        string routeId, CreateRouteSegmentRequest request, HttpContext context,
        AssetFlowDbContext db, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        var validation = ValidateRequest(request);
        if (validation is not null) return Results.BadRequest(new { message = validation });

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
                if (!await ExistsAsync(connection, tx,
                    "SELECT 1 FROM network_cable_routes WHERE id=$id LIMIT 1;", routeId, ct))
                    return await Rollback(tx, Results.NotFound(new { message = "Cable route not found." }));

                var duplicateSequence = await ScalarAsync(connection, tx,
                    "SELECT 1 FROM network_cable_route_segments WHERE route_id=$route AND sequence_number=$sequence LIMIT 1;",
                    ct, ("$route", routeId), ("$sequence", request.SequenceNumber));
                if (duplicateSequence is not null)
                    return await Rollback(tx, Results.Conflict(new { message = "The route already contains this segment sequence number." }));

                var duplicateNumber = await ScalarAsync(connection, tx, """
                    SELECT 1 FROM network_cables WHERE cable_number=$number COLLATE NOCASE
                    UNION ALL
                    SELECT 1 FROM network_cable_route_segments WHERE cable_number=$number COLLATE NOCASE
                    LIMIT 1;
                    """, ct, ("$number", request.CableNumber.Trim()));
                if (duplicateNumber is not null)
                    return await Rollback(tx, Results.Conflict(new { message = "Cable number is already used in the cable register or another route." }));

                var endpointError = await ValidateEndpointsAsync(
                    connection, tx,
                    request.FromType, request.FromId, request.FromPort,
                    request.ToType, request.ToId, request.ToPort,
                    ct);
                if (endpointError is not null)
                    return await Rollback(tx, Results.Conflict(new { message = endpointError }));

                var now = DateTimeOffset.UtcNow;
                var segmentId = string.IsNullOrWhiteSpace(request.Id)
                    ? Guid.NewGuid().ToString("D") : request.Id.Trim();
                string? stockMovementNumber = null;

                if (!string.IsNullOrWhiteSpace(request.StockItemId) ||
                    !string.IsNullOrWhiteSpace(request.StockWarehouseId))
                {
                    if (request.LengthKind != "actual")
                        return await Rollback(tx, Results.BadRequest(new { message = "Stock can only be consumed for an actual measured cable length." }));
                    if (string.IsNullOrWhiteSpace(request.StockItemId) ||
                        string.IsNullOrWhiteSpace(request.StockWarehouseId))
                        return await Rollback(tx, Results.BadRequest(new { message = "StockItemId and StockWarehouseId must be provided together." }));

                    var stockItem = await ReadStockItemAsync(connection, tx, request.StockItemId, ct);
                    if (stockItem is null || !stockItem.IsActive)
                        return await Rollback(tx, Results.NotFound(new { message = "Active cable stock item not found." }));
                    if (stockItem.TrackSerial || !IsMeterUnit(stockItem.Unit))
                        return await Rollback(tx, Results.BadRequest(new { message = "Cable stock must use meters and cannot be serial-tracked." }));

                    var warehouse = await ReadWarehouseAsync(connection, tx, request.StockWarehouseId, ct);
                    if (warehouse is null || !warehouse.IsActive)
                        return await Rollback(tx, Results.NotFound(new { message = "Active source warehouse not found." }));

                    var balance = await ReadBalanceAsync(connection, tx, request.StockItemId, request.StockWarehouseId, ct);
                    if (balance is null || balance.Quantity - balance.Reserved < request.LengthMeters)
                        return await Rollback(tx, Results.Conflict(new { message = "Insufficient unreserved cable stock for this route segment." }));

                    stockMovementNumber = BuildStockMovementNumber(now);
                    await ExecuteAsync(connection, tx,
                        "UPDATE stock_balances SET quantity=quantity-$length,updated_at=$now WHERE item_id=$item AND warehouse_id=$warehouse;",
                        ct, ("$length", request.LengthMeters), ("$now", now.ToString("O")),
                        ("$item", request.StockItemId), ("$warehouse", request.StockWarehouseId));

                    await InsertStockMovementAsync(connection, tx, stockMovementNumber, "issue",
                        request.StockItemId, request.StockWarehouseId, null, request.LengthMeters,
                        request.CableNumber.Trim(), "صرف كابل لمقطع مسار شبكة", context, now,
                        new { routeId, segmentId, request.SequenceNumber, request.CableType }, ct);
                }

                var snapshot = Snapshot(routeId, request.SequenceNumber, request.CableNumber.Trim(),
                    request.FromType, request.FromId, request.FromPort, request.ToType, request.ToId,
                    request.ToPort, request.CableType.Trim(), request.LengthMeters, request.LengthKind,
                    request.Status ?? "installed", request.StockItemId, request.StockWarehouseId, stockMovementNumber);

                await ExecuteAsync(connection, tx, """
                    INSERT INTO network_cable_route_segments
                    (id,route_id,sequence_number,cable_number,from_type,from_id,from_port,
                     to_type,to_id,to_port,cable_type,length_m,length_kind,status,
                     stock_item_id,stock_warehouse_id,stock_movement_number,data_json,created_at)
                    VALUES($id,$route,$sequence,$number,$fromType,$fromId,$fromPort,
                     $toType,$toId,$toPort,$cableType,$length,$lengthKind,$status,
                     $stockItem,$warehouse,$movement,'{}',$created);
                    """, ct,
                    ("$id", segmentId), ("$route", routeId), ("$sequence", request.SequenceNumber),
                    ("$number", request.CableNumber.Trim()), ("$fromType", request.FromType),
                    ("$fromId", request.FromId), ("$fromPort", request.FromPort),
                    ("$toType", request.ToType), ("$toId", request.ToId), ("$toPort", request.ToPort),
                    ("$cableType", request.CableType.Trim()), ("$length", request.LengthMeters),
                    ("$lengthKind", request.LengthKind), ("$status", request.Status ?? "installed"),
                    ("$stockItem", request.StockItemId), ("$warehouse", request.StockWarehouseId),
                    ("$movement", stockMovementNumber), ("$created", now.ToString("O")));

                await ExecuteAsync(connection, tx,
                    "UPDATE network_cable_routes SET status='in_progress',updated_at=$now WHERE id=$id;",
                    ct, ("$now", now.ToString("O")), ("$id", routeId));

                await InsertAuditAsync(connection, tx, context, "add_network_cable_route_segment",
                    "network_cable_route_segments", segmentId, snapshot, now, ct);
                await tx.CommitAsync(ct);
                return Results.Created($"/api/v1/network/cable-routes/{routeId}/segments/{segmentId}",
                    new { id = segmentId, routeId, request.SequenceNumber, request.CableNumber, stockMovementNumber });
            }
            catch (SqliteException error)
            {
                await tx.RollbackAsync(ct);
                return error.SqliteErrorCode == 19
                    ? Results.Conflict(new { message = "Route sequence, cable number, endpoint or stock data conflicts with an existing record." })
                    : Results.Problem(title: "Cable route segment registration failed.", statusCode: 500);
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
        string segmentId, RemoveRouteSegmentRequest request, HttpContext context,
        AssetFlowDbContext db, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        if (string.IsNullOrWhiteSpace(request.Reason))
            return Results.BadRequest(new { message = "Removal reason is required." });
        if (request.RecoveredLengthMeters < 0)
            return Results.BadRequest(new { message = "Recovered length cannot be negative." });
        if ((request.RecoveredLengthMeters > 0) !=
            (!string.IsNullOrWhiteSpace(request.RecoveredStockItemId) &&
             !string.IsNullOrWhiteSpace(request.RecoveryWarehouseId)))
            return Results.BadRequest(new { message = "Select both recovery stock item and warehouse when recovering a positive length." });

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
                var old = await ReadSegmentAsync(connection, tx, segmentId, ct);
                if (old is null) return await Rollback(tx, Results.NotFound());
                if (old.Status == "removed")
                    return await Rollback(tx, Results.Conflict(new { message = "This segment has already been removed." }));
                if (request.RecoveredLengthMeters > old.LengthMeters)
                    return await Rollback(tx, Results.BadRequest(new { message = "Recovered length exceeds the registered segment length." }));
                if (request.RecoveredLengthMeters > 0 && old.LengthKind != "actual")
                    return await Rollback(tx, Results.Conflict(new { message = "A segment with estimated length cannot return cable stock." }));

                var now = DateTimeOffset.UtcNow;
                string? recoveryMovementNumber = null;
                if (request.RecoveredLengthMeters > 0)
                {
                    if (old.StockItemId is not null &&
                        old.StockItemId != request.RecoveredStockItemId)
                        return await Rollback(tx, Results.Conflict(new { message = "Recovered cable must be returned to the original stock item." }));

                    var stockItem = await ReadStockItemAsync(connection, tx, request.RecoveredStockItemId!, ct);
                    if (stockItem is null || !stockItem.IsActive || stockItem.TrackSerial || !IsMeterUnit(stockItem.Unit))
                        return await Rollback(tx, Results.BadRequest(new { message = "Recovered stock item must be active, measured in meters and not serial-tracked." }));
                    var warehouse = await ReadWarehouseAsync(connection, tx, request.RecoveryWarehouseId!, ct);
                    if (warehouse is null || !warehouse.IsActive)
                        return await Rollback(tx, Results.NotFound(new { message = "Active recovery warehouse not found." }));

                    await EnsureBalanceAsync(connection, tx, request.RecoveredStockItemId!, request.RecoveryWarehouseId!, now, ct);
                    recoveryMovementNumber = BuildStockMovementNumber(now);
                    await ExecuteAsync(connection, tx,
                        "UPDATE stock_balances SET quantity=quantity+$length,updated_at=$now WHERE item_id=$item AND warehouse_id=$warehouse;",
                        ct, ("$length", request.RecoveredLengthMeters), ("$now", now.ToString("O")),
                        ("$item", request.RecoveredStockItemId), ("$warehouse", request.RecoveryWarehouseId));
                    await InsertStockMovementAsync(connection, tx, recoveryMovementNumber, "receipt",
                        request.RecoveredStockItemId!, null, request.RecoveryWarehouseId,
                        request.RecoveredLengthMeters, old.CableNumber,
                        "استرجاع كابل من إزالة مقطع شبكة", context, now,
                        new { segmentId, request.Reason, originalIssueMovement = old.StockMovementNumber }, ct);
                }

                var oldSnapshot = Snapshot(old.RouteId, old.SequenceNumber, old.CableNumber,
                    old.FromType, old.FromId, old.FromPort, old.ToType, old.ToId, old.ToPort,
                    old.CableType, old.LengthMeters, old.LengthKind, old.Status,
                    old.StockItemId, old.StockWarehouseId, old.StockMovementNumber);
                var newSnapshot = Snapshot(old.RouteId, old.SequenceNumber, old.CableNumber,
                    old.FromType, old.FromId, old.FromPort, old.ToType, old.ToId, old.ToPort,
                    old.CableType, old.LengthMeters, old.LengthKind, "removed",
                    old.StockItemId, old.StockWarehouseId, recoveryMovementNumber);

                var metadata = new Dictionary<string, object?>
                {
                    ["removed_at"] = now,
                    ["removal_reason"] = request.Reason.Trim(),
                    ["recovered_length_m"] = request.RecoveredLengthMeters,
                    ["recovery_stock_item_id"] = request.RecoveredStockItemId,
                    ["recovery_warehouse_id"] = request.RecoveryWarehouseId,
                    ["recovery_movement_number"] = recoveryMovementNumber
                };
                await ExecuteAsync(connection, tx,
                    "UPDATE network_cable_route_segments SET status='removed',data_json=$data WHERE id=$id;",
                    ct, ("$data", JsonSerializer.Serialize(metadata)), ("$id", segmentId));

                await ExecuteAsync(connection, tx, """
                    INSERT INTO network_cable_route_segment_history
                    (id,segment_id,action,old_data_json,new_data_json,reason,stock_movement_number,actor_id,actor_username,created_at)
                    VALUES($id,$segment,$action,$old,$new,$reason,$movement,$actor,$username,$created);
                    """, ct, ("$id", Guid.NewGuid().ToString("D")), ("$segment", segmentId),
                    ("$action", "remove"), ("$old", oldSnapshot), ("$new", newSnapshot),
                    ("$reason", request.Reason.Trim()), ("$movement", recoveryMovementNumber),
                    ("$actor", context.User.FindFirst("sub")?.Value),
                    ("$username", context.User.Identity?.Name ?? "unknown"),
                    ("$created", now.ToString("O")));

                await InsertAuditAsync(connection, tx, context, "remove_network_cable_route_segment",
                    "network_cable_route_segments", segmentId,
                    new { old.CableNumber, request.Reason, request.RecoveredLengthMeters, recoveryMovementNumber },
                    now, ct);
                await tx.CommitAsync(ct);
                return Results.Ok(new { segmentId, status = "removed", recoveryMovementNumber });
            }
            catch (SqliteException error)
            {
                await tx.RollbackAsync(ct);
                return error.SqliteErrorCode == 19
                    ? Results.Conflict(new { message = "The route removal violates a stock or history integrity rule." })
                    : Results.Problem(title: "Cable route segment removal failed.", statusCode: 500);
            }
            catch
            {
                await tx.RollbackAsync(ct);
                throw;
            }
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static string? ValidateRequest(CreateRouteSegmentRequest request)
    {
        if (!EndpointTypes.Contains(request.FromType) || !EndpointTypes.Contains(request.ToType))
            return "Unsupported endpoint type.";
        if (string.IsNullOrWhiteSpace(request.FromId) || string.IsNullOrWhiteSpace(request.ToId))
            return "Both cable endpoint IDs are required.";
        if (request.FromType == request.ToType && request.FromId == request.ToId &&
            string.Equals(request.FromPort ?? "", request.ToPort ?? "", StringComparison.OrdinalIgnoreCase))
            return "A segment cannot connect a physical endpoint to itself.";
        if (request.SequenceNumber < 1) return "Sequence number must be positive.";
        if (string.IsNullOrWhiteSpace(request.CableNumber)) return "Cable number is required.";
        if (string.IsNullOrWhiteSpace(request.CableType)) return "Cable type is required.";
        if (request.LengthMeters <= 0) return "Cable length must be greater than zero.";
        if (request.LengthKind is not ("actual" or "estimated")) return "LengthKind must be actual or estimated.";
        if (request.Status is not null and not ("installed" or "spare" or "faulty" or "disconnected"))
            return "Invalid route segment status.";
        return null;
    }

    private static async Task<string?> ValidateEndpointsAsync(
        DbConnection c, DbTransaction tx, string fromType, string fromId, string? fromPort,
        string toType, string toId, string? toPort, CancellationToken ct)
    {
        if (!await EndpointExistsAsync(c, tx, fromType, fromId, ct)) return "The source endpoint does not exist.";
        if (!await EndpointExistsAsync(c, tx, toType, toId, ct)) return "The destination endpoint does not exist.";
        if (await EndpointOccupiedAsync(c, tx, fromType, fromId, fromPort, ct))
            return "The source port is already occupied by another installed or faulty cable.";
        if (await EndpointOccupiedAsync(c, tx, toType, toId, toPort, ct))
            return "The destination port is already occupied by another installed or faulty cable.";
        return null;
    }

    private static async Task<bool> EndpointExistsAsync(
        DbConnection c, DbTransaction tx, string type, string id, CancellationToken ct)
    {
        var table = type switch
        {
            "device" => "devices",
            "outlet_jack" or "outlet_back" => "network_outlet_jacks",
            "switch_port" => "network_switch_ports",
            "patch_panel_port" => "network_patch_panel_ports",
            _ => throw new InvalidOperationException("Unexpected endpoint type.")
        };
        return await ExistsAsync(c, tx, $"SELECT 1 FROM \"{table}\" WHERE id=$id LIMIT 1;", id, ct);
    }

    private static async Task<bool> EndpointOccupiedAsync(
        DbConnection c, DbTransaction tx, string type, string id, string? port, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = """
            SELECT 1 FROM network_cables
            WHERE status IN ('installed','faulty') AND
             ((endpoint_a_type=$type AND endpoint_a_id=$id AND COALESCE(endpoint_a_port,'')=COALESCE($port,''))
               OR (endpoint_b_type=$type AND endpoint_b_id=$id AND COALESCE(endpoint_b_port,'')=COALESCE($port,'')))
            UNION ALL
            SELECT 1 FROM network_cable_route_segments
            WHERE status IN ('installed','faulty') AND
             ((from_type=$type AND from_id=$id AND COALESCE(from_port,'')=COALESCE($port,''))
               OR (to_type=$type AND to_id=$id AND COALESCE(to_port,'')=COALESCE($port,'')))
            LIMIT 1;
            """;
        Add(command, "$type", type);
        Add(command, "$id", id);
        Add(command, "$port", port);
        return await command.ExecuteScalarAsync(ct) is not null;
    }

    private static async Task<RouteSegment?> ReadSegmentAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = "SELECT id,route_id,sequence_number,cable_number,from_type,from_id,from_port,to_type,to_id,to_port,cable_type,length_m,length_kind,status,stock_item_id,stock_warehouse_id,stock_movement_number FROM network_cable_route_segments WHERE id=$id;";
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new RouteSegment(reader.GetString(0), reader.GetString(1), reader.GetInt32(2),
                reader.GetString(3), reader.GetString(4), reader.GetString(5), Nullable(reader, 6),
                reader.GetString(7), reader.GetString(8), Nullable(reader, 9), reader.GetString(10),
                Convert.ToDecimal(reader.GetValue(11)), reader.GetString(12), reader.GetString(13),
                Nullable(reader, 14), Nullable(reader, 15), Nullable(reader, 16))
            : null;
    }

    private static async Task<StockItem?> ReadStockItemAsync(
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
        cmd.CommandText = "SELECT id,is_active FROM warehouses WHERE id=$id;";
        Add(cmd, "$id", id);
        await using var reader = await cmd.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new Warehouse(reader.GetString(0), reader.GetInt64(1) == 1)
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

    private static async Task InsertStockMovementAsync(
        DbConnection c, DbTransaction tx, string number, string movementType, string itemId,
        string? sourceWarehouse, string? destinationWarehouse, decimal quantity, string reference,
        string reason, HttpContext context, DateTimeOffset now, object details, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            INSERT INTO stock_movements
            (id,movement_number,movement_type,item_id,source_warehouse_id,destination_warehouse_id,
             quantity,reference_number,reason,actor_id,actor_username,data_json,created_at)
            VALUES($id,$number,$type,$item,$source,$destination,$quantity,$reference,$reason,$actor,$username,$data,$created);
            """, ct, ("$id", Guid.NewGuid().ToString("D")), ("$number", number), ("$type", movementType),
            ("$item", itemId), ("$source", sourceWarehouse), ("$destination", destinationWarehouse),
            ("$quantity", quantity), ("$reference", reference), ("$reason", reason),
            ("$actor", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"),
            ("$data", JsonSerializer.Serialize(details)), ("$created", now.ToString("O")));
    }

    private static string Snapshot(
        string routeId, int sequence, string number, string fromType, string fromId, string? fromPort,
        string toType, string toId, string? toPort, string cableType, decimal length, string lengthKind,
        string status, string? stockItem, string? warehouse, string? movement) =>
        JsonSerializer.Serialize(new Dictionary<string, object?>
        {
            ["route_id"] = routeId, ["sequence_number"] = sequence, ["cable_number"] = number,
            ["from_type"] = fromType, ["from_id"] = fromId, ["from_port"] = fromPort,
            ["to_type"] = toType, ["to_id"] = toId, ["to_port"] = toPort,
            ["cable_type"] = cableType, ["length_m"] = length, ["length_kind"] = lengthKind,
            ["status"] = status, ["stock_item_id"] = stockItem, ["stock_warehouse_id"] = warehouse,
            ["stock_movement_number"] = movement
        });

    private static async Task InsertAuditAsync(
        DbConnection c, DbTransaction tx, HttpContext context, string action,
        string entityType, string entityId, object details, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            INSERT INTO audit_logs(id,user_id,username,action,entity_type,entity_id,details_json,created_at)
            VALUES($id,$user,$username,$action,$entity,$entityId,$details,$created);
            """, ct, ("$id", Guid.NewGuid().ToString("D")),
            ("$user", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"),
            ("$action", action), ("$entity", entityType), ("$entityId", entityId),
            ("$details", JsonSerializer.Serialize(details)), ("$created", now.ToString("O")));
    }

    private static async Task<bool> ExistsAsync(
        DbConnection c, DbTransaction tx, string sql, string id, CancellationToken ct) =>
        await ScalarAsync(c, tx, sql, ct, ("$id", id)) is not null;

    private static async Task<object?> ScalarAsync(
        DbConnection c, DbTransaction tx, string sql, CancellationToken ct,
        params (string Name, object? Value)[] values)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = sql;
        foreach (var (name, value) in values) Add(command, name, value);
        return await command.ExecuteScalarAsync(ct);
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

    private static async Task InsertStockMovementAsync(
        DbConnection c, DbTransaction tx, string number, string movementType, string itemId,
        string? sourceWarehouse, string? destinationWarehouse, decimal quantity, string reference,
        string reason, HttpContext context, DateTimeOffset now, object details, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            INSERT INTO stock_movements
            (id,movement_number,movement_type,item_id,source_warehouse_id,destination_warehouse_id,
             quantity,reference_number,reason,actor_id,actor_username,data_json,created_at)
            VALUES($id,$number,$type,$item,$source,$destination,$quantity,$reference,$reason,$actor,$username,$data,$created);
            """, ct, ("$id", Guid.NewGuid().ToString("D")), ("$number", number), ("$type", movementType),
            ("$item", itemId), ("$source", sourceWarehouse), ("$destination", destinationWarehouse),
            ("$quantity", quantity), ("$reference", reference), ("$reason", reason),
            ("$actor", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"),
            ("$data", JsonSerializer.Serialize(details)), ("$created", now.ToString("O")));
    }

    private static async Task<int> ExecuteAsync(
        DbConnection c, DbTransaction tx, string sql, CancellationToken ct,
        (string Name, object? Value) value) =>
        ExecuteAsync(c, tx, sql, ct, new[] { value });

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

    private static bool IsMeterUnit(string unit) =>
        unit.Equals("متر", StringComparison.OrdinalIgnoreCase) ||
        unit.Equals("m", StringComparison.OrdinalIgnoreCase) ||
        unit.Equals("meter", StringComparison.OrdinalIgnoreCase) ||
        unit.Equals("metre", StringComparison.OrdinalIgnoreCase);

    private sealed record StockItem(string Id, string Unit, bool TrackSerial, bool IsActive);
    private sealed record Warehouse(string Id, bool IsActive);
    private sealed record StockBalance(decimal Quantity, decimal Reserved);
    private sealed record RouteSegment(
        string Id, string RouteId, int SequenceNumber, string CableNumber,
        string FromType, string FromId, string? FromPort, string ToType, string ToId,
        string? ToPort, string CableType, decimal LengthMeters, string LengthKind,
        string Status, string? StockItemId, string? StockWarehouseId, string? StockMovementNumber);
}

public sealed record CreateRouteSegmentRequest(
    string? Id, int SequenceNumber, string CableNumber,
    string FromType, string FromId, string? FromPort,
    string ToType, string ToId, string? ToPort,
    string CableType, decimal LengthMeters, string LengthKind, string? Status,
    string? StockItemId, string? StockWarehouseId);

public sealed record RemoveRouteSegmentRequest(
    string Reason, decimal RecoveredLengthMeters = 0,
    string? RecoveredStockItemId = null, string? RecoveryWarehouseId = null);
