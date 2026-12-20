using System.Data.Common;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using AssetFlow.Api.Data;
using AssetFlow.Api.Security;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

public static class AuthEndpoints
{
    private const int PasswordIterations = 600_000;
    private const int SaltLength = 16;
    private const int HashLength = 32;
    private const int MaxFailures = 5;
    private static readonly TimeSpan LockDuration = TimeSpan.FromMinutes(15);
    private static readonly Regex UsernamePattern = new("^[a-zA-Z0-9_.-]{3,40}$", RegexOptions.Compiled);

    public static IEndpointRouteBuilder MapAuthEndpoints(this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapPost("/api/v1/auth/bootstrap", BootstrapAsync).AllowAnonymous();
        endpoints.MapPost("/api/v1/auth/login", LoginAsync).AllowAnonymous();
        endpoints.MapGet("/api/v1/auth/me", (HttpContext context) =>
            Results.Ok(new
            {
                id = context.User.FindFirst("sub")?.Value,
                username = context.User.Identity?.Name,
                displayName = context.User.FindFirst("display_name")?.Value,
                role = context.User.FindFirst("role")?.Value,
                mustChangePassword = context.User.FindFirst("must_change_password")?.Value == "true"
            })).RequireAuthorization();
        return endpoints;
    }

    private static async Task<IResult> BootstrapAsync(
        BootstrapRequest request,
        AssetFlowDbContext db,
        JwtTokenIssuer tokens,
        CancellationToken cancellationToken)
    {
        var validation = ValidateIdentity(request.Username, request.DisplayName, request.Password);
        if (validation is not null) return Results.ValidationProblem(validation);

        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(cancellationToken);
        try
        {
            await using var transaction = await connection.BeginTransactionAsync(cancellationToken);
            await using var count = connection.CreateCommand();
            count.Transaction = transaction;
            count.CommandText = "SELECT COUNT(*) FROM app_users;";
            if (Convert.ToInt64(await count.ExecuteScalarAsync(cancellationToken), CultureInfo.InvariantCulture) != 0)
                return Results.Conflict(new { message = "The first administrator has already been created." });

            var normalizedUsername = request.Username.Trim();
            var displayName = request.DisplayName.Trim();
            var salt = RandomNumberGenerator.GetBytes(SaltLength);
            var hash = HashPassword(request.Password, salt, PasswordIterations);
            var userId = Guid.NewGuid().ToString("D");
            var now = DateTimeOffset.UtcNow.ToString("O");
            await using (var insert = connection.CreateCommand())
            {
                insert.Transaction = transaction;
                insert.CommandText = """
                    INSERT INTO app_users
                    (id, username, display_name, password_hash, password_salt, password_iterations,
                     role, is_active, must_change_password, failed_login_attempts, locked_until, created_at, updated_at)
                    VALUES ($id, $username, $display, $hash, $salt, $iterations,
                            'director', 1, 0, 0, NULL, $now, $now);
                    """;
                Add(insert, "$id", userId);
                Add(insert, "$username", normalizedUsername);
                Add(insert, "$display", displayName);
                Add(insert, "$hash", Convert.ToBase64String(hash));
                Add(insert, "$salt", Convert.ToBase64String(salt));
                Add(insert, "$iterations", PasswordIterations);
                Add(insert, "$now", now);
                await insert.ExecuteNonQueryAsync(cancellationToken);
            }
            await InsertAuditAsync(connection, transaction, userId, normalizedUsername,
                "bootstrap_first_administrator", "app_users", userId, cancellationToken);
            await transaction.CommitAsync(cancellationToken);
            return Results.Ok(tokens.Issue(userId, normalizedUsername, displayName, "director", false));
        }
        finally
        {
            if (openedHere) await connection.CloseAsync();
        }
    }

