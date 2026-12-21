using System.Security.Cryptography;
using System.Text;

namespace AssetFlow.Api.Security;

public static class JwtSigningKeyProvider
{
    public static byte[] GetOrCreate(string databaseDirectory)
    {
        var configured = Environment.GetEnvironmentVariable("ASSETFLOW_JWT_SIGNING_KEY");
        if (!string.IsNullOrWhiteSpace(configured))
        {
            if (Encoding.UTF8.GetByteCount(configured) < 32)
                throw new InvalidOperationException("ASSETFLOW_JWT_SIGNING_KEY must contain at least 32 UTF-8 bytes.");
            return SHA256.HashData(Encoding.UTF8.GetBytes(configured));
        }

        Directory.CreateDirectory(databaseDirectory);
        var path = Path.Combine(databaseDirectory, "asset-flow.jwt.key");
        if (File.Exists(path))
        {
            var existing = File.ReadAllBytes(path);
            if (existing.Length != 32)
                throw new InvalidOperationException("The stored JWT signing key is invalid. Restore it from backup or configure ASSETFLOW_JWT_SIGNING_KEY.");
            return existing;
        }

        var generated = RandomNumberGenerator.GetBytes(32);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        File.WriteAllBytes(temporary, generated);
        try
        {
            File.Move(temporary, path, overwrite: false);
        }
        catch (IOException) when (File.Exists(path))
        {
            CryptographicOperations.ZeroMemory(generated);
            return File.ReadAllBytes(path);
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }

        if (!OperatingSystem.IsWindows())
            File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite);
        return generated;
    }
}
