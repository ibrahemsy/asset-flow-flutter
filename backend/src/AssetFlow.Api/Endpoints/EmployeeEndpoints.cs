using System.Data.Common;
using AssetFlow.Api.Data;
using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class EmployeeEndpoints
{
    public static IEndpointRouteBuilder MapEmployeeEndpoints(this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapPost("/api/v1/employees/{id}/department-transfer", TransferDepartmentAsync)
            .RequireAuthorization();
        return endpoints;
    }

    private static async Task<IResult> TransferDepartmentAsync(
        string id, DepartmentTransferRequest request, HttpContext context,
        AssetFlowDbContext db, CancellationToken ct)
    {
        if (!context.User.IsInRole("director") && !context.User.IsInRole("technician"))
            return Results.Forbid();
        if (string.IsNullOrWhiteSpace(request.DepartmentId) || string.IsNullOrWhiteSpace(request.Reason))
            return Results.BadRequest(new { message = "DepartmentId and Reason are required." });

        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var tx = await connection.BeginTransactionAsync(ct);
            try
            {
                var employee = await ReadNameAsync(connection, tx,
                    "SELECT full_name FROM employees WHERE id=$id AND status='active';", id, ct);
                if (employee is null)
                    return await Rollback(tx, Results.NotFound(new { message = "Active employee not found." }));

                var department = await ReadDepartmentAsync(connection, tx, request.DepartmentId, ct);
                if (department is null || !department.IsActive)
                    return await Rollback(tx, Results.NotFound(new { message = "Active destination department not found." }));

                var oldDepartment = await ReadDepartmentNameByEmployeeAsync(connection, tx, id, ct);
                if (string.Equals(oldDepartment?.Id, department.Id, StringComparison.Ordinal))
                    return await Rollback(tx, Results.Conflict(new { message = "Employee already belongs to this department." }));

                var effectiveDate = request.EffectiveDate ?? DateOnly.FromDateTime(DateTime.UtcNow);
                var now = DateTimeOffset.UtcNow;
                await ExecuteAsync(connection, tx, """
                    INSERT INTO employee_department_movements
                    (id,employee_id,from_department,to_department,effective_date,reason,actor_id,actor_username,created_at)
                    VALUES($id,$employee,$from,$to,$date,$reason,$actor,$username,$created);
                    """, ct, ("$id", Guid.NewGuid().ToString("D")), ("$employee", id),
                    ("$from", oldDepartment?.Name), ("$to", department.Name),
                    ("$date", effectiveDate.ToString("yyyy-MM-dd")), ("$reason", request.Reason.Trim()),
                    ("$actor", context.User.FindFirst("sub")?.Value),
                    ("$username", context.User.Identity?.Name ?? "unknown"), ("$created", now.ToString("O")));

                await ExecuteAsync(connection, tx, """
                    UPDATE employees SET department=$name,department_id=$department,updated_at=$now WHERE id=$id;
                    """, ct, ("$name", department.Name), ("$department", department.Id),
                    ("$now", now.ToString("O")), ("$id", id));

                await ExecuteAsync(connection, tx, """
                    INSERT INTO audit_logs(id,user_id,username,action,entity_type,entity_id,details_json,created_at)
                    VALUES($audit,$user,$username,'employee_department_transfer','employees',$employee,$details,$created);
                    """, ct, ("$audit", Guid.NewGuid().ToString("D")),
                    ("$user", context.User.FindFirst("sub")?.Value),
                    ("$username", context.User.Identity?.Name ?? "unknown"), ("$employee", id),
                    ("$details", System.Text.Json.JsonSerializer.Serialize(new
                    {
                        fromDepartment = oldDepartment?.Name,
                        toDepartment = department.Name,
                        effectiveDate,
                        request.Reason
                    })), ("$created", now.ToString("O")));

                await tx.CommitAsync(ct);
                return Results.Ok(new
                {
                    employeeId = id, employeeName = employee,
                    previousDepartment = oldDepartment?.Name,
                    departmentId = department.Id, departmentName = department.Name,
                    effectiveDate, transferredAt = now
                });
            }
            catch
            {
                await tx.RollbackAsync(ct);
                throw;
            }
        }
        finally
        {
            if (opened) await connection.CloseAsync();
        }
    }

    private static async Task<string?> ReadNameAsync(
        DbConnection c, DbTransaction tx, string sql, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = sql;
        Add(command, "$id", id);
        return await command.ExecuteScalarAsync(ct) as string;
    }

    private static async Task<Department?> ReadDepartmentAsync(
        DbConnection c, DbTransaction tx, string id, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = "SELECT id,name,is_active FROM departments WHERE id=$id;";
        Add(command, "$id", id);
        await using var reader = await command.ExecuteReaderAsync(ct);
        return await reader.ReadAsync(ct)
            ? new Department(reader.GetString(0), reader.GetString(1), reader.GetInt64(2) == 1)
            : null;
    }

    private static async Task<Department?> ReadDepartmentNameByEmployeeAsync(
        DbConnection c, DbTransaction tx, string employeeId, CancellationToken ct)
    {
        await using var command = c.CreateCommand();
        command.Transaction = tx;
        command.CommandText = """
            SELECT d.id,d.name,d.is_active FROM employees e
            LEFT JOIN departments d ON d.id=e.department_id WHERE e.id=$id;
            """;
        Add(command, "$id", employeeId);
        await using var reader = await command.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct) || reader.IsDBNull(0)) return null;
        return new Department(reader.GetString(0), reader.GetString(1), reader.GetInt64(2) == 1);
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

    private static void Add(DbCommand command, string name, object? value)
    {
        var parameter = command.CreateParameter();
        parameter.ParameterName = name;
        parameter.Value = value ?? DBNull.Value;
        command.Parameters.Add(parameter);
    }

    private static async Task<IResult> Rollback(DbTransaction tx, IResult result)
    {
        await tx.RollbackAsync();
        return result;
    }

    private sealed record Department(string Id, string Name, bool IsActive);
}

public sealed record DepartmentTransferRequest(string DepartmentId, DateOnly? EffectiveDate, string Reason);