    private static async Task<IResult> LoginAsync(
        LoginRequest request,
        AssetFlowDbContext db,
        JwtTokenIssuer tokens,
        CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(request.Username) || string.IsNullOrEmpty(request.Password))
            return Results.BadRequest(new { message = "Username and password are required." });

        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(cancellationToken);
        try
        {
            await using var transaction = await connection.BeginTransactionAsync(cancellationToken);
            await using var select = connection.CreateCommand();
            select.Transaction = transaction;
            select.CommandText = """
                SELECT id, username, display_name, password_hash, password_salt, password_iterations,
                       role, is_active, must_change_password, failed_login_attempts, locked_until
                FROM app_users WHERE username = $username COLLATE NOCASE LIMIT 1;
                """;
            Add(select, "$username", request.Username.Trim());
            await using var reader = await select.ExecuteReaderAsync(cancellationToken);
            if (!await reader.ReadAsync(cancellationToken))
            {
                await reader.DisposeAsync();
                await transaction.RollbackAsync(cancellationToken);
                return Results.Unauthorized();
            }

            var id = reader.GetString(0);
            var username = reader.GetString(1);
            var displayName = reader.GetString(2);
            var encodedHash = reader.GetString(3);
            var encodedSalt = reader.GetString(4);
            var iterations = Math.Clamp(reader.GetInt32(5), 120_000, PasswordIterations);
            var role = reader.GetString(6);
            var active = reader.GetInt64(7) == 1;
            var mustChange = reader.GetInt64(8) == 1;
            var failures = reader.GetInt32(9);
            var lockedUntilText = reader.IsDBNull(10) ? null : reader.GetString(10);
            await reader.DisposeAsync();

            if (!active)
            {
                await transaction.RollbackAsync(cancellationToken);
                return Results.Unauthorized();
            }
            if (DateTimeOffset.TryParse(lockedUntilText, CultureInfo.InvariantCulture,
                    DateTimeStyles.RoundtripKind, out var lockedUntil) && lockedUntil > DateTimeOffset.UtcNow)
            {
                await transaction.RollbackAsync(cancellationToken);
                return Results.Problem(title: "Account temporarily locked", statusCode: StatusCodes.Status423Locked);
            }

            byte[] expected;
            byte[] saltBytes;
            try
            {
                expected = Convert.FromBase64String(encodedHash);
                saltBytes = Convert.FromBase64String(encodedSalt);
            }
            catch (FormatException)
            {
                await transaction.RollbackAsync(cancellationToken);
                return Results.Unauthorized();
            }
            var candidate = HashPassword(request.Password, saltBytes, iterations);
            if (!CryptographicOperations.FixedTimeEquals(expected, candidate))
            {
                failures++;
                var lockUntil = failures >= MaxFailures
                    ? DateTimeOffset.UtcNow.Add(LockDuration).ToString("O")
                    : null;
                await using var failed = connection.CreateCommand();
                failed.Transaction = transaction;
                failed.CommandText = "UPDATE app_users SET failed_login_attempts=$failures, locked_until=$locked WHERE id=$id;";
                Add(failed, "$failures", failures);
                Add(failed, "$locked", lockUntil);
                Add(failed, "$id", id);
                await failed.ExecuteNonQueryAsync(cancellationToken);
                await transaction.CommitAsync(cancellationToken);
                return Results.Unauthorized();
            }

            if (iterations < PasswordIterations)
            {
                var newSalt = RandomNumberGenerator.GetBytes(SaltLength);
                var newHash = HashPassword(request.Password, newSalt, PasswordIterations);
                await using var upgrade = connection.CreateCommand();
                upgrade.Transaction = transaction;
                upgrade.CommandText = """
                    UPDATE app_users SET password_salt=$salt, password_hash=$hash, password_iterations=$iterations,
                      failed_login_attempts=0, locked_until=NULL, updated_at=$now WHERE id=$id;
                    """;
                Add(upgrade, "$salt", Convert.ToBase64String(newSalt));
                Add(upgrade, "$hash", Convert.ToBase64String(newHash));
                Add(upgrade, "$iterations", PasswordIterations);
                Add(upgrade, "$now", DateTimeOffset.UtcNow.ToString("O"));
                Add(upgrade, "$id", id);
                await upgrade.ExecuteNonQueryAsync(cancellationToken);
            }
            else
            {
                await using var reset = connection.CreateCommand();
                reset.Transaction = transaction;
                reset.CommandText = "UPDATE app_users SET failed_login_attempts=0, locked_until=NULL WHERE id=$id;";
                Add(reset, "$id", id);
                await reset.ExecuteNonQueryAsync(cancellationToken);
            }

            await InsertAuditAsync(connection, transaction, id, username, "sign_in", "app_users", id, cancellationToken);
            await transaction.CommitAsync(cancellationToken);
            return Results.Ok(tokens.Issue(id, username, displayName, role, mustChange));
        }
        finally
        {
            if (openedHere) await connection.CloseAsync();
        }
    }

    private static Dictionary<string, string[]>? ValidateIdentity(string username, string displayName, string password)
    {
        var errors = new Dictionary<string, string[]>();
        if (!UsernamePattern.IsMatch(username.Trim()))
            errors["username"] = ["Username must be 3–40 English letters, digits, dots, underscores or hyphens."];
        if (displayName.Trim().Length is < 2 or > 100)
            errors["displayName"] = ["Display name must be 2–100 characters."];
        if (password.Length < 10)
            errors["password"] = ["Password must contain at least 10 characters."];
        return errors.Count == 0 ? null : errors;
    }

    private static byte[] HashPassword(string password, byte[] salt, int iterations) =>
        Rfc2898DeriveBytes.Pbkdf2(Encoding.UTF8.GetBytes(password), salt, iterations,
            HashAlgorithmName.SHA256, HashLength);

    private static async Task InsertAuditAsync(
        DbConnection connection, DbTransaction transaction,
        string userId, string username, string action, string entityType, string entityId,
        CancellationToken cancellationToken)
    {
        await using var audit = connection.CreateCommand();
        audit.Transaction = transaction;
        audit.CommandText = """
            INSERT INTO audit_logs(id, user_id, username, action, entity_type, entity_id, details_json, created_at)
            VALUES($id, $user, $username, $action, $entity, $entityId, '{}', $created);
            """;
        Add(audit, "$id", Guid.NewGuid().ToString("D"));
        Add(audit, "$user", userId);
        Add(audit, "$username", username);
        Add(audit, "$action", action);
        Add(audit, "$entity", entityType);
        Add(audit, "$entityId", entityId);
        Add(audit, "$created", DateTimeOffset.UtcNow.ToString("O"));
        await audit.ExecuteNonQueryAsync(cancellationToken);
    }

    internal static void Add(DbCommand command, string name, object? value)
    {
        var parameter = command.CreateParameter();
        parameter.ParameterName = name;
        parameter.Value = value ?? DBNull.Value;
        command.Parameters.Add(parameter);
    }
}

public sealed record BootstrapRequest(string Username, string DisplayName, string Password);
public sealed record LoginRequest(string Username, string Password);
