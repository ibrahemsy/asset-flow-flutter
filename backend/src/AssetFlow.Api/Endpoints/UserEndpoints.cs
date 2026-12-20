using System.Data.Common;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using AssetFlow.Api.Data;

using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class UserEndpoints
{
    private const int Iterations = 600_000;
    private static readonly Regex UsernamePattern = new("^[a-zA-Z0-9_.-]{3,40}$", RegexOptions.Compiled);

    public static IEndpointRouteBuilder MapUserEndpoints(this IEndpointRouteBuilder endpoints)
    {
        var group = endpoints.MapGroup("/api/v1/users").RequireAuthorization("Administrator");
        group.MapGet("/", ListAsync);
        group.MapPost("/", CreateAsync);
        group.MapPut("/{id}/role", SetRoleAsync);
        group.MapPut("/{id}/active", SetActiveAsync);
        group.MapPut("/{id}/reset-password", ResetPasswordAsync);
        endpoints.MapPut("/api/v1/auth/change-password", ChangeOwnPasswordAsync).RequireAuthorization();
        return endpoints;
    }

    private static async Task<IResult> ListAsync(AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT id, username, display_name, role, is_active, must_change_password, created_at, updated_at
                FROM app_users ORDER BY created_at, username;
                """;
            await using var reader = await command.ExecuteReaderAsync(ct);
            var users = new List<object>();
            while (await reader.ReadAsync(ct))
                users.Add(new
                {
                    id = reader.GetString(0), username = reader.GetString(1), displayName = reader.GetString(2),
                    role = reader.GetString(3), isActive = reader.GetInt64(4) == 1,
                    mustChangePassword = reader.GetInt64(5) == 1,
                    createdAt = reader.GetString(6), updatedAt = reader.GetString(7)
                });
            return Results.Ok(users);
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> CreateAsync(
        CreateUserRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        var errors = Validate(request.Username, request.DisplayName, request.Password, request.Role);
        if (errors is not null) return Results.ValidationProblem(errors);
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var tx = await connection.BeginTransactionAsync(ct);
            var id = Guid.NewGuid().ToString("D");
            var now = DateTimeOffset.UtcNow.ToString("O");
            var salt = RandomNumberGenerator.GetBytes(16);
            await using (var insert = connection.CreateCommand())
            {
                insert.Transaction = tx;
                insert.CommandText = """
                    INSERT INTO app_users
                    (id, username, display_name, password_hash, password_salt, password_iterations,
                     role, is_active, must_change_password, failed_login_attempts, locked_until, created_at, updated_at)
                    VALUES($id, $username, $display, $hash, $salt, $iterations, $role, 1, 1, 0, NULL, $now, $now);
                    """;
                Add(insert, "$id", id);
                Add(insert, "$username", request.Username.Trim());
                Add(insert, "$display", request.DisplayName.Trim());
                Add(insert, "$hash", Convert.ToBase64String(Hash(request.Password, salt)));
                Add(insert, "$salt", Convert.ToBase64String(salt));
                Add(insert, "$iterations", Iterations);
                Add(insert, "$role", request.Role);
                Add(insert, "$now", now);
                try { await insert.ExecuteNonQueryAsync(ct); }
                catch (Microsoft.Data.Sqlite.SqliteException error) when (error.SqliteErrorCode == 19)
                {
                    await tx.RollbackAsync(ct);
                    return Results.Conflict(new { message = "Username already exists or violates an account rule." });
                }
            }
            await AuditAsync(connection, tx, context, "create_user", id, new { role = request.Role }, ct);
            await tx.CommitAsync(ct);
            return Results.Created($"/api/v1/users/{id}", new { id, username = request.Username.Trim(), role = request.Role });
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> SetRoleAsync(
        string id, SetRoleRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        if (request.Role is not ("director" or "technician" or "viewer"))
            return Results.BadRequest(new { message = "Invalid role." });
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var tx = await connection.BeginTransactionAsync(ct);
            var currentRole = await ScalarStringAsync(connection, tx, "SELECT role FROM app_users WHERE id=$id;", id, ct);
            if (currentRole is null) return Results.NotFound();
            if (currentRole == "director" && request.Role != "director" &&
                await CountActiveDirectorsAsync(connection, tx, ct) <= 1)
                return Results.Conflict(new { message = "The last active administrator cannot be demoted." });

            await using var update = connection.CreateCommand();
            update.Transaction = tx;
            update.CommandText = "UPDATE app_users SET role=$role, updated_at=$now WHERE id=$id;";
            Add(update, "$role", request.Role);
            Add(update, "$now", DateTimeOffset.UtcNow.ToString("O"));
            Add(update, "$id", id);
            await update.ExecuteNonQueryAsync(ct);
            await AuditAsync(connection, tx, context, "change_user_role", id, new { role = request.Role }, ct);
            await tx.CommitAsync(ct);
            return Results.Ok(new { id, role = request.Role });
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> SetActiveAsync(
        string id, SetActiveRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var tx = await connection.BeginTransactionAsync(ct);
            var role = await ScalarStringAsync(connection, tx, "SELECT role FROM app_users WHERE id=$id;", id, ct);
            if (role is null) return Results.NotFound();
            if (!request.IsActive && role == "director" &&
                await CountActiveDirectorsAsync(connection, tx, ct) <= 1)
                return Results.Conflict(new { message = "The last active administrator cannot be deactivated." });

            await using var update = connection.CreateCommand();
            update.Transaction = tx;
            update.CommandText = "UPDATE app_users SET is_active=$active, updated_at=$now WHERE id=$id;";
            Add(update, "$active", request.IsActive ? 1 : 0);
            Add(update, "$now", DateTimeOffset.UtcNow.ToString("O"));
            Add(update, "$id", id);
            await update.ExecuteNonQueryAsync(ct);
            await AuditAsync(connection, tx, context, request.IsActive ? "activate_user" : "deactivate_user", id, new { request.IsActive }, ct);
            await tx.CommitAsync(ct);
            return Results.Ok(new { id, isActive = request.IsActive });
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> ResetPasswordAsync(
        string id, ResetPasswordRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        if (request.NewPassword.Length < 10)
            return Results.ValidationProblem(new Dictionary<string, string[]> { ["newPassword"] = ["Password must contain at least 10 characters."] });
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var tx = await connection.BeginTransactionAsync(ct);
            if (await ScalarStringAsync(connection, tx, "SELECT id FROM app_users WHERE id=$id;", id, ct) is null)
                return Results.NotFound();
            var salt = RandomNumberGenerator.GetBytes(16);
            await using var update = connection.CreateCommand();
            update.Transaction = tx;
            update.CommandText = """
                UPDATE app_users SET password_hash=$hash, password_salt=$salt, password_iterations=$iterations,
                  must_change_password=1, failed_login_attempts=0, locked_until=NULL, updated_at=$now
                WHERE id=$id;
                """;
            Add(update, "$hash", Convert.ToBase64String(Hash(request.NewPassword, salt)));
            Add(update, "$salt", Convert.ToBase64String(salt));
            Add(update, "$iterations", Iterations);
            Add(update, "$now", DateTimeOffset.UtcNow.ToString("O"));
            Add(update, "$id", id);
            await update.ExecuteNonQueryAsync(ct);
            await AuditAsync(connection, tx, context, "reset_user_password", id, new { }, ct);
            await tx.CommitAsync(ct);
            return Results.Ok(new { id, mustChangePassword = true });
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static async Task<IResult> ChangeOwnPasswordAsync(
        ChangePasswordRequest request, HttpContext context, AssetFlowDbContext db, CancellationToken ct)
    {
        if (request.NewPassword.Length < 10)
            return Results.ValidationProblem(new Dictionary<string, string[]> { ["newPassword"] = ["Password must contain at least 10 characters."] });
        var userId = context.User.FindFirst("sub")?.Value;
        if (string.IsNullOrWhiteSpace(userId)) return Results.Unauthorized();
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var tx = await connection.BeginTransactionAsync(ct);
            await using var select = connection.CreateCommand();
            select.Transaction = tx;
            select.CommandText = "SELECT password_hash,password_salt,password_iterations FROM app_users WHERE id=$id AND is_active=1;";
            Add(select, "$id", userId);
            await using var reader = await select.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct)) return Results.Unauthorized();
            var storedHash = Convert.FromBase64String(reader.GetString(0));
            var salt = Convert.FromBase64String(reader.GetString(1));
            var iterations = Math.Clamp(reader.GetInt32(2), 120_000, Iterations);
            await reader.DisposeAsync();
            if (!CryptographicOperations.FixedTimeEquals(storedHash, Hash(request.CurrentPassword, salt, iterations)))
                return Results.Unauthorized();

            var newSalt = RandomNumberGenerator.GetBytes(16);
            await using var update = connection.CreateCommand();
            update.Transaction = tx;
            update.CommandText = """
                UPDATE app_users SET password_hash=$hash,password_salt=$salt,password_iterations=$iterations,
                must_change_password=0,failed_login_attempts=0,locked_until=NULL,updated_at=$now WHERE id=$id;
                """;
            Add(update, "$hash", Convert.ToBase64String(Hash(request.NewPassword, newSalt)));
            Add(update, "$salt", Convert.ToBase64String(newSalt));
            Add(update, "$iterations", Iterations);
            Add(update, "$now", DateTimeOffset.UtcNow.ToString("O"));
            Add(update, "$id", userId);
            await update.ExecuteNonQueryAsync(ct);
            await AuditAsync(connection, tx, context, "change_own_password", userId, new { }, ct);
            await tx.CommitAsync(ct);
            return Results.Ok(new { changed = true });
        }
        finally { if (opened) await connection.CloseAsync(); }
    }

    private static Dictionary<string, string[]>? Validate(string username, string displayName, string password, string role)
    {
        var errors = new Dictionary<string, string[]>();
        if (!UsernamePattern.IsMatch(username.Trim())) errors["username"] = ["Username must be 3–40 English letters, digits, dots, underscores or hyphens."];
        if (displayName.Trim().Length is < 2 or > 100) errors["displayName"] = ["Display name must be 2–100 characters."];
        if (password.Length < 10) errors["password"] = ["Password must contain at least 10 characters."];
        if (role is not ("director" or "technician" or "viewer")) errors["role"] = ["Invalid role."];
        return errors.Count == 0 ? null : errors;
    }

    private static byte[] Hash(string password, byte[] salt, int iterations = Iterations) =>
        Rfc2898DeriveBytes.Pbkdf2(Encoding.UTF8.GetBytes(password), salt, iterations, HashAlgorithmName.SHA256, 32);

    private static async Task<int> CountActiveDirectorsAsync(DbConnection connection, DbTransaction tx, CancellationToken ct)
    {
        await using var cmd = connection.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = "SELECT COUNT(*) FROM app_users WHERE role='director' AND is_active=1;";
        return Convert.ToInt32(await cmd.ExecuteScalarAsync(ct));
    }

    private static async Task<string?> ScalarStringAsync(DbConnection connection, DbTransaction tx, string sql, string id, CancellationToken ct)
    {
        await using var cmd = connection.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = sql;
        Add(cmd, "$id", id);
        var value = await cmd.ExecuteScalarAsync(ct);
        return value is null or DBNull ? null : Convert.ToString(value);
    }

    private static async Task AuditAsync(DbConnection connection, DbTransaction tx, HttpContext context,
        string action, string entityId, object details, CancellationToken ct)
    {
        await using var cmd = connection.CreateCommand();
        cmd.Transaction = tx;
        cmd.CommandText = """
            INSERT INTO audit_logs(id,user_id,username,action,entity_type,entity_id,details_json,created_at)
            VALUES($id,$user,$username,$action,'app_users',$entity,$details,$created);
            """;
        Add(cmd, "$id", Guid.NewGuid().ToString("D"));
        Add(cmd, "$user", context.User.FindFirst("sub")?.Value);
        Add(cmd, "$username", context.User.Identity?.Name ?? "unknown");
        Add(cmd, "$action", action);
        Add(cmd, "$entity", entityId);
        Add(cmd, "$details", System.Text.Json.JsonSerializer.Serialize(details));
        Add(cmd, "$created", DateTimeOffset.UtcNow.ToString("O"));
        await cmd.ExecuteNonQueryAsync(ct);
    }

    private static void Add(DbCommand command, string name, object? value)
    {
        var parameter = command.CreateParameter();
        parameter.ParameterName = name;
        parameter.Value = value ?? DBNull.Value;
        command.Parameters.Add(parameter);
    }
}

public sealed record CreateUserRequest(string Username, string DisplayName, string Password, string Role);
public sealed record SetRoleRequest(string Role);
public sealed record SetActiveRequest(bool IsActive);
public sealed record ResetPasswordRequest(string NewPassword);
public sealed record ChangePasswordRequest(string CurrentPassword, string NewPassword);
