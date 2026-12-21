using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using Microsoft.IdentityModel.Tokens;

namespace AssetFlow.Api.Security;

public sealed class JwtTokenIssuer(byte[] signingKey, IConfiguration configuration)
{
    private readonly string _issuer = configuration["Jwt:Issuer"] ?? "AssetFlow.Api";
    private readonly string _audience = configuration["Jwt:Audience"] ?? "AssetFlow.Clients";
    private readonly int _lifetimeMinutes = Math.Clamp(configuration.GetValue("Jwt:LifetimeMinutes", 480), 15, 1440);

    public object Issue(string userId, string username, string displayName, string role, bool mustChangePassword)
    {
        var now = DateTime.UtcNow;
        var expires = now.AddMinutes(_lifetimeMinutes);
        var claims = new[]
        {
            new Claim(JwtRegisteredClaimNames.Sub, userId),
            new Claim("name", username),
            new Claim("display_name", displayName),
            new Claim("role", role),
            new Claim("must_change_password", mustChangePassword ? "true" : "false"),
        };
        var credentials = new SigningCredentials(new SymmetricSecurityKey(signingKey), SecurityAlgorithms.HmacSha256);
        var token = new JwtSecurityToken(_issuer, _audience, claims, now, expires, credentials);
        return new
        {
            accessToken = new JwtSecurityTokenHandler().WriteToken(token),
            tokenType = "Bearer",
            expiresAtUtc = expires,
            user = new { id = userId, username, displayName, role, mustChangePassword }
        };
    }
}
