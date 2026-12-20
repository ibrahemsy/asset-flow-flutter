using System.Data.Common;
using System.Text.Json;
using AssetFlow.Api.Data;
using Microsoft.Data.Sqlite;

using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class DataEndpoints
{
    private sealed record Resource(string Table, bool Writable = true);

    private static readonly IReadOnlyDictionary<string, Resource> Resources =
        new Dictionary<string, Resource>(StringComparer.OrdinalIgnoreCase)
        {
            ["devices"] = new("devices"),
            ["employees"] = new("employees"),
            ["departments"] = new("departments"),
            ["movements"] = new("movements", false),
            ["custody-cards"] = new("custody_cards", false),
            ["audit-logs"] = new("audit_logs", false),
            ["maintenance-tickets"] = new("maintenance_tickets"),
            ["phone-directory"] = new("phone_directory"),
            ["telecom-networks"] = new("telecom_networks"),
            ["network-switches"] = new("network_switches"),
            ["network-switch-ports"] = new("network_switch_ports"),
            ["network-buildings"] = new("network_buildings"),
            ["network-floors"] = new("network_floors"),
            ["network-rooms"] = new("network_rooms"),
            ["network-outlets"] = new("network_outlets"),
            ["network-outlet-jacks"] = new("network_outlet_jacks"),
            ["network-cables"] = new("network_cables", false),
            ["network-cable-history"] = new("network_cable_history", false),
            ["network-racks"] = new("network_racks"),
            ["network-patch-panels"] = new("network_patch_panels"),
            ["network-patch-panel-ports"] = new("network_patch_panel_ports"),
            ["network-cable-routes"] = new("network_cable_routes"),
            ["network-cable-route-segments"] = new("network_cable_route_segments"),
            ["network-cable-route-segment-history"] = new("network_cable_route_segment_history", false),
            ["custody-documents"] = new("custody_documents", false),
            ["custody-document-items"] = new("custody_document_items", false),
            ["device-components"] = new("device_components"),
            ["device-component-movements"] = new("device_component_movements", false),
            ["asset-accessories"] = new("asset_accessories"),
            ["accessory-movements"] = new("accessory_movements", false),
            ["asset-type-definitions"] = new("asset_type_definitions"),
            ["warehouses"] = new("warehouses"),
            ["stock-items"] = new("stock_items"),
            ["stock-balances"] = new("stock_balances", false),
            ["stock-movements"] = new("stock_movements", false),
            ["stock-item-compatibility"] = new("stock_item_compatibility"),
            ["stock-item-serials"] = new("stock_item_serials"),
            ["attachments"] = new("attachments", false),
            ["pending-requests"] = new("pending_requests", false)
        };

    public static IEndpointRouteBuilder MapDataEndpoints(this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapGet("/api/v1/meta/resources", () =>
            Results.Ok(Resources.Select(pair => new
            {
                name = pair.Key,
                writable = pair.Value.Writable
            }).OrderBy(item => item.name)))
            .RequireAuthorization();

        endpoints.MapGet("/api/v1/meta/resources/{resource}/schema", SchemaAsync)
            .RequireAuthorization();

        var group = endpoints.MapGroup("/api/v1/data").RequireAuthorization();
        group.MapGet("/{resource}", ListAsync);
        group.MapGet("/{resource}/{id}", GetAsync);
        group.MapPost("/{resource}", CreateAsync);
        group.MapPut("/{resource}/{id}", UpdateAsync);
        return endpoints;
    }

    private static async Task<IResult> SchemaAsync(
        string resource, AssetFlowDbContext db, CancellationToken cancellationToken)
    {
        if (!TryResolve(resource, out var definition)) return Results.NotFound();
        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(cancellationToken);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = $"PRAGMA table_info(\"{definition.Table}\");";
            await using var reader = await command.ExecuteReaderAsync(cancellationToken);
            var columns = new List<object>();
            while (await reader.ReadAsync(cancellationToken))
            {
                var name = reader.GetString(1);
                if (name is "id" or "created_at" or "updated_at" or "data_json" or "details_json")
                {
                    columns.Add(new
                    {
                        name,
                        type = reader.GetString(2),
                        required = reader.GetInt64(3) == 1,
                        primaryKey = reader.GetInt64(5) == 1,
                        defaultValue = reader.IsDBNull(4) ? null : reader.GetString(4),
                        system = true
                    });
                    continue;
                }
                columns.Add(new
                {
                    name,
                    type = reader.GetString(2),
                    required = reader.GetInt64(3) == 1,
                    primaryKey = reader.GetInt64(5) == 1,
                    defaultValue = reader.IsDBNull(4) ? null : reader.GetString(4),
                    system = false
                });
            }
            return Results.Ok(new { resource, writable = definition.Writable, columns });
        }
        finally
        {
            if (openedHere) await connection.CloseAsync();
        }
    }

    private static async Task<IResult> ListAsync(
        string resource, int? limit, int? offset, AssetFlowDbContext db, CancellationToken cancellationToken)
    {
        if (!TryResolve(resource, out var definition)) return Results.NotFound();
        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(cancellationToken);
        try
        {
            var safeLimit = Math.Clamp(limit ?? 100, 1, 500);
            var safeOffset = Math.Max(offset ?? 0, 0);
            await using var command = connection.CreateCommand();
            command.CommandText = $"SELECT * FROM \"{definition.Table}\" ORDER BY rowid LIMIT $limit OFFSET $offset;";
            Add(command, "$limit", safeLimit);
            Add(command, "$offset", safeOffset);
            var items = await ReadRowsAsync(command, cancellationToken);
            return Results.Ok(new { items, limit = safeLimit, offset = safeOffset, count = items.Count });
        }
        finally
        {
            if (openedHere) await connection.CloseAsync();
        }
    }

    private static async Task<IResult> GetAsync(
        string resource, string id, AssetFlowDbContext db, CancellationToken cancellationToken)
    {
        if (!TryResolve(resource, out var definition)) return Results.NotFound();
        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(cancellationToken);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = $"SELECT * FROM \"{definition.Table}\" WHERE id = $id LIMIT 1;";
            Add(command, "$id", id);
            var items = await ReadRowsAsync(command, cancellationToken);
            return items.Count == 0 ? Results.NotFound() : Results.Ok(items[0]);
        }
        finally
        {
            if (openedHere) await connection.CloseAsync();
        }
    }

    private static async Task<IResult> CreateAsync(
        string resource, HttpContext context, AssetFlowDbContext db, CancellationToken cancellationToken)
    {
        if (!CanWrite(context.User)) return Results.Forbid();
        if (!TryResolve(resource, out var definition)) return Results.NotFound();
        if (!definition.Writable) return Results.Problem(
            title: "This record type is managed by a dedicated workflow.",
            statusCode: StatusCodes.Status405MethodNotAllowed);

        JsonDocument document;
        try { document = await JsonDocument.ParseAsync(context.Request.Body, cancellationToken: cancellationToken); }
        catch (JsonException) { return Results.BadRequest(new { message = "The request body must be a JSON object." }); }
        using (document)
        {
            if (document.RootElement.ValueKind != JsonValueKind.Object)
                return Results.BadRequest(new { message = "The request body must be a JSON object." });

            var connection = db.Database.GetDbConnection();
            var openedHere = connection.State != System.Data.ConnectionState.Open;
            if (openedHere) await connection.OpenAsync(cancellationToken);
            try
            {
                var columns = await GetColumnsAsync(connection, definition.Table, cancellationToken);
                var values = ParseValues(document.RootElement);
                var invalid = values.Keys.Where(key => !columns.Contains(key)).ToArray();
                if (invalid.Length > 0)
                    return Results.BadRequest(new { message = "Unknown fields.", fields = invalid });

                var id = values.TryGetValue("id", out var suppliedId) && suppliedId is string idText &&
                         !string.IsNullOrWhiteSpace(idText)
                    ? idText : Guid.NewGuid().ToString("D");
                values["id"] = id;
                SetTimestampIfMissing(values, columns, "created_at");
                SetTimestampIfMissing(values, columns, "updated_at");

                await using var transaction = await connection.BeginTransactionAsync(cancellationToken);
                try
                {
                    var names = values.Keys.ToArray();
                    await using var insert = connection.CreateCommand();
                    insert.Transaction = transaction;
                    insert.CommandText = $"INSERT INTO \"{definition.Table}\" ({string.Join(", ", names.Select(Quote))}) VALUES ({string.Join(", ", names.Select((_, i) => "$p" + i))});";
                    for (var i = 0; i < names.Length; i++) Add(insert, "$p" + i, values[names[i]]);
                    await insert.ExecuteNonQueryAsync(cancellationToken);
                    await InsertAuditAsync(connection, transaction, context, "create", definition.Table, id, values, cancellationToken);
                    await transaction.CommitAsync(cancellationToken);
                    return Results.Created($"/api/v1/data/{resource}/{id}", new { id });
                }
                catch (SqliteException error)
                {
                    await transaction.RollbackAsync(cancellationToken);
                    return ConstraintResult(error);
                }
            }
            finally
            {
                if (openedHere) await connection.CloseAsync();
            }
        }
    }

    private static async Task<IResult> UpdateAsync(
        string resource, string id, HttpContext context, AssetFlowDbContext db, CancellationToken cancellationToken)
    {
        if (!CanWrite(context.User)) return Results.Forbid();
        if (!TryResolve(resource, out var definition)) return Results.NotFound();
        if (!definition.Writable) return Results.Problem(
            title: "This record type is managed by a dedicated workflow.",
            statusCode: StatusCodes.Status405MethodNotAllowed);

        JsonDocument document;
        try { document = await JsonDocument.ParseAsync(context.Request.Body, cancellationToken: cancellationToken); }
        catch (JsonException) { return Results.BadRequest(new { message = "The request body must be a JSON object." }); }
        using (document)
        {
            if (document.RootElement.ValueKind != JsonValueKind.Object)
                return Results.BadRequest(new { message = "The request body must be a JSON object." });

            var connection = db.Database.GetDbConnection();
            var openedHere = connection.State != System.Data.ConnectionState.Open;
            if (openedHere) await connection.OpenAsync(cancellationToken);
            try
            {
                var columns = await GetColumnsAsync(connection, definition.Table, cancellationToken);
                var values = ParseValues(document.RootElement);
                if (values.TryGetValue("id", out var suppliedId) && !string.Equals(suppliedId?.ToString(), id, StringComparison.Ordinal))
                    return Results.BadRequest(new { message = "The id in the request body does not match the URL." });
                values.Remove("id");
                values.Remove("created_at");
                if (columns.Contains("updated_at")) values["updated_at"] = DateTimeOffset.UtcNow.ToString("O");
                var invalid = values.Keys.Where(key => !columns.Contains(key)).ToArray();
                if (invalid.Length > 0)
                    return Results.BadRequest(new { message = "Unknown fields.", fields = invalid });
                if (values.Count == 0) return Results.BadRequest(new { message = "At least one field is required." });

                await using var transaction = await connection.BeginTransactionAsync(cancellationToken);
                try
                {
                    await using var exists = connection.CreateCommand();
                    exists.Transaction = transaction;
                    exists.CommandText = $"SELECT 1 FROM \"{definition.Table}\" WHERE id=$id LIMIT 1;";
                    Add(exists, "$id", id);
                    if (await exists.ExecuteScalarAsync(cancellationToken) is null)
                    {
                        await transaction.RollbackAsync(cancellationToken);
                        return Results.NotFound();
                    }

                    var names = values.Keys.ToArray();
                    await using var update = connection.CreateCommand();
                    update.Transaction = transaction;
                    update.CommandText = $"UPDATE \"{definition.Table}\" SET {string.Join(", ", names.Select((name, i) => Quote(name) + "=$p" + i))} WHERE id=$id;";
                    for (var i = 0; i < names.Length; i++) Add(update, "$p" + i, values[names[i]]);
                    Add(update, "$id", id);
                    await update.ExecuteNonQueryAsync(cancellationToken);
                    await InsertAuditAsync(connection, transaction, context, "update", definition.Table, id, values, cancellationToken);
                    await transaction.CommitAsync(cancellationToken);
                    return Results.Ok(new { id, updated = true });
                }
                catch (SqliteException error)
                {
                    await transaction.RollbackAsync(cancellationToken);
                    return ConstraintResult(error);
                }
            }
            finally
            {
                if (openedHere) await connection.CloseAsync();
            }
        }
    }

    private static bool TryResolve(string resource, out Resource resourceDefinition) =>
        Resources.TryGetValue(resource, out resourceDefinition!);

    private static bool CanWrite(System.Security.Claims.ClaimsPrincipal user) =>
        user.IsInRole("director") || user.IsInRole("technician");

    private static async Task<HashSet<string>> GetColumnsAsync(
        DbConnection connection, string table, CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.CommandText = $"PRAGMA table_info(\"{table}\");";
        await using var reader = await command.ExecuteReaderAsync(cancellationToken);
        var columns = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        while (await reader.ReadAsync(cancellationToken))
            columns.Add(reader.GetString(1));
        return columns;
    }

    private static async Task<List<Dictionary<string, object?>>> ReadRowsAsync(
        DbCommand command, CancellationToken cancellationToken)
    {
        await using var reader = await command.ExecuteReaderAsync(cancellationToken);
        var result = new List<Dictionary<string, object?>>();
        while (await reader.ReadAsync(cancellationToken))
        {
            var item = new Dictionary<string, object?>(StringComparer.OrdinalIgnoreCase);
            for (var i = 0; i < reader.FieldCount; i++)
            {
                var value = reader.IsDBNull(i) ? null : reader.GetValue(i);
                item[reader.GetName(i)] = value is byte[] bytes ? Convert.ToBase64String(bytes) : value;
            }
            result.Add(item);
        }
        return result;
    }

    private static Dictionary<string, object?> ParseValues(JsonElement element)
    {
        var values = new Dictionary<string, object?>(StringComparer.OrdinalIgnoreCase);
        foreach (var property in element.EnumerateObject())
        {
            values[property.Name] = property.Value.ValueKind switch
            {
                JsonValueKind.Null or JsonValueKind.Undefined => null,
                JsonValueKind.String => property.Value.GetString(),
                JsonValueKind.True => 1,
                JsonValueKind.False => 0,
                JsonValueKind.Number when property.Value.TryGetInt64(out var integer) => integer,
                JsonValueKind.Number => property.Value.GetDouble(),
                JsonValueKind.Array or JsonValueKind.Object => property.Value.GetRawText(),
                _ => property.Value.GetRawText()
            };
        }
        return values;
    }

    private static void SetTimestampIfMissing(
        IDictionary<string, object?> values, ISet<string> columns, string name)
    {
        if (columns.Contains(name) && !values.ContainsKey(name))
            values[name] = DateTimeOffset.UtcNow.ToString("O");
    }

    private static string Quote(string identifier) => "\"" + identifier.Replace("\"", "\"\"") + "\"";

    private static void Add(DbCommand command, string name, object? value)
    {
        var parameter = command.CreateParameter();
        parameter.ParameterName = name;
        parameter.Value = value ?? DBNull.Value;
        command.Parameters.Add(parameter);
    }

    private static async Task InsertAuditAsync(
        DbConnection connection, DbTransaction transaction, HttpContext context,
        string action, string entityType, string entityId,
        IReadOnlyDictionary<string, object?> details, CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = """
            INSERT INTO audit_logs(id, user_id, username, action, entity_type, entity_id, details_json, created_at)
            VALUES($id, $userId, $username, $action, $entity, $entityId, $details, $created);
            """;
        Add(command, "$id", Guid.NewGuid().ToString("D"));
        Add(command, "$userId", context.User.FindFirst("sub")?.Value);
        Add(command, "$username", context.User.Identity?.Name ?? "unknown");
        Add(command, "$action", action);
        Add(command, "$entity", entityType);
        Add(command, "$entityId", entityId);
        Add(command, "$details", JsonSerializer.Serialize(details));
        Add(command, "$created", DateTimeOffset.UtcNow.ToString("O"));
        await command.ExecuteNonQueryAsync(cancellationToken);
    }

    private static IResult ConstraintResult(SqliteException error) =>
        error.SqliteErrorCode == 19
            ? Results.Conflict(new { message = "The change violates a uniqueness or data-integrity rule." })
            : Results.Problem(title: "The database operation failed.", statusCode: StatusCodes.Status500InternalServerError);
}
