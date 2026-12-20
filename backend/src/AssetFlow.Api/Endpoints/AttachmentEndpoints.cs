using System.Data.Common;
using System.Security.Cryptography;
using System.Text;
using AssetFlow.Api.Data;
using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Endpoints;

/// <summary>
/// Encrypted central attachment store. Binary data is never exposed as a
/// filesystem path; only opaque IDs and validated metadata cross the API.
/// </summary>
public static class AttachmentEndpoints
{
    private const int MaximumBytes = 25 * 1024 * 1024;
    private static readonly byte[] Magic = Encoding.ASCII.GetBytes("AFATT01");
    private static readonly IReadOnlyDictionary<string, string> EntityTables =
        new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            ["device"] = "devices",
            ["employee"] = "employees",
            ["maintenance"] = "maintenance_tickets",
            ["maintenance_ticket"] = "maintenance_tickets",
            ["custody_document"] = "custody_documents",
            ["accessory"] = "asset_accessories",
            ["asset_accessory"] = "asset_accessories",
            ["device_component"] = "device_components",
            ["network_room"] = "network_rooms",
            ["network_outlet"] = "network_outlets",
            ["network_cable"] = "network_cables",
            ["network_cable_route"] = "network_cable_routes",
            ["stock_item"] = "stock_items"
        };

    public static IEndpointRouteBuilder MapAttachmentEndpoints(
        this IEndpointRouteBuilder endpoints,
        string storageRoot,
        byte[] encryptionKey)
    {
        Directory.CreateDirectory(storageRoot);
        var group = endpoints.MapGroup("/api/v1/attachments").RequireAuthorization();
        group.MapGet("/", (string entityType, string entityId, AssetFlowDbContext db, CancellationToken ct) =>
            ListAsync(entityType, entityId, db, ct));
        group.MapGet("/all", (int? limit, int? offset, AssetFlowDbContext db, CancellationToken ct) =>
            ListAllAsync(limit, offset, db, ct));
        group.MapPost("/{entityType}/{entityId}", (string entityType, string entityId, HttpContext context,
            AssetFlowDbContext db, CancellationToken ct) =>
            UploadAsync(entityType, entityId, context, db, storageRoot, encryptionKey, ct));
        group.MapGet("/{id}", (string id, AssetFlowDbContext db, CancellationToken ct) =>
            GetMetadataAsync(id, db, ct));
        group.MapGet("/{id}/content", (string id, HttpContext context, AssetFlowDbContext db,
            CancellationToken ct) =>
            DownloadAsync(id, context, db, storageRoot, encryptionKey, ct));
        group.MapDelete("/{id}", (string id, HttpContext context, AssetFlowDbContext db,
            CancellationToken ct) =>
            DeleteAsync(id, context, db, storageRoot, ct));
        return endpoints;
    }

    private static async Task<IResult> UploadAsync(
        string entityType, string entityId, HttpContext context, AssetFlowDbContext db,
        string storageRoot, byte[] encryptionKey, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        if (!EntityTables.TryGetValue(entityType, out var table))
            return Results.BadRequest(new { message = "Unsupported attachment entity type." });
        if (string.IsNullOrWhiteSpace(entityId) || entityId.Length > 128)
            return Results.BadRequest(new { message = "Invalid entity identifier." });
        if (context.Request.ContentLength is > MaximumBytes)
            return Results.StatusCode(StatusCodes.Status413PayloadTooLarge);

        var fileNameHeader = context.Request.Headers["X-File-Name"].ToString();
        string decodedFileName;
        try { decodedFileName = Uri.UnescapeDataString(fileNameHeader); }
        catch (UriFormatException) { return Results.BadRequest(new { message = "Invalid file name encoding." }); }
        if (decodedFileName.Contains('/') || decodedFileName.Contains('\\'))
            return Results.BadRequest(new { message = "File names cannot contain path separators." });
        var originalName = Path.GetFileName(decodedFileName).Trim();
        if (string.IsNullOrWhiteSpace(originalName) || originalName.Length > 180)
            return Results.BadRequest(new { message = "X-File-Name is required and must not exceed 180 characters." });
        if (originalName.StartsWith('.') || originalName.Any(char.IsControl))
            return Results.BadRequest(new { message = "Invalid attachment file name." });
        var extension = Path.GetExtension(originalName).ToLowerInvariant();
        if (extension is ".exe" or ".dll" or ".com" or ".bat" or ".cmd" or ".ps1" or ".sh" or ".msi" or ".scr" or ".js" or ".vbs")
            return Results.BadRequest(new { message = "Executable or script attachments are not accepted." });

        var clearBytes = await ReadBoundedBodyAsync(context, ct);
        if (clearBytes is null)
            return Results.StatusCode(StatusCodes.Status413PayloadTooLarge);
        if (clearBytes.Length == 0)
            return Results.BadRequest(new { message = "Attachment content is empty." });
        if (!await EntityExistsAsync(db.Database.GetDbConnection(), table, entityId, ct))
            return Results.NotFound(new { message = "The attachment target record does not exist." });

        var suppliedId = context.Request.Headers["X-AssetFlow-Attachment-Id"].ToString();
        var id = string.IsNullOrWhiteSpace(suppliedId) ? Guid.NewGuid().ToString("D") : suppliedId.Trim();
        if (!Guid.TryParse(id, out _))
            return Results.BadRequest(new { message = "Attachment ID must be a UUID." });

        var relativePath = id + ".afenc";
        var destination = Path.GetFullPath(Path.Combine(storageRoot, relativePath));
        if (!IsWithin(storageRoot, destination))
            return Results.BadRequest(new { message = "Invalid attachment storage path." });
        var temporary = destination + "." + Guid.NewGuid().ToString("N") + ".tmp";
        var now = DateTimeOffset.UtcNow;
        var mimeType = NormalizeMimeType(context.Request.ContentType);
        var digest = Convert.ToHexString(SHA256.HashData(clearBytes)).ToLowerInvariant();
        var encrypted = Encrypt(clearBytes, encryptionKey, id);

        try
        {
            await File.WriteAllBytesAsync(temporary, encrypted, ct);
            File.Move(temporary, destination, overwrite: false);
            var connection = db.Database.GetDbConnection();
            var opened = connection.State != System.Data.ConnectionState.Open;
            if (opened) await connection.OpenAsync(ct);
            try
            {
                await using var transaction = await connection.BeginTransactionAsync(ct);
                try
                {
                    await using var insert = connection.CreateCommand();
                    insert.Transaction = transaction;
                    insert.CommandText = """
                        INSERT INTO attachments
                        (id,entity_type,entity_id,original_name,relative_path,mime_type,size_bytes,sha256,created_at)
                        VALUES($id,$entityType,$entityId,$name,$path,$mime,$size,$sha,$created);
                        """;
                    Add(insert, "$id", id);
                    Add(insert, "$entityType", entityType.Trim().ToLowerInvariant());
                    Add(insert, "$entityId", entityId);
                    Add(insert, "$name", originalName);
                    Add(insert, "$path", relativePath);
                    Add(insert, "$mime", mimeType);
                    Add(insert, "$size", clearBytes.Length);
                    Add(insert, "$sha", digest);
                    Add(insert, "$created", now.ToString("O"));
                    await insert.ExecuteNonQueryAsync(ct);
                    await transaction.CommitAsync(ct);
                }
                catch
                {
                    await transaction.RollbackAsync(ct);
                    throw;
                }
            }
            finally
            {
                if (opened) await connection.CloseAsync();
            }

            return Results.Created($"/api/v1/attachments/{id}", new
            {
                id, entityType, entityId, originalName, mimeType,
                sizeBytes = clearBytes.Length, sha256 = digest, createdAt = now
            });
        }
        catch (Microsoft.Data.Sqlite.SqliteException error) when (error.SqliteErrorCode == 19)
        {
            if (File.Exists(destination)) File.Delete(destination);
            return Results.Conflict(new { message = "Attachment ID already exists or its entity reference is invalid." });
        }
        catch
        {
            if (File.Exists(temporary)) File.Delete(temporary);
            if (File.Exists(destination)) File.Delete(destination);
            throw;
        }
    }

    private static async Task<IResult> ListAsync(
        string entityType, string entityId, AssetFlowDbContext db, CancellationToken ct)
    {
        if (!EntityTables.ContainsKey(entityType))
            return Results.BadRequest(new { message = "Unsupported attachment entity type." });
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT id,entity_type,entity_id,original_name,mime_type,size_bytes,sha256,created_at
                FROM attachments
                WHERE entity_type=$type AND entity_id=$entity
                ORDER BY created_at DESC;
                """;
            Add(command, "$type", entityType.Trim().ToLowerInvariant());
            Add(command, "$entity", entityId);
            return Results.Ok(await ReadMetadataAsync(command, ct));
        }
        finally
        {
            if (opened) await connection.CloseAsync();
        }
    }

    private static async Task<IResult> ListAllAsync(
        int? limit, int? offset, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT id,entity_type,entity_id,original_name,mime_type,size_bytes,sha256,created_at
                FROM attachments
                ORDER BY created_at DESC, id
                LIMIT $limit OFFSET $offset;
                """;
            Add(command, "$limit", Math.Clamp(limit ?? 200, 1, 500));
            Add(command, "$offset", Math.Max(0, offset ?? 0));
            return Results.Ok(await ReadMetadataAsync(command, ct));
        }
        finally
        {
            if (opened) await connection.CloseAsync();
        }
    }

    private static async Task<IResult> GetMetadataAsync(
        string id, AssetFlowDbContext db, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT id,entity_type,entity_id,original_name,mime_type,size_bytes,sha256,created_at
                FROM attachments WHERE id=$id LIMIT 1;
                """;
            Add(command, "$id", id);
            var rows = await ReadMetadataAsync(command, ct);
            return rows.Count == 0 ? Results.NotFound() : Results.Ok(rows[0]);
        }
        finally
        {
            if (opened) await connection.CloseAsync();
        }
    }

    private static async Task<IResult> DownloadAsync(
        string id, HttpContext context, AssetFlowDbContext db,
        string storageRoot, byte[] encryptionKey, CancellationToken ct)
    {
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = """
                SELECT relative_path,original_name,mime_type,size_bytes,sha256
                FROM attachments WHERE id=$id LIMIT 1;
                """;
            Add(command, "$id", id);
            await using var reader = await command.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct)) return Results.NotFound();
            var relative = reader.GetString(0);
            var originalName = reader.GetString(1);
            var mimeType = reader.IsDBNull(2) ? "application/octet-stream" : reader.GetString(2);
            var size = reader.GetInt32(3);
            var sha = reader.GetString(4);
            await reader.DisposeAsync();

            var path = Path.GetFullPath(Path.Combine(storageRoot, relative));
            if (!IsWithin(storageRoot, path) || !File.Exists(path))
                return Results.Problem(title: "Attachment file is missing or its path is invalid.", statusCode: 500);
            var encrypted = await File.ReadAllBytesAsync(path, ct);
            var clear = Decrypt(encrypted, encryptionKey, id);
            if (clear.Length != size ||
                !CryptographicOperations.FixedTimeEquals(SHA256.HashData(clear), Convert.FromHexString(sha)))
                return Results.Problem(title: "Attachment integrity check failed.", statusCode: 500);

            context.Response.Headers["X-Content-Type-Options"] = "nosniff";
            context.Response.Headers["Content-Disposition"] = "attachment";
            return Results.File(clear, mimeType, fileDownloadName: originalName);
        }
        finally
        {
            if (opened) await connection.CloseAsync();
        }
    }

    private static async Task<IResult> DeleteAsync(
        string id, HttpContext context, AssetFlowDbContext db, string storageRoot, CancellationToken ct)
    {
        if (!CanWrite(context)) return Results.Forbid();
        var connection = db.Database.GetDbConnection();
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        string? relative = null;
        try
        {
            await using var transaction = await connection.BeginTransactionAsync(ct);
            try
            {
                await using var select = connection.CreateCommand();
                select.Transaction = transaction;
                select.CommandText = "SELECT relative_path FROM attachments WHERE id=$id;";
                Add(select, "$id", id);
                relative = await select.ExecuteScalarAsync(ct) as string;
                if (relative is null)
                {
                    await transaction.RollbackAsync(ct);
                    return Results.NotFound();
                }
                await using var delete = connection.CreateCommand();
                delete.Transaction = transaction;
                delete.CommandText = "DELETE FROM attachments WHERE id=$id;";
                Add(delete, "$id", id);
                await delete.ExecuteNonQueryAsync(ct);
                await transaction.CommitAsync(ct);
            }
            catch
            {
                await transaction.RollbackAsync(ct);
                throw;
            }
        }
        finally
        {
            if (opened) await connection.CloseAsync();
        }

        var path = Path.GetFullPath(Path.Combine(storageRoot, relative));
        if (IsWithin(storageRoot, path) && File.Exists(path)) File.Delete(path);
        return Results.Ok(new { id, deleted = true });
    }

    private static async Task<byte[]?> ReadBoundedBodyAsync(HttpContext context, CancellationToken ct)
    {
        await using var buffer = new MemoryStream();
        var block = new byte[64 * 1024];
        while (true)
        {
            var read = await context.Request.Body.ReadAsync(block.AsMemory(), ct);
            if (read == 0) break;
            if (buffer.Length + read > MaximumBytes) return null;
            await buffer.WriteAsync(block.AsMemory(0, read), ct);
        }
        return buffer.ToArray();
    }

    private static byte[] Encrypt(byte[] clear, byte[] key, string id)
    {
        var nonce = RandomNumberGenerator.GetBytes(12);
        var tag = new byte[16];
        var cipher = new byte[clear.Length];
        using var aes = new AesGcm(key, 16);
        aes.Encrypt(nonce, clear, cipher, tag, Encoding.UTF8.GetBytes(id));
        return [.. Magic, .. nonce, .. tag, .. cipher];
    }

    private static byte[] Decrypt(byte[] stored, byte[] key, string id)
    {
        const int headerLength = 7 + 12 + 16;
        if (stored.Length < headerLength || !stored.AsSpan(0, Magic.Length).SequenceEqual(Magic))
            throw new CryptographicException("Attachment encryption format is invalid.");
        var nonce = stored.AsSpan(Magic.Length, 12);
        var tag = stored.AsSpan(Magic.Length + 12, 16);
        var cipher = stored.AsSpan(headerLength);
        var clear = new byte[cipher.Length];
        using var aes = new AesGcm(key, 16);
        aes.Decrypt(nonce, cipher, tag, clear, Encoding.UTF8.GetBytes(id));
        return clear;
    }

    private static string NormalizeMimeType(string? contentType)
    {
        var mime = contentType?.Split(';', 2)[0].Trim().ToLowerInvariant();
        if (string.IsNullOrWhiteSpace(mime) || mime.Length > 120 ||
            mime.Any(ch => !(char.IsAsciiLetterOrDigit(ch) || ch is '/' or '-' or '+' or '.')))
            return "application/octet-stream";
        return mime;
    }

    private static bool IsWithin(string root, string path)
    {
        var fullRoot = Path.GetFullPath(root);
        return path.StartsWith(fullRoot + Path.DirectorySeparatorChar,
            OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal);
    }

    private static bool CanWrite(HttpContext context) =>
        context.User.IsInRole("director") || context.User.IsInRole("technician");

    private static async Task<bool> EntityExistsAsync(
        DbConnection connection, string table, string id, CancellationToken ct)
    {
        var allowed = EntityTables.Values.Contains(table, StringComparer.OrdinalIgnoreCase);
        if (!allowed) return false;
        var opened = connection.State != System.Data.ConnectionState.Open;
        if (opened) await connection.OpenAsync(ct);
        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = $"SELECT 1 FROM \"{table}\" WHERE id=$id LIMIT 1;";
            Add(command, "$id", id);
            return await command.ExecuteScalarAsync(ct) is not null;
        }
        finally
        {
            if (opened) await connection.CloseAsync();
        }
    }

    private static async Task<List<Dictionary<string, object?>>> ReadMetadataAsync(DbCommand command, CancellationToken ct)
    {
        await using var reader = await command.ExecuteReaderAsync(ct);
        var rows = new List<Dictionary<string, object?>>();
        while (await reader.ReadAsync(ct))
        {
            var row = new Dictionary<string, object?>();
            for (var i = 0; i < reader.FieldCount; i++)
                row[reader.GetName(i)] = reader.IsDBNull(i) ? null : reader.GetValue(i);
            row["contentUrl"] = $"/api/v1/attachments/{row["id"]}/content";
            rows.Add(row);
        }
        return rows;
    }

    private static void Add(DbCommand command, string name, object? value)
    {
        var parameter = command.CreateParameter();
        parameter.ParameterName = name;
        parameter.Value = value ?? DBNull.Value;
        command.Parameters.Add(parameter);
    }
}

