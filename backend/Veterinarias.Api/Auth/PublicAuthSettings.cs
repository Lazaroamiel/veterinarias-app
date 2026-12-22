namespace Veterinarias.Api.Auth;

public sealed record PublicAuthSettings(string Url, string PublishableKey)
{
    public static PublicAuthSettings? From(IConfiguration config, bool development)
    {
        var url = config["Supabase:Url"];
        var key = config["Supabase:PublishableKey"];
        // Never expose a private service_role/secret key from the config endpoint.
        if (string.IsNullOrWhiteSpace(key) || !key.StartsWith("sb_publishable_", StringComparison.Ordinal) ||
            !Uri.TryCreate(url, UriKind.Absolute, out var uri) ||
            !(uri.Scheme == "https" || (development && uri.IsLoopback && uri.Scheme == "http")) ||
            !string.IsNullOrEmpty(uri.UserInfo) || !string.IsNullOrEmpty(uri.Query) ||
            !string.IsNullOrEmpty(uri.Fragment) || uri.AbsolutePath != "/") return null;
        return new PublicAuthSettings(uri.GetLeftPart(UriPartial.Authority), key);
    }
}
