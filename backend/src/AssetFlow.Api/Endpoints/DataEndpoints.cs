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
            ["network-cable-route-segments"] = new("network_cable_route_segments", false),
            ["network-cable-route-segment-history"] = new("network_cable_route_segment_history", false),
            ["employee-department-movements"] = new("employee_department_movements", false),
            ["custody-documents"] = new("custody_documents", false),
            ["custody-document-items"] = new("custody_document_items", false),
            ["device-components"] = new("device_components", false),
            ["device-component-movements"] = new("device_component_movements", false),
            ["asset-accessories"] = new("asset_accessories"),
            ["accessory-movements"] = new("accessory_movements", false),
            ["asset-type-definitions"] = new("asset_type_definitions"),
            ["warehouses"] = new("warehouses"),
            ["stock-items"] = new("stock_items"),
            ["stock-balances"] = new("stock_balances", false),
            ["stock-movements"] = new("stock_movements", false),
            ["stock-item-compatibility"] = new("stock_item_compatibility"),
            ["stock-item-serials"] = new("stock_item_serials", false),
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
        string resource, int? limit, int? offset, HttpContext context,
        AssetFlowDbContext db, CancellationToken cancellationToken)
    {
        if (!TryResolve(resource, out var definition)) return Results.NotFound();
        var isDirector = context.User.IsInRole("director");
        if (definition.Table == "audit_logs" && !isDirector) return Results.Forbid();
        var restrictRequests = definition.Table == "pending_requests" && !isDirector;
        var requesterId = context.User.FindFirst("sub")?.Value;
        if (restrictRequests && string.IsNullOrWhiteSpace(requesterId)) return Results.Unauthorized();

        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(cancellationToken);
        try
        {
            var safeLimit = Math.Clamp(limit ?? 100, 1, 500);
            var safeOffset = Math.Max(offset ?? 0, 0);
            await using var command = connection.CreateCommand();
            command.CommandText = restrictRequests
                ? $"SELECT * FROM \"{definition.Table}\" WHERE requested_by=$requester ORDER BY rowid LIMIT $limit OFFSET $offset;"
                : $"SELECT * FROM \"{definition.Table}\" ORDER BY rowid LIMIT $limit OFFSET $offset;";
            if (restrictRequests) Add(command, "$requester", requesterId);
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
        string resource, string id, HttpContext context, AssetFlowDbContext db,
        CancellationToken cancellationToken)
    {
        if (!TryResolve(resource, out var definition)) return Results.NotFound();
        var isDirector = context.User.IsInRole("director");
        if (definition.Table == "audit_logs" && !isDirector) return Results.Forbid();
        var restrictRequests = definition.Table == "pending_requests" && !isDirector;
        var requesterId = context.User.FindFirst("sub")?.Value;
        if (restrictRequests && string.IsNullOrWhiteSpace(requesterId)) return Results.Unauthorized();

        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(cancellationToken);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = restrictRequests
                ? $"SELECT * FROM \"{definition.Table}\" WHERE id=$id AND requested_by=$requester LIMIT 1;"
                : $"SELECT * FROM \"{definition.Table}\" WHERE id = $id LIMIT 1;";
            Add(command, "$id", id);
            if (restrictRequests) Add(command, "$requester", requesterId);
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

                var businessError = await ValidateCreateRulesAsync(connection, definition.Table, values, cancellationToken);
                if (businessError is not null) return Results.ValidationProblem(businessError);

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

                var businessError = await ValidateUpdateRulesAsync(connection, definition.Table, id, values, cancellationToken);
                if (businessError is not null) return Results.ValidationProblem(businessError);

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

    private static async Task<Dictionary<string, string[]>?> ValidateCreateRulesAsync(
        DbConnection connection, string table, IDictionary<string, object?> values,
        CancellationToken cancellationToken)
    {
        var errors = new Dictionary<string, string[]>();
        string? Text(string key) => values.TryGetValue(key, out var value) ? value?.ToString() : null;
        if (table == "devices")
        {
            if (!string.IsNullOrWhiteSpace(Text("assigned_employee")) ||
                !string.IsNullOrWhiteSpace(Text("assigned_employee_id")))
                errors["assigned_employee"] = ["تسليم الأصل يجب أن يتم عبر محضر عهدة معتمد."];
            var status = Text("status");
            if (!string.IsNullOrWhiteSpace(status) && status is not ("متاح" or "available"))
                errors["status"] = ["يجب إنشاء الأصل بحالة متاح. استخدم عملية العهدة أو الصيانة لتغيير الحالة."];
        }
        if (table == "employees")
        {
            var departmentId = Text("department_id");
            var departmentName = Text("department")?.Trim();
            if (!string.IsNullOrWhiteSpace(departmentName) && string.IsNullOrWhiteSpace(departmentId))
                errors["department_id"] = ["اختر القسم من الأقسام المعتمدة."];
            if (!string.IsNullOrWhiteSpace(departmentId))
            {
                await using var department = connection.CreateCommand();
                department.CommandText = "SELECT name FROM departments WHERE id=$id AND is_active=1 LIMIT 1;";
                Add(department, "$id", departmentId);
                var actualName = await department.ExecuteScalarAsync(cancellationToken) as string;
                if (actualName is null)
                    errors["department_id"] = ["القسم المحدد غير موجود أو غير نشط."];
                else if (!string.Equals(actualName.Trim(), departmentName?.Trim(), StringComparison.OrdinalIgnoreCase))
                    errors["department"] = ["اسم القسم لا يطابق القسم المحدد."];
            }
        }
        if (table == "network_switches")
        {
            var count = ParseInteger(values.TryGetValue("ports_count", out var raw) ? raw : null);
            if (count is null or < 1 or > 4096)
                errors["ports_count"] = ["عدد منافذ السويتش يجب أن يكون بين 1 و4096."];
        }
        if (table == "network_switch_ports")
        {
            var switchId = Text("switch_id");
            var portNumber = ParseInteger(values.TryGetValue("port_number", out var rawPort) ? rawPort : null);
            if (string.IsNullOrWhiteSpace(switchId) || portNumber is null or < 1)
                errors["port_number"] = ["يجب تحديد السويتش ورقم منفذ صحيح."];
            else
            {
                await using var switchQuery = connection.CreateCommand();
                switchQuery.CommandText = "SELECT ports_count FROM network_switches WHERE id=$id LIMIT 1;";
                Add(switchQuery, "$id", switchId);
                var portCount = await switchQuery.ExecuteScalarAsync(cancellationToken);
                if (portCount is null)
                    errors["switch_id"] = ["السويتش المحدد غير موجود."];
                else if (portNumber > Convert.ToInt32(portCount))
                    errors["port_number"] = ["رقم المنفذ يتجاوز عدد منافذ السويتش."];
            }
        }
        if (table == "asset_accessories")
        {
            if (!string.IsNullOrWhiteSpace(Text("device_id")) ||
                !string.IsNullOrWhiteSpace(Text("assigned_employee")))
                errors["device_id"] = ["إرفاق الملحق أو إسناده لموظف يجب أن يتم عبر عملية حركة ملحقات معتمدة."];
            var status = Text("status");
            if (!string.IsNullOrWhiteSpace(status) && status != "available")
                errors["status"] = ["يجب إنشاء الملحق بحالة available أولاً."];
        }
        return errors.Count == 0 ? null : errors;
    }

    private static async Task<Dictionary<string, string[]>?> ValidateUpdateRulesAsync(
        DbConnection connection, string table, string id, IDictionary<string, object?> values,
        CancellationToken cancellationToken)
    {
        var errors = new Dictionary<string, string[]>();
        if (table == "devices" &&
            values.Keys.Any(key => key is "assigned_employee" or "assigned_employee_id" or "status"))
            errors["status"] = ["لا يمكن تغيير المستلم أو حالة الحيازة من تعديل بيانات الأصل؛ استخدم عمليات العهدة والصيانة المخصصة."];

        if (table == "employees" && values.Keys.Any(key => key is "department" or "department_id"))
            errors["department_id"] = ["تغيير القسم يجب أن يتم عبر عملية نقل القسم حتى يُحفظ سجل التنقلات."];

        if (table == "asset_accessories" &&
            values.Keys.Any(key => key is "device_id" or "assigned_employee" or "assigned_employee_id" or "status" or "warehouse_id"))
            errors["status"] = ["تغيير حالة الملحق أو موقعه أو الموظف المرتبط به يجب أن يتم عبر حركة ملحقات مخصصة."];

        if (table == "network_switches" && values.TryGetValue("ports_count", out var rawCount))
        {
            var count = ParseInteger(rawCount);
            if (count is null or < 1 or > 4096)
                errors["ports_count"] = ["عدد منافذ السويتش يجب أن يكون بين 1 و4096."];
            else
            {
                await using var highest = connection.CreateCommand();
                highest.CommandText = "SELECT MAX(port_number) FROM network_switch_ports WHERE switch_id=$id;";
                Add(highest, "$id", id);
                var used = await highest.ExecuteScalarAsync(cancellationToken);
                if (used is not null and not DBNull && Convert.ToInt32(used) > count)
                    errors["ports_count"] = ["لا يمكن تقليل عدد المنافذ إلى أقل من أعلى منفذ مسجل."];
            }
        }

        if (table == "network_switch_ports" && values.TryGetValue("port_number", out var rawPort))
        {
            var portNumber = ParseInteger(rawPort);
            var switchId = values.TryGetValue("switch_id", out var rawSwitch) ? rawSwitch?.ToString() : null;
            if (portNumber is null or < 1)
                errors["port_number"] = ["رقم المنفذ يجب أن يكون موجباً."];
            else
            {
                string? currentSwitch = switchId;
                if (currentSwitch is null)
                {
                    await using var existing = connection.CreateCommand();
                    existing.CommandText = "SELECT switch_id FROM network_switch_ports WHERE id=$id;";
                    Add(existing, "$id", id);
                    currentSwitch = await existing.ExecuteScalarAsync(cancellationToken) as string;
                }
                await using var switchQuery = connection.CreateCommand();
                switchQuery.CommandText = "SELECT ports_count FROM network_switches WHERE id=$id;";
                Add(switchQuery, "$id", currentSwitch);
                var maximum = await switchQuery.ExecuteScalarAsync(cancellationToken);
                if (maximum is null || portNumber > Convert.ToInt32(maximum))
                    errors["port_number"] = ["رقم المنفذ يتجاوز عدد منافذ السويتش المحدد."];
            }
        }

        return errors.Count == 0 ? null : errors;
    }

    private static int? ParseInteger(object? value)
    {
        if (value is null) return null;
        if (value is int integer) return integer;
        return int.TryParse(value.ToString(), out var parsed) ? parsed : null;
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
