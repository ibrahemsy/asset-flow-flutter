using System.Data.Common;
using System.Text.Json;
using System.Security.Cryptography;
using AssetFlow.Api.Data;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

/// <summary>
/// Business operations for multi-item custody. Each document, item, asset
/// assignment update, accessory transfer, movement event and audit event is
/// committed or rolled back as one SQLite transaction.
/// </summary>
public static class CustodyEndpoints
{
    public static IEndpointRouteBuilder MapCustodyEndpoints(this IEndpointRouteBuilder endpoints)
    {
        var group = endpoints.MapGroup("/api/v1/custody").RequireAuthorization();
        group.MapGet("/", ListAsync);
        group.MapGet("/{id}", GetAsync);
        group.MapPost("/handover", (CustodyRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct) =>
            ApplyAsync("handover", request, context, db, ct));
        group.MapPost("/return", (CustodyRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct) =>
            ApplyAsync("return", request, context, db, ct));
        group.MapPost("/transfer", (CustodyRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct) =>
            ApplyAsync("transfer", request, context, db, ct));
        group.MapPost("/replacement", (CustodyRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct) =>
            ApplyAsync("replacement", request, context, db, ct));
        return endpoints;
    }

    private static async Task<IResult> ApplyAsync(
        string operation, CustodyRequest request, HttpContext context,
        AssetFlowDbContext db, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        var deviceIds = (request.DeviceIds ?? []).Select(x => x?.Trim())
            .Where(x => !string.IsNullOrWhiteSpace(x)).Cast<string>().ToArray();
        if (operation == "replacement")
        {
            if (string.IsNullOrWhiteSpace(request.OldDeviceId) || string.IsNullOrWhiteSpace(request.NewDeviceId) ||
                string.Equals(request.OldDeviceId, request.NewDeviceId, StringComparison.OrdinalIgnoreCase))
                return Results.BadRequest(new { message = "OldDeviceId and NewDeviceId must identify two different assets." });
        }
        else if (deviceIds.Length is < 1 or > 100 || deviceIds.Distinct(StringComparer.OrdinalIgnoreCase).Count() != deviceIds.Length)
        {
            return Results.BadRequest(new { message = "Provide between 1 and 100 unique deviceIds." });
        }

        if (operation is "handover" && string.IsNullOrWhiteSpace(request.EmployeeToId))
            return Results.BadRequest(new { message = "EmployeeToId is required for handover." });
        if (operation is "return" && string.IsNullOrWhiteSpace(request.EmployeeFromId))
            return Results.BadRequest(new { message = "EmployeeFromId is required for return." });
        if (operation is "transfer" &&
            (string.IsNullOrWhiteSpace(request.EmployeeFromId) || string.IsNullOrWhiteSpace(request.EmployeeToId) ||
             string.Equals(request.EmployeeFromId, request.EmployeeToId, StringComparison.OrdinalIgnoreCase)))
            return Results.BadRequest(new { message = "Transfer requires different EmployeeFromId and EmployeeToId values." });
        if (operation is "replacement" && string.IsNullOrWhiteSpace(request.EmployeeToId))
            return Results.BadRequest(new { message = "EmployeeToId is required for replacement." });
        if (request.OperationId is not null &&
            (!Guid.TryParse(request.OperationId, out var parsedOperationId) ||
             parsedOperationId.ToString("D") != request.OperationId.Trim().ToLowerInvariant()))
            return Results.BadRequest(new { message = "OperationId must be a canonical UUID." });

        var actorId = context.User.FindFirst("sub")?.Value;
        var requestHash = ComputeRequestHash(operation, request);
        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(ct);
        try
        {
            if (connection is not SqliteConnection sqlite)
                return Results.Problem(title: "The configured database provider is not SQLite.", statusCode: 500);

            await using var transaction = sqlite.BeginTransaction(deferred: false);
            try
            {
                if (!string.IsNullOrWhiteSpace(request.OperationId))
                {
                    await using var receipt = connection.CreateCommand();
                    receipt.Transaction = transaction;
                    receipt.CommandText = """
                        SELECT operation_type, actor_user_id, request_sha256, document_id, document_number
                        FROM custody_operation_receipts WHERE operation_id=$operationId LIMIT 1;
                        """;
                    Add(receipt, "$operationId", request.OperationId);
                    string? storedType = null;
                    string? storedActor = null;
                    string? storedHash = null;
                    string? storedDocumentId = null;
                    string? storedDocumentNumber = null;
                    await using (var existing = await receipt.ExecuteReaderAsync(ct))
                    {
                        if (await existing.ReadAsync(ct))
                        {
                            storedType = existing.GetString(0);
                            storedActor = ReadNullable(existing, 1);
                            storedHash = existing.GetString(2);
                            storedDocumentId = existing.GetString(3);
                            storedDocumentNumber = existing.GetString(4);
                        }
                    }
                    if (storedType is not null)
                    {
                        if (storedType != operation ||
                            !string.Equals(storedActor, actorId, StringComparison.Ordinal) ||
                            !CryptographicOperations.FixedTimeEquals(
                                Convert.FromHexString(storedHash!),
                                Convert.FromHexString(requestHash)))
                            return await RollbackResult(transaction, Results.Conflict(new
                            {
                                message = "OperationId was already used for a different custody request or user."
                            }));
                        return await RollbackResult(transaction, Results.Ok(new
                        {
                            id = storedDocumentId,
                            documentNumber = storedDocumentNumber,
                            documentType = storedType,
                            replayed = true
                        }));
                    }
                }

                var fromEmployee = string.IsNullOrWhiteSpace(request.EmployeeFromId)
                    ? null : await FindEmployeeAsync(connection, transaction, request.EmployeeFromId, ct);
                var toEmployee = string.IsNullOrWhiteSpace(request.EmployeeToId)
                    ? null : await FindEmployeeAsync(connection, transaction, request.EmployeeToId, ct);

                if ((operation is "return" or "transfer") && fromEmployee is null)
                    return await RollbackResult(transaction, Results.NotFound(new { message = "Source employee was not found." }));
                if (operation is "handover" or "transfer" or "replacement")
                {
                    if (toEmployee is null)
                        return await RollbackResult(transaction, Results.NotFound(new { message = "Target employee was not found." }));
                    if (!IsActive(toEmployee.Status))
                        return await RollbackResult(transaction, Results.Conflict(new { message = "Target employee is not active." }));
                }

                var idsToProcess = operation == "replacement"
                    ? new[] { request.OldDeviceId!.Trim(), request.NewDeviceId!.Trim() }
                    : deviceIds;

                var devices = new List<DeviceRecord>();
                foreach (var id in idsToProcess)
                {
                    var device = await FindDeviceAsync(connection, transaction, id, ct);
                    if (device is null)
                        return await RollbackResult(transaction, Results.NotFound(new { message = "One or more selected assets do not exist.", deviceId = id }));
                    devices.Add(device);
                }

                if (operation == "handover")
                {
                    var unavailable = devices.FirstOrDefault(d => !string.IsNullOrWhiteSpace(d.AssignedEmployeeId) || IsRetired(d.Status));
                    if (unavailable is not null)
                        return await RollbackResult(transaction, Results.Conflict(new { message = "An asset is already assigned or unavailable.", asset = unavailable.AssetNumber ?? unavailable.Id }));
                }
                else if (operation is "return" or "transfer")
                {
                    var incorrectlyAssigned = devices.FirstOrDefault(d =>
                        !string.Equals(d.AssignedEmployeeId, fromEmployee!.Id, StringComparison.OrdinalIgnoreCase));
                    if (incorrectlyAssigned is not null)
                        return await RollbackResult(transaction, Results.Conflict(new
                        {
                            message = "Every asset must currently be assigned to the source employee.",
                            asset = incorrectlyAssigned.AssetNumber ?? incorrectlyAssigned.Id
                        }));
                }
                else
                {
                    var oldDevice = devices[0];
                    var newDevice = devices[1];
                    if (!string.Equals(oldDevice.AssignedEmployeeId, toEmployee!.Id, StringComparison.OrdinalIgnoreCase))
                        return await RollbackResult(transaction, Results.Conflict(new { message = "The returned replacement asset is not assigned to the selected employee." }));
                    if (!string.IsNullOrWhiteSpace(newDevice.AssignedEmployeeId) || IsRetired(newDevice.Status))
                        return await RollbackResult(transaction, Results.Conflict(new { message = "The replacement asset is already assigned or unavailable." }));
                }

                var now = DateTimeOffset.UtcNow;
                // A client operation UUID also serves as the canonical document
                // ID, allowing the local optimistic record to reconcile without
                // creating a duplicate document during the subsequent pull.
                var documentId = string.IsNullOrWhiteSpace(request.OperationId)
                    ? Guid.NewGuid().ToString("D")
                    : request.OperationId.Trim().ToLowerInvariant();
                var documentNumber = BuildDocumentNumber(operation, now);
                var actorName = context.User.Identity?.Name ?? "unknown";
                var employeeFrom = operation is "return" or "transfer" ? fromEmployee : null;
                var employeeTo = operation is "handover" or "transfer" or "replacement" ? toEmployee : null;

                await ExecuteAsync(connection, transaction, """
                    INSERT INTO custody_documents
                    (id, document_number, document_type, employee_from, employee_to, document_date,
                     status, notes, issued_by, received_by, data_json, created_at, employee_from_id, employee_to_id)
                    VALUES($id,$number,$type,$fromName,$toName,$date,'completed',$notes,$issuer,$receiver,$data,$created,$fromId,$toId);
                    """, ct,
                    ("$id", documentId), ("$number", documentNumber), ("$type", operation),
                    ("$fromName", employeeFrom?.FullName), ("$toName", employeeTo?.FullName),
                    ("$date", now.ToString("O")), ("$notes", request.Notes),
                    ("$issuer", actorName), ("$receiver", employeeTo?.FullName ?? employeeFrom?.FullName),
                    ("$data", JsonSerializer.Serialize(new
                    {
                        operation, actorId, actorName, request.Accessories,
                        request.AccessoriesByDevice, request.OldAccessories, request.NewAccessories
                    })),
                    ("$created", now.ToString("O")), ("$fromId", employeeFrom?.Id), ("$toId", employeeTo?.Id));

                var itemResults = new List<object>();
                if (operation == "replacement")
                {
                    await ApplyDeviceAsync(connection, transaction, devices[0], documentId, documentNumber,
                        "replacement_return", null, request.ConditionOnReturn ?? "returned",
                        request.OldAccessories ?? request.Accessories, request.Notes,
                        actorId, actorName, now, ct);
                    await ApplyDeviceAsync(connection, transaction, devices[1], documentId, documentNumber,
                        "replacement_handover", toEmployee, request.ConditionOnIssue ?? "issued",
                        request.NewAccessories ?? request.Accessories, request.Notes,
                        actorId, actorName, now, ct);
                    itemResults.Add(new { deviceId = devices[0].Id, action = "replacement_return" });
                    itemResults.Add(new { deviceId = devices[1].Id, action = "replacement_handover" });
                }
                else
                {
                    var action = operation switch
                    {
                        "handover" => "handover",
                        "return" => "return",
                        _ => "transfer"
                    };
                    foreach (var device in devices)
                    {
                        var assignedEmployee = operation switch
                        {
                            "handover" or "transfer" => toEmployee,
                            _ => null
                        };
                        var deviceAccessories = request.AccessoriesByDevice is not null &&
                            request.AccessoriesByDevice.TryGetValue(device.Id, out var specificAccessories)
                                ? specificAccessories : request.Accessories;
                        await ApplyDeviceAsync(connection, transaction, device, documentId, documentNumber,
                            action, assignedEmployee,
                            operation == "return" ? (request.ConditionOnReturn ?? "returned") : (request.ConditionOnIssue ?? "issued"),
                            deviceAccessories, request.Notes, actorId, actorName, now, ct);
                        itemResults.Add(new { deviceId = device.Id, action });
                    }
                }

                // Move or return any accessories currently attached to the selected assets.
                var accessoryDeviceIds = operation == "replacement"
                    ? new[] { devices[0].Id }
                    : devices.Select(d => d.Id).ToArray();
                foreach (var oldDeviceId in accessoryDeviceIds)
                {
                    await MoveAccessoriesAsync(connection, transaction, oldDeviceId,
                        operation is "handover" or "transfer" or "replacement" ? toEmployee : null,
                        employeeFrom, documentId, actorId, actorName, now, ct,
                        operation == "replacement" ? devices[1].Id : null,
                        operation == "transfer" ? "custody_transfer" :
                        operation == "replacement" ? "custody_replacement" :
                        operation == "return" ? "custody_return" : "custody_handover");
                }

                await InsertAuditAsync(connection, transaction, actorId, actorName,
                    "custody_" + operation, documentId,
                    new { documentNumber, employeeFromId = employeeFrom?.Id, employeeToId = employeeTo?.Id, deviceIds = idsToProcess, operationId = request.OperationId },
                    now, ct);
                if (!string.IsNullOrWhiteSpace(request.OperationId))
                {
                    await ExecuteAsync(connection, transaction, """
                        INSERT INTO custody_operation_receipts
                        (operation_id, operation_type, actor_user_id, request_sha256, document_id, document_number, created_at)
                        VALUES($operationId,$operationType,$actorId,$requestHash,$documentId,$documentNumber,$createdAt);
                        """, ct,
                        ("$operationId", request.OperationId), ("$operationType", operation),
                        ("$actorId", actorId), ("$requestHash", requestHash),
                        ("$documentId", documentId), ("$documentNumber", documentNumber),
                        ("$createdAt", now.ToString("O")));
                }
                await transaction.CommitAsync(ct);
                return Results.Created($"/api/v1/custody/{documentId}", new
                {
                    id = documentId,
                    documentNumber,
                    documentType = operation,
                    documentDate = now,
                    employeeFrom = employeeFrom?.FullName,
                    employeeTo = employeeTo?.FullName,
                    items = itemResults
                });
            }
            catch (SqliteException error)
            {
                await transaction.RollbackAsync(ct);
                return error.SqliteErrorCode == 19
                    ? Results.Conflict(new { message = "The custody operation violates a database integrity rule." })
                    : Results.Problem(title: "The custody transaction failed.", statusCode: 500);
            }
            catch
            {
                await transaction.RollbackAsync(ct);
                throw;
            }
        }
        finally
        {
            if (openedHere) await connection.CloseAsync();
        }
    }

