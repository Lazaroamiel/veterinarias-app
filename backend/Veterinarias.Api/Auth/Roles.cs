using System.Text.Json;
namespace Veterinarias.Api.Auth;

public static class Roles
{
    public const string Client = "client";
    public const string Admin = "admin";
    public const string SuperAdmin = "superadmin";

    // app_metadata can only be written by a privileged Supabase administrator.
    // user_metadata, supplied by the account holder, has no authorization effect.
    public static string FromVerifiedUser(JsonElement user)
    {
        if (!user.TryGetProperty("app_metadata", out var metadata) ||
            metadata.ValueKind != JsonValueKind.Object ||
            !metadata.TryGetProperty("role", out var role) ||
            role.ValueKind != JsonValueKind.String) return Client;
        return role.GetString() switch { Admin => Admin, SuperAdmin => SuperAdmin, _ => Client };
    }
}
