using System.Data.Common;
using System.Reflection;

namespace AssetFlow.Api.Data;

/// <summary>
/// Applies embedded, ordered SQLite SQL migrations once per database.
/// Each migration and its history row commit atomically.
/// </summary>
public static class SqliteMigrationRunner
{
    public static async Task ApplyAsync(DbConnection connection, Assembly migrationsAssembly, CancellationToken cancellationToken = default)
    {
        var openedHere = connection.State != System.Data.ConnectionState.Open;
        if (openedHere) await connection.OpenAsync(cancellationToken);

        try
        {
            await using (var createHistory = connection.CreateCommand())
            {
                createHistory.CommandText = """
                    CREATE TABLE IF NOT EXISTS schema_migrations (
                        migration_id TEXT NOT NULL PRIMARY KEY,
                        applied_at_utc TEXT NOT NULL
                    );
                    """;
                await createHistory.ExecuteNonQueryAsync(cancellationToken);
            }

            var resources = migrationsAssembly.GetManifestResourceNames()
                .Where(name => name.Contains(".Migrations.", StringComparison.Ordinal) && name.EndsWith(".sql", StringComparison.OrdinalIgnoreCase))
                .OrderBy(name => name, StringComparer.Ordinal)
                .ToArray();

            foreach (var resourceName in resources)
            {
                var marker = resourceName.LastIndexOf(".Migrations.", StringComparison.Ordinal);
                var migrationId = resourceName[(marker + ".Migrations.".Length)..^4];

                await using (var check = connection.CreateCommand())
                {
                    check.CommandText = "SELECT 1 FROM schema_migrations WHERE migration_id = $id LIMIT 1;";
                    var parameter = check.CreateParameter();
                    parameter.ParameterName = "$id";
                    parameter.Value = migrationId;
                    check.Parameters.Add(parameter);
                    if (await check.ExecuteScalarAsync(cancellationToken) is not null) continue;
                }

                await using var transaction = await connection.BeginTransactionAsync(cancellationToken);
                try
                {
                    await using var stream = migrationsAssembly.GetManifestResourceStream(resourceName)
                        ?? throw new InvalidOperationException($"Missing embedded migration: {resourceName}");
                    using var reader = new StreamReader(stream);
                    var sql = await reader.ReadToEndAsync(cancellationToken);

                    await using (var apply = connection.CreateCommand())
                    {
                        apply.Transaction = transaction;
                        apply.CommandText = sql;
                        await apply.ExecuteNonQueryAsync(cancellationToken);
                    }

                    await using (var record = connection.CreateCommand())
                    {
                        record.Transaction = transaction;
                        record.CommandText = "INSERT INTO schema_migrations(migration_id, applied_at_utc) VALUES ($id, $at);";
                        var id = record.CreateParameter();
                        id.ParameterName = "$id";
                        id.Value = migrationId;
                        record.Parameters.Add(id);
                        var appliedAt = record.CreateParameter();
                        appliedAt.ParameterName = "$at";
                        appliedAt.Value = DateTimeOffset.UtcNow.ToString("O");
                        record.Parameters.Add(appliedAt);
                        await record.ExecuteNonQueryAsync(cancellationToken);
                    }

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
}