    private static string ComputeRequestHash(string operation, CustodyRequest request)
    {
        var canonicalRequest = new
        {
            operation,
            request.EmployeeFromId,
            request.EmployeeToId,
            DeviceIds = request.DeviceIds ?? [],
            request.ConditionOnIssue,
            request.ConditionOnReturn,
            request.OldDeviceId,
            request.NewDeviceId,
            request.Notes,
            request.Accessories,
            request.AccessoriesByDevice,
            request.OldAccessories,
            request.NewAccessories
        };
        var bytes = JsonSerializer.SerializeToUtf8Bytes(canonicalRequest);
        return Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
    }

    private static async Task<IResult> RollbackResult(SqliteTransaction transaction, IResult result)
    {
        await transaction.RollbackAsync();
        return result;
    }

    private static bool CanWrite(HttpContext context) =>
        context.User.IsInRole("director") || context.User.IsInRole("technician");

    private static bool IsActive(string? status) =>
        string.IsNullOrWhiteSpace(status) || status.Equals("active", StringComparison.OrdinalIgnoreCase) ||
        status.Equals("نشط", StringComparison.OrdinalIgnoreCase) || status.Equals("فعال", StringComparison.OrdinalIgnoreCase);

    private static bool IsRetired(string? status) =>
        status?.Equals("retired", StringComparison.OrdinalIgnoreCase) == true ||
        status?.Equals("damaged", StringComparison.OrdinalIgnoreCase) == true ||
        status?.Contains("خارج الخدمة", StringComparison.OrdinalIgnoreCase) == true ||
        status?.Contains("تالف", StringComparison.OrdinalIgnoreCase) == true ||
        status?.Contains("صيانة", StringComparison.OrdinalIgnoreCase) == true ||
        status?.Equals("maintenance", StringComparison.OrdinalIgnoreCase) == true ||
        status?.Equals("faulty", StringComparison.OrdinalIgnoreCase) == true;

