using System.Data;
using System.Data.Common;
using System.Reflection;

namespace AssetFlow.Api.Data;

public static class SqliteMigrationRunner
{
    public static async Task ApplyAsync(
        DbConnection connection,
        Assembly migrationsAssembly,
        CancellationToken cancellationToken = default)
    {
        var openedHere = connection.State != ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(cancellationToken);

        try
        {
            await ExecuteAsync(connection, null, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;", cancellationToken);
            await ExecuteAsync(connection, null, """
                CREATE TABLE IF NOT EXISTS schema_migrations (
                    migration_id TEXT NOT NULL PRIMARY KEY,
                    applied_at_utc TEXT NOT NULL
                );
                """, cancellationToken);

            var resources = migrationsAssembly.GetManifestResourceNames()
                .Where(name => name.Contains(".Migrations.", StringComparison.Ordinal) &&
                               name.EndsWith(".sql", StringComparison.OrdinalIgnoreCase))
                .OrderBy(name => name, StringComparer.Ordinal)
                .ToArray();

            foreach (var resourceName in resources)
            {
                var marker = resourceName.LastIndexOf(".Migrations.", StringComparison.Ordinal);
                var migrationId = resourceName[(marker + ".Migrations.".Length)..^4];

                await using (var check = connection.CreateCommand())
                {
                    check.CommandText = "SELECT 1 FROM schema_migrations WHERE migration_id = $id LIMIT 1;";
                    AddParameter(check, "$id", migrationId);
                    if (await check.ExecuteScalarAsync(cancellationToken) is not null) continue;
                }

                await using var transaction = await connection.BeginTransactionAsync(cancellationToken);
                try
                {
                    await using var stream = migrationsAssembly.GetManifestResourceStream(resourceName)
                        ?? throw new InvalidOperationException($"Missing embedded migration: {resourceName}");
                    using var reader = new StreamReader(stream);
                    var sql = await reader.ReadToEndAsync(cancellationToken);

                    await ExecuteAsync(connection, transaction, sql, cancellationToken);
                    await using var record = connection.CreateCommand();
                    record.Transaction = transaction;
                    record.CommandText = "INSERT INTO schema_migrations(migration_id, applied_at_utc) VALUES ($id, $at);";
                    AddParameter(record, "$id", migrationId);
                    AddParameter(record, "$at", DateTimeOffset.UtcNow.ToString("O"));
                    await record.ExecuteNonQueryAsync(cancellationToken);
                    await transaction.CommitAsync(cancellationToken);
                }
                catch
                {
                    await transaction.RollbackAsync(cancellationToken);
                    throw;
                }
            }
        }
        finally
        {
            if (openedHere) await connection.CloseAsync();
        }
    }

    internal static async Task<int> ExecuteAsync(
        DbConnection connection, DbTransaction? transaction, string sql, CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = sql;
        return await command.ExecuteNonQueryAsync(cancellationToken);
    }

    internal static void AddParameter(DbCommand command, string name, object? value)
    {
        var parameter = command.CreateParameter();
        parameter.ParameterName = name;
        parameter.Value = value ?? DBNull.Value;
        command.Parameters.Add(parameter);
    }
}
