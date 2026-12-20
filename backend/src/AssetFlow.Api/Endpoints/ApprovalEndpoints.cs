using System.Data.Common;
using System.Text.Json;
using AssetFlow.Api.Data;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class ApprovalEndpoints
{
    private static readonly IReadOnlyDictionary<string, HashSet<string>> AllowedColumns =
        new Dictionary<string, HashSet<string>>(StringComparer.OrdinalIgnoreCase)
        {
            ["employees"] = ["employee_number", "full_name", "department", "department_id", "job_title", "phone", "email", "status", "data_json"],
            ["devices"] = ["asset_number", "barcode", "serial_number", "name", "category", "status", "location", "assigned_employee", "data_json"],
            ["custody_cards"] = ["card_number", "employee_name", "status", "data_json"],
            ["maintenance_tickets"] = ["ticket_number", "device_id", "status", "report_date", "data_json"],
            ["phone_directory"] = ["phone_number", "employee_name", "data_json"],
            ["telecom_networks"] = ["name", "type", "data_json"],
            ["network_switches"] = ["switch_number", "name", "ports_count", "data_json"]
        };

    private static readonly IReadOnlyDictionary<string, string[]> RequiredColumns =
        new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase)
        {
            ["employees"] = ["employee_number", "full_name", "status"],
            ["devices"] = ["name"],
            ["custody_cards"] = ["card_number", "employee_name", "status"],
            ["maintenance_tickets"] = ["status", "report_date"],
            ["phone_directory"] = ["phone_number", "employee_name"],
            ["telecom_networks"] = ["name"],
            ["network_switches"] = ["switch_number", "name", "ports_count"]
        };

    public static IEndpointRouteBuilder MapApprovalEndpoints(this IEndpointRouteBuilder endpoints)
    {
        var group = endpoints.MapGroup("/api/v1/approvals").RequireAuthorization();
        group.MapGet("/", ListAsync);
        group.MapPost("/", CreateAsync);
        group.MapPost("/{id}/review", ReviewAsync).RequireAuthorization("Administrator");
        return endpoints;
    }

    private static async Task<IResult> ListAsync(
        int? limit, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            var isDirector = context.User.IsInRole("director");
            var requesterId = context.User.FindFirst("sub")?.Value;
            if (!isDirector && string.IsNullOrWhiteSpace(requesterId))
                return Results.Forbid();

            await using var command = connection.CreateCommand();
            command.CommandText = isDirector
                ? "SELECT * FROM pending_requests ORDER BY created_at DESC LIMIT $limit;"
                : "SELECT * FROM pending_requests WHERE requested_by=$requester ORDER BY created_at DESC LIMIT $limit;";
            Add(command, "$limit", Math.Clamp(limit ?? 100, 1, 500));
            if (!isDirector) Add(command, "$requester", requesterId);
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
        var requestType = request.RequestType?.Trim().ToLowerInvariant();
        var entityType = request.EntityType?.Trim().ToLowerInvariant();
        if (requestType is not ("upsert" or "delete"))
            return Results.BadRequest(new { message = "requestType must be upsert or delete." });
        if (entityType is null || !AllowedColumns.ContainsKey(entityType))
            return Results.BadRequest(new { message = "The requested entity type is not eligible for approval." });
        if (request.Data.ValueKind != JsonValueKind.Object)
            return Results.BadRequest(new { message = "Approval data must be a JSON object." });

        var data = request.Data;
        if (!data.TryGetProperty("action", out var action) ||
            action.ValueKind != JsonValueKind.String ||
            !string.Equals(action.GetString(), requestType, StringComparison.OrdinalIgnoreCase))
            return Results.BadRequest(new { message = "Approval payload action must match requestType." });
        if (!data.TryGetProperty("table", out var table) ||
            table.ValueKind != JsonValueKind.String ||
            !string.Equals(table.GetString(), entityType, StringComparison.OrdinalIgnoreCase))
            return Results.BadRequest(new { message = "Approval payload table must match entityType." });

        if (requestType == "upsert")
        {
            if (!data.TryGetProperty("values", out var values) || values.ValueKind != JsonValueKind.Object)
                return Results.BadRequest(new { message = "Upsert approval requires a values object." });
            var converted = ReadValues(values);
            var validation = ValidateValues(entityType, converted);
            if (validation is not null) return Results.BadRequest(new { message = validation });
        }
        if (request.EntityId is { Length: > 128 })
            return Results.BadRequest(new { message = "Entity ID is too long." });

        var requesterId = context.User.FindFirst("sub")?.Value;
        if (string.IsNullOrWhiteSpace(requesterId))
            return Results.Unauthorized();

        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var tx = await connection.BeginTransactionAsync(ct);
            try
            {
                var id = Guid.NewGuid().ToString("D");
                var now = DateTimeOffset.UtcNow.ToString("O");
                await ExecuteAsync(connection, tx, """
                    INSERT INTO pending_requests
                    (id,request_type,entity_type,entity_id,requested_by,status,
                     reviewed_by,reviewed_at,data_json,created_at)
                    VALUES($id,$type,$entityType,$entityId,$requester,'pending',NULL,NULL,$data,$created);
                    """, ct,
                    ("$id", id), ("$type", requestType), ("$entityType", entityType),
                    ("$entityId", request.EntityId), ("$requester", requesterId),
                    ("$data", request.Data.GetRawText()), ("$created", now));
                await AuditAsync(connection, tx, context, "create_approval_request", id,
                    new { requestType, entityType, request.EntityId }, now, ct);
                await tx.CommitAsync(ct);
                return Results.Created($"/api/v1/approvals/{id}", new { id, status = "pending" });
            }
            catch (SqliteException error) when (error.SqliteErrorCode == 19)
            {
                await tx.RollbackAsync(ct);
                return Results.Conflict(new { message = "The approval request conflicts with an existing or invalid reference." });
            }
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> ReviewAsync(
        string id, ReviewApprovalRequest request, HttpContext context,
        AssetFlowDbContext db, CancellationToken ct)
    {
        var decision = request.Decision?.Trim().ToLowerInvariant();
        if (decision is not ("approved" or "rejected"))
            return Results.BadRequest(new { message = "Decision must be approved or rejected." });

        var reviewerId = context.User.FindFirst("sub")?.Value;
        var reviewerName = context.User.Identity?.Name ?? "unknown";
        if (string.IsNullOrWhiteSpace(reviewerId)) return Results.Unauthorized();

        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var tx = await connection.BeginTransactionAsync(ct);
            try
            {
                var pending = await ReadPendingAsync(connection, tx, id, ct);
                if (pending is null)
                    return await Rollback(tx, Results.NotFound());
                if (pending.Status != "pending")
                    return await Rollback(tx, Results.Conflict(new { message = "This request has already been reviewed." }));

                var now = DateTimeOffset.UtcNow.ToString("O");
                string? applyMessage = null;
                if (decision == "approved")
                {
                    applyMessage = await ApplyApprovedRequestAsync(connection, tx, pending, now, ct);
                    if (applyMessage is not null)
                        return await Rollback(tx, Results.Conflict(new { message = applyMessage }));
                }

                var updated = await ExecuteAsync(connection, tx, """
                    UPDATE pending_requests
                    SET status=$status,reviewed_by=$reviewer,reviewed_at=$now,
                        data_json=$data
                    WHERE id=$id AND status='pending';
                    """, ct, ("$status", decision), ("$reviewer", reviewerId),
                    ("$now", now), ("$data", AddReviewReason(pending.DataJson, request.Reason)),
                    ("$id", id));
                if (updated != 1)
                    return await Rollback(tx, Results.Conflict(new { message = "The request changed while being reviewed." }));

                await AuditAsync(connection, tx, context, "review_approval_request", id,
                    new { decision, reason = request.Reason, entityType = pending.EntityType, entityId = pending.EntityId },
                    now, ct);
                await tx.CommitAsync(ct);
                return Results.Ok(new { id, status = decision, reviewedAt = now, applied = decision == "approved" });
            }
            catch (SqliteException error) when (error.SqliteErrorCode == 19)
            {
                await tx.RollbackAsync(ct);
                return Results.Conflict(new { message = "The approved change violates a database relationship or uniqueness rule.", diagnostic = error.Message });
            }
            catch
            {
                await tx.RollbackAsync(ct);
                throw;
            }
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<string?> ApplyApprovedRequestAsync(
        DbConnection c, DbTransaction tx, PendingApproval request, string now, CancellationToken ct)
    {
        if (!AllowedColumns.TryGetValue(request.EntityType, out var allowed))
            return "This request type is no longer eligible for approval.";
        using var document = JsonDocument.Parse(request.DataJson);
        var data = document.RootElement;
        if (data.ValueKind != JsonValueKind.Object ||
            !data.TryGetProperty("action", out var actionElement) ||
            actionElement.GetString() != request.RequestType ||
            !data.TryGetProperty("table", out var tableElement) ||
            !string.Equals(tableElement.GetString(), request.EntityType, StringComparison.OrdinalIgnoreCase))
            return "The request payload is invalid or does not match its record type.";
        if (string.IsNullOrWhiteSpace(request.EntityId))
            return "The request has no target record ID.";

        if (request.RequestType == "delete")
            return await ApplyDeleteAsync(c, tx, request.EntityType, request.EntityId, ct);
        if (request.RequestType != "upsert" ||
            !data.TryGetProperty("values", out var rawValues) ||
            rawValues.ValueKind != JsonValueKind.Object)
            return "Only validated upsert or delete requests may be approved.";

        var values = ReadValues(rawValues);
        var validation = ValidateValues(request.EntityType, values);
        if (validation is not null) return validation;

        var exists = await ExistsAsync(c, tx, request.EntityType, request.EntityId, ct);
        if (request.EntityType == "devices")
        {
            var current = exists
                ? await ReadDeviceCustodyStateAsync(c, tx, request.EntityId, ct)
                : null;
            var requestedEmployee = values.TryGetValue("assigned_employee", out var assignee)
                ? assignee?.ToString()?.Trim()
                : current?.AssignedEmployee?.Trim();
            var requestedStatus = values.TryGetValue("status", out var status)
                ? status?.ToString()?.Trim()
                : current?.Status?.Trim();
            if (!exists && (!string.IsNullOrEmpty(requestedEmployee) || requestedStatus != "متاح"))
                return "A device cannot be created already assigned or in a non-available status.";
            if (exists &&
                ((values.ContainsKey("assigned_employee") && requestedEmployee != current?.AssignedEmployee?.Trim()) ||
                 (values.ContainsKey("status") && requestedStatus != current?.Status?.Trim())))
                return "Custody or availability changes must use an approved custody document, not an edit request.";
        }
        if (request.EntityType == "employees" && exists &&
            values.TryGetValue("department", out var requestedDepartment))
        {
            var currentDepartment = await ScalarAsync(c, tx,
                "SELECT department FROM employees WHERE id=$id;", ct, ("$id", request.EntityId));
            if (!string.Equals(requestedDepartment?.ToString()?.Trim(), currentDepartment?.ToString()?.Trim(), StringComparison.Ordinal))
                return "Employee department changes must use the department transfer workflow.";
        }
        if (request.EntityType == "network_switches" && values.TryGetValue("ports_count", out var portCount))
        {
            if (portCount is not long && portCount is not int)
                return "Switch port count must be an integer.";
            var count = Convert.ToInt32(portCount);
            if (exists)
            {
                var maxPort = await ScalarAsync(c, tx,
                    "SELECT MAX(port_number) FROM network_switch_ports WHERE switch_id=$id;",
                    ct, ("$id", request.EntityId));
                if (maxPort is not null && Convert.ToInt32(maxPort) > count)
                    return "The switch port count cannot be reduced below an already registered port.";
            }
        }

        var timestamped = request.EntityType is "employees" or "devices" or "custody_cards" or
            "phone_directory" or "telecom_networks" or "network_switches";
        var columns = values.Keys.ToList();
        if (exists)
        {
            if (timestamped) columns.Add("updated_at");
            if (columns.Count == 0) return "The request contains no changes.";
            var assignments = columns.Select((column, index) => $"\"{column}\"=$p{index}").ToList();
            await using var command = c.CreateCommand();
            command.Transaction = tx;
            command.CommandText = $"UPDATE \"{request.EntityType}\" SET {string.Join(",", assignments)} WHERE id=$id;";
            for (var i = 0; i < values.Count; i++)
                Add(command, "$p" + i, values[values.Keys.ElementAt(i)]);
            if (timestamped) Add(command, "$p" + (columns.Count - 1), now);
            Add(command, "$id", request.EntityId);
            await command.ExecuteNonQueryAsync(ct);
        }
        else
        {
            var row = new Dictionary<string, object?>(values, StringComparer.Ordinal)
            {
                ["id"] = request.EntityId,
                ["created_at"] = now
            };
            if (timestamped) row["updated_at"] = now;
            var insertColumns = row.Keys.ToList();
            var quoted = insertColumns.Select(column => $"\"{column}\"");
            var parameters = insertColumns.Select((_, index) => "$p" + index);
            await using var command = c.CreateCommand();
            command.Transaction = tx;
            command.CommandText = $"INSERT INTO \"{request.EntityType}\" ({string.Join(",", quoted)}) VALUES({string.Join(",", parameters)});";
            for (var i = 0; i < insertColumns.Count; i++) Add(command, "$p" + i, row[insertColumns[i]]);
            await command.ExecuteNonQueryAsync(ct);
        }
        return null;
    }

    private static async Task<string?> ApplyDeleteAsync(
        DbConnection c, DbTransaction tx, string table, string id, CancellationToken ct)
    {
        if (!await ExistsAsync(c, tx, table, id, ct))
            return "The target record no longer exists.";
        if (table == "devices")
        {
            var state = await ReadDeviceCustodyStateAsync(c, tx, id, ct);
            if (!string.IsNullOrWhiteSpace(state?.AssignedEmployee) || state?.Status != "متاح")
                return "A device can only be deleted when it is available and not assigned to an employee.";
            var linked = await ScalarAsync(c, tx, """
                SELECT 1 FROM maintenance_tickets WHERE device_id=$id
                UNION ALL SELECT 1 FROM network_cables
                  WHERE (endpoint_a_type='device' AND endpoint_a_id=$id AND status<>'removed')
                     OR (endpoint_b_type='device' AND endpoint_b_id=$id AND status<>'removed')
                UNION ALL SELECT 1 FROM network_cable_route_segments
                  WHERE (from_type='device' AND from_id=$id AND status<>'removed')
                     OR (to_type='device' AND to_id=$id AND status<>'removed')
                UNION ALL SELECT 1 FROM device_components WHERE device_id=$id AND status='installed'
                UNION ALL SELECT 1 FROM asset_accessories WHERE device_id=$id AND status='attached'
                LIMIT 1;
                """, ct, ("$id", id));
            if (linked is not null)
                return "The device is linked to maintenance, cabling or installed components/accessories and cannot be deleted.";
        }
        else if (table == "employees")
        {
            var fullName = await ScalarAsync(c, tx, "SELECT full_name FROM employees WHERE id=$id;", ct, ("$id", id));
            var assigned = await ScalarAsync(c, tx,
                "SELECT 1 FROM devices WHERE trim(assigned_employee)=trim($name) LIMIT 1;",
                ct, ("$name", fullName));
            if (assigned is not null)
                return "The employee still has assigned devices. Return or transfer custody before deleting the employee.";
        }
        else if (table == "network_switches")
        {
            var linked = await ScalarAsync(c, tx,
                "SELECT 1 FROM network_switch_ports WHERE switch_id=$id AND device_id IS NOT NULL LIMIT 1;",
                ct, ("$id", id));
            if (linked is not null)
                return "Unlink devices from switch ports before deleting the switch.";
            var cables = await ScalarAsync(c, tx,
                "SELECT 1 FROM network_switch_ports p JOIN network_cables c ON c.endpoint_a_type='switch_port' AND c.endpoint_a_id=p.id AND c.status<>'removed' WHERE p.switch_id=$id LIMIT 1;",
                ct, ("$id", id));
            if (cables is not null) return "The switch has active cable connections and cannot be deleted.";
        }

        await ExecuteAsync(c, tx, $"DELETE FROM \"{table}\" WHERE id=$id;", ct, ("$id", id));
        return null;
    }

    private static string? ValidateValues(string table, Dictionary<string, object?> values)
    {
        if (!AllowedColumns.TryGetValue(table, out var allowed) ||
            values.Count == 0 || values.Keys.Any(key => !allowed.Contains(key)))
            return "The request contains unsupported or empty fields.";
        foreach (var column in RequiredColumns[table])
        {
            if (!values.TryGetValue(column, out var value) ||
                value is null || string.IsNullOrWhiteSpace(value.ToString()))
                return $"Required field is missing: {column}.";
        }
        if (table == "network_switches" &&
            (values["ports_count"] is not long && values["ports_count"] is not int ||
             Convert.ToInt32(values["ports_count"]) is < 1 or > 4096))
            return "Switch port count must be an integer between 1 and 4096.";
        return null;
    }

    private static Dictionary<string, object?> ReadValues(JsonElement element)
    {
        var values = new Dictionary<string, object?>(StringComparer.Ordinal);
        foreach (var property in element.EnumerateObject())
        {
            values[property.Name] = property.Value.ValueKind switch
            {
                JsonValueKind.Null => null,
                JsonValueKind.True => true,
                JsonValueKind.False => false,
                JsonValueKind.String => property.Value.GetString(),
                JsonValueKind.Number when property.Value.TryGetInt64(out var integer) => integer,
                JsonValueKind.Number => property.Value.GetDouble(),
                JsonValueKind.Object or JsonValueKind.Array => property.Value.GetRawText(),
                _ => null
            };
        }
        return values;
    }

    private static string AddReviewReason(string source, string? reason)
    {
        try
        {
            var data = JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(source) ??
                new Dictionary<string, JsonElement>();
            data["review_reason"] = JsonSerializer.SerializeToElement(reason?.Trim() ?? "");
            return JsonSerializer.Serialize(data);
        }
        catch
        {
            return JsonSerializer.Serialize(new { original_data_json = source, review_reason = reason?.Trim() ?? "" });
        }
    }

    private static async Task<PendingApproval?> ReadPendingAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = """
            SELECT request_type,entity_type,entity_id,status,data_json
            FROM pending_requests WHERE id=$id LIMIT 1;
            """;
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new PendingApproval(reader.GetString(0), reader.GetString(1),
                reader.IsDBNull(2) ? null : reader.GetString(2),
                reader.GetString(3), reader.GetString(4))
            : null;
    }

    private static async Task<DeviceCustodyState?> ReadDeviceCustodyStateAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = "SELECT assigned_employee,status FROM devices WHERE id=$id LIMIT 1;";
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new DeviceCustodyState(reader.IsDBNull(0) ? null : reader.GetString(0),
                reader.IsDBNull(1) ? null : reader.GetString(1))
            : null;
    }

    private static async Task<bool> ExistsAsync(
        DbConnection c, DbTransaction tx, string table, string id, CancellationToken ct)
    {
        if (!AllowedColumns.ContainsKey(table)) throw new InvalidOperationException("Unexpected approval table.");
        return await ScalarAsync(c, tx, $"SELECT 1 FROM \"{table}\" WHERE id=$id LIMIT 1;",
            ct, ("$id", id)) is not null;
    }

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

    private static async Task<IResult> Rollback(DbTransaction tx, IResult result)
    {
        await tx.RollbackAsync();
        return result;
    }

    private static async Task AuditAsync(
        DbConnection c, DbTransaction tx, HttpContext context, string action,
        string entityId, object details, string now, CancellationToken ct)
    {
        await ExecuteAsync(c, tx, """
            INSERT INTO audit_logs(id,user_id,username,action,entity_type,entity_id,details_json,created_at)
            VALUES($id,$user,$username,$action,'pending_requests',$entity,$details,$created);
            """, ct, ("$id", Guid.NewGuid().ToString("D")),
            ("$user", context.User.FindFirst("sub")?.Value),
            ("$username", context.User.Identity?.Name ?? "unknown"),
            ("$action", action), ("$entity", entityId),
            ("$details", JsonSerializer.Serialize(details)), ("$created", now));
    }

    private static void Add(DbCommand command, string name, object? value)
    {
        var parameter = command.CreateParameter();
        parameter.ParameterName = name;
        parameter.Value = value ?? DBNull.Value;
        command.Parameters.Add(parameter);
    }

    private sealed record PendingApproval(
        string RequestType, string EntityType, string? EntityId, string Status, string DataJson);
    private sealed record DeviceCustodyState(string? AssignedEmployee, string? Status);
}

public sealed record CreateApprovalRequest(
    string RequestType, string EntityType, string? EntityId, JsonElement Data);
public sealed record ReviewApprovalRequest(string Decision, string? Reason);