    private static string BuildDocumentNumber(string operation, DateTimeOffset now)
    {
        var prefix = operation switch
        {
            "handover" => "HND",
            "return" => "RET",
            "transfer" => "TRF",
            _ => "RPL"
        };
        return prefix + "-" + now.ToString("yyyyMMdd") + "-" + Guid.NewGuid().ToString("N")[..8].ToUpperInvariant();
    }

    private static async Task<EmployeeRecord?> FindEmployeeAsync(
        DbConnection connection, DbTransaction transaction, string id, CancellationToken ct)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "SELECT id, full_name, status FROM employees WHERE id=$id LIMIT 1;";
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new EmployeeRecord(reader.GetString(0), reader.GetString(1), reader.IsDBNull(2) ? null : reader.GetString(2))
            : null;
    }

    private static async Task<DeviceRecord?> FindDeviceAsync(
        DbConnection connection, DbTransaction transaction, string id, CancellationToken ct)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = """
            SELECT id, asset_number, name, serial_number, barcode, assigned_employee, assigned_employee_id, status
            FROM devices WHERE id=$id LIMIT 1;
            """;
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct)) return null;
        return new DeviceRecord(
            reader.GetString(0), ReadNullable(reader, 1), reader.GetString(2),
            ReadNullable(reader, 3), ReadNullable(reader, 4), ReadNullable(reader, 5),
            ReadNullable(reader, 6), ReadNullable(reader, 7));
    }

    private static async Task ApplyDeviceAsync(
        DbConnection connection, DbTransaction transaction, DeviceRecord device,
        string documentId, string documentNumber, string action, EmployeeRecord? employee,
        string? condition, string? accessories, string? notes, string? actorId, string actorName,
        DateTimeOffset now, CancellationToken ct)
    {
        var assigned = employee is not null;
        var status = assigned ? "assigned" :
            string.Equals(condition, "damaged", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(condition, "needs_inspection", StringComparison.OrdinalIgnoreCase)
                ? "maintenance" : "available";
        await ExecuteAsync(connection, transaction, """
            UPDATE devices SET assigned_employee=$employeeName, assigned_employee_id=$employeeId,
              status=$status, updated_at=$now WHERE id=$id;
            """, ct,
            ("$employeeName", employee?.FullName), ("$employeeId", employee?.Id),
            ("$status", status), ("$now", now.ToString("O")), ("$id", device.Id));

        await ExecuteAsync(connection, transaction, """
            INSERT INTO custody_document_items
            (id, document_id, device_id, asset_number, device_name, serial_number, barcode, action, condition, accessories, notes)
            VALUES($id,$document,$device,$assetNumber,$name,$serial,$barcode,$action,$condition,$accessories,$notes);
            """, ct,
            ("$id", Guid.NewGuid().ToString("D")), ("$document", documentId), ("$device", device.Id),
            ("$assetNumber", device.AssetNumber), ("$name", device.Name), ("$serial", device.SerialNumber),
            ("$barcode", device.Barcode), ("$action", action), ("$condition", condition),
            ("$accessories", accessories ?? ""), ("$notes", notes));

        var movementData = JsonSerializer.Serialize(new
        {
            employee = employee?.FullName,
            employee_id = employee?.Id,
            condition,
            accessories,
            reason = notes,
            document_id = documentId,
            document_number = documentNumber,
            actor_id = actorId,
            actor_username = actorName
        });
        await ExecuteAsync(connection, transaction, """
            INSERT INTO movements(id, reference_number, type, device_id, date, data_json, created_at)
            VALUES($id,$reference,$type,$device,$date,$data,$created);
            """, ct,
            ("$id", Guid.NewGuid().ToString("D")), ("$reference", documentNumber), ("$type", action),
            ("$device", device.Id), ("$date", now.ToString("O")), ("$data", movementData), ("$created", now.ToString("O")));
    }

    private static async Task MoveAccessoriesAsync(
        DbConnection connection, DbTransaction transaction, string deviceId,
        EmployeeRecord? newEmployee, EmployeeRecord? oldEmployee, string documentId,
        string? actorId, string actorName, DateTimeOffset now, CancellationToken ct,
        string? replacementDeviceId, string movementType)
    {
        await using var select = connection.CreateCommand();
        select.Transaction = transaction;
        select.CommandText = """
            SELECT id, assigned_employee, assigned_employee_id
            FROM asset_accessories WHERE device_id=$device AND status='attached';
            """;
        Add(select, "$device", deviceId);
        var accessories = new List<(string Id, string? EmployeeName, string? EmployeeId)>();
        await using (var reader = await select.ExecuteReaderAsync(ct))
        {
            while (await reader.ReadAsync(ct))
                accessories.Add((reader.GetString(0), ReadNullable(reader, 1), ReadNullable(reader, 2)));
        }

        // The asset assignment has already been changed earlier in this
        // custody transaction. Read that committed-in-transaction state as the
        // source of truth instead of trusting a parallel employee argument.
        // This keeps attached accessory ownership aligned with the device for
        // handover, transfer, return and replacement.
        var effectiveDeviceId = replacementDeviceId ?? deviceId;
        var effectiveDevice = await FindDeviceAsync(connection, transaction, effectiveDeviceId, ct);
        if (effectiveDevice is null)
            throw new InvalidOperationException("The device that should hold the accessory after custody was not found.");
        if (newEmployee is not null &&
            !string.Equals(effectiveDevice.AssignedEmployeeId, newEmployee.Id, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("The device assignment does not match the intended accessory owner.");
        if (newEmployee is null && !string.IsNullOrWhiteSpace(effectiveDevice.AssignedEmployeeId))
            throw new InvalidOperationException("A returned device still has an assigned employee; attached accessories cannot be cleared safely.");

        foreach (var accessory in accessories)
        {
            await ExecuteAsync(connection, transaction, """
                UPDATE asset_accessories SET assigned_employee=$name, assigned_employee_id=$employeeId,
                  device_id=$targetDevice, updated_at=$now WHERE id=$id;
                """, ct,
                ("$name", effectiveDevice.AssignedEmployeeName),
                ("$employeeId", effectiveDevice.AssignedEmployeeId),
                ("$targetDevice", effectiveDevice.Id),
                ("$now", now.ToString("O")), ("$id", accessory.Id));

            await using (var verify = connection.CreateCommand())
            {
                verify.Transaction = transaction;
                verify.CommandText = "SELECT device_id,assigned_employee_id FROM asset_accessories WHERE id=$id;";
                Add(verify, "$id", accessory.Id);
                await using var reader = await verify.ExecuteReaderAsync(ct);
                if (!await reader.ReadAsync(ct) ||
                    !string.Equals(ReadNullable(reader, 0), effectiveDevice.Id, StringComparison.OrdinalIgnoreCase) ||
                    !string.Equals(ReadNullable(reader, 1), effectiveDevice.AssignedEmployeeId, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("The attached accessory ownership could not be synchronized with its device.");
            }

            await ExecuteAsync(connection, transaction, """
                INSERT INTO accessory_movements
                (id,movement_number,accessory_id,movement_type,from_device_id,to_device_id,from_employee,to_employee,
                 from_employee_id,to_employee_id,reason,actor_id,actor_username,custody_document_id,data_json,created_at)
                VALUES($id,$number,$accessory,$type,$fromDevice,$toDevice,$fromName,$toName,$fromId,$toId,$reason,$actor,$actorName,$document,$data,$created);
                """, ct,
                ("$id", Guid.NewGuid().ToString("D")),
                ("$number", "ACC-" + Guid.NewGuid().ToString("N")[..8].ToUpperInvariant()),
                ("$accessory", accessory.Id),
                ("$type", movementType), ("$fromDevice", deviceId), ("$toDevice", replacementDeviceId ?? deviceId),
                ("$fromName", oldEmployee?.FullName ?? accessory.EmployeeName),
                ("$toName", effectiveDevice.AssignedEmployeeName),
                ("$fromId", oldEmployee?.Id ?? accessory.EmployeeId),
                ("$toId", effectiveDevice.AssignedEmployeeId),
                ("$reason", "custody " + (newEmployee is null ? "return" : "handover")),
                ("$actor", actorId), ("$actorName", actorName), ("$document", documentId),
                ("$data", JsonSerializer.Serialize(new { deviceId, documentId })),
                ("$created", now.ToString("O")));
        }
    }

    private static async Task<IResult> ListAsync(
        int? limit, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT id,document_number,document_type,employee_from,employee_to,document_date,status,notes,issued_by,received_by
                FROM custody_documents ORDER BY document_date DESC LIMIT $limit;
                """;
            Add(command, "$limit", Math.Clamp(limit ?? 100, 1, 500));
            var rows = new List<Dictionary<string, object?>>();
            await using var reader = await command.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                var row = new Dictionary<string, object?>();
                for (var i = 0; i < reader.FieldCount; i++)
                    row[reader.GetName(i)] = reader.IsDBNull(i) ? null : reader.GetValue(i);
                rows.Add(row);
            }
            return Results.Ok(rows);
        }
        finally { if (openedHere) await connection.CloseAsync(); }
    }

    private static async Task<IResult> GetAsync(
        string id, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(ct);
        try
        {
            await using var document = connection.CreateCommand();
            document.CommandText = "SELECT * FROM custody_documents WHERE id=$id OR document_number=$id LIMIT 1;";
            Add(document, "$id", id);
            Dictionary<string, object?>? header = null;
            await using (var reader = await document.ExecuteReaderAsync(ct))
            {
                if (await reader.ReadAsync(ct))
                {
                    header = new Dictionary<string, object?>();
                    for (var i = 0; i < reader.FieldCount; i++)
                        header[reader.GetName(i)] = reader.IsDBNull(i) ? null : reader.GetValue(i);
                }
            }
            if (header is null) return Results.NotFound();

            await using var items = connection.CreateCommand();
            items.CommandText = "SELECT * FROM custody_document_items WHERE document_id=$id ORDER BY rowid;";
            Add(items, "$id", header["id"]);
            var itemRows = new List<Dictionary<string, object?>>();
            await using (var reader = await items.ExecuteReaderAsync(ct))
            {
                while (await reader.ReadAsync(ct))
                {
                    var row = new Dictionary<string, object?>();
                    for (var i = 0; i < reader.FieldCount; i++)
                        row[reader.GetName(i)] = reader.IsDBNull(i) ? null : reader.GetValue(i);
                    itemRows.Add(row);
                }
            }
            header["items"] = itemRows;
            return Results.Ok(header);
        }
        finally { if (openedHere) await connection.CloseAsync(); }
    }

    private static async Task InsertAuditAsync(
        DbConnection connection, DbTransaction transaction, string? actorId, string actorName,
        string action, string entityId, object details, DateTimeOffset now, CancellationToken ct)
    {
        await ExecuteAsync(connection, transaction, """
            INSERT INTO audit_logs(id,user_id,username,action,entity_type,entity_id,details_json,created_at)
            VALUES($id,$user,$username,$action,'custody_documents',$entity,$details,$created);
            """, ct,
            ("$id", Guid.NewGuid().ToString("D")), ("$user", actorId), ("$username", actorName),
            ("$action", action), ("$entity", entityId),
            ("$details", JsonSerializer.Serialize(details)), ("$created", now.ToString("O")));
    }

    private static Task<int> ExecuteAsync(
        DbConnection connection, DbTransaction transaction, string sql, CancellationToken ct,
        (string Name, object? Value) parameter) =>
        ExecuteAsync(connection, transaction, sql, ct, new[] { parameter });

    private static async Task<int> ExecuteAsync(
        DbConnection connection, DbTransaction transaction, string sql, CancellationToken ct,
        params (string Name, object? Value)[] parameters)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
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

    private static string? ReadNullable(DbDataReader reader, int ordinal) =>
        reader.IsDBNull(ordinal) ? null : reader.GetValue(ordinal)?.ToString();

    private sealed record EmployeeRecord(string Id, string FullName, string? Status);
    private sealed record DeviceRecord(
        string Id, string? AssetNumber, string Name, string? SerialNumber,
        string? Barcode, string? AssignedEmployeeName, string? AssignedEmployeeId, string? Status);
}

public sealed record CustodyRequest(
    string? EmployeeFromId,
    string? EmployeeToId,
    IReadOnlyList<string>? DeviceIds,
    string? ConditionOnIssue,
    string? ConditionOnReturn,
    string? OldDeviceId,
    string? NewDeviceId,
    string? Notes,
    string? Accessories = null,
    Dictionary<string, string>? AccessoriesByDevice = null,
    string? OldAccessories = null,
    string? NewAccessories = null,
    string? OperationId = null);
