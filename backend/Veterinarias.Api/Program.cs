using System.Net.Http.Headers;
using System.Text.Json;

var builder = WebApplication.CreateBuilder(args);
var origins = builder.Configuration.GetSection("Cors:Origins").Get<string[]>() ?? [];
builder.Services.AddCors(options => options.AddDefaultPolicy(policy =>
    policy.WithOrigins(origins).AllowAnyHeader().AllowAnyMethod()));
builder.Services.AddHttpClient("supabase", client => client.Timeout = TimeSpan.FromSeconds(10));
builder.Services.AddScoped<ProfileService>();

var app = builder.Build();
app.UseCors();
app.MapGet("/health", () => Results.Ok(new { status = "ok" }));
app.MapGet("/api/me", async (HttpContext context, ProfileService profiles, CancellationToken ct) =>
{
    var profile = await profiles.GetAsync(context, ct);
    return profile is null ? Results.Unauthorized() : Results.Ok(profile);
});
app.MapGet("/api/admin/access", async (HttpContext context, ProfileService profiles, CancellationToken ct) =>
{
    var profile = await profiles.GetAsync(context, ct);
    if (profile is null) return Results.Unauthorized();
    return profile.Role == "admin" ? Results.Ok(new { allowed = true }) : Results.StatusCode(403);
});
app.MapGet("/api/client/access", async (HttpContext context, ProfileService profiles, CancellationToken ct) =>
{
    var profile = await profiles.GetAsync(context, ct);
    if (profile is null) return Results.Unauthorized();
    return profile.Role == "client" ? Results.Ok(new { allowed = true }) : Results.StatusCode(403);
});
app.Run();

record UserProfile(string Email, string Role);

class ProfileService(IHttpClientFactory clients, IConfiguration config)
{
    public async Task<UserProfile?> GetAsync(HttpContext context, CancellationToken ct)
    {
        if (!AuthenticationHeaderValue.TryParse(context.Request.Headers.Authorization, out var header) ||
            !header.Scheme.Equals("Bearer", StringComparison.OrdinalIgnoreCase) ||
            string.IsNullOrWhiteSpace(header.Parameter)) return null;

        var url = config["Supabase:Url"];
        var key = config["Supabase:PublishableKey"];
        if (string.IsNullOrWhiteSpace(url) || string.IsNullOrWhiteSpace(key)) return null;

        // The provider validates the token; the browser cannot assign itself an administrator role.
        using var req = new HttpRequestMessage(HttpMethod.Get, url.TrimEnd('/') + "/auth/v1/user");
        req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", header.Parameter);
        req.Headers.Add("apikey", key);
        try
        {
            using var res = await clients.CreateClient("supabase").SendAsync(req, ct);
            if (!res.IsSuccessStatusCode) return null;
            using var json = JsonDocument.Parse(await res.Content.ReadAsStreamAsync(ct));
            var root = json.RootElement;
            if (!root.TryGetProperty("id", out var id) || id.ValueKind != JsonValueKind.String) return null;
            var email = root.TryGetProperty("email", out var e) && e.ValueKind == JsonValueKind.String
                ? e.GetString() ?? "" : "";
            var role = root.TryGetProperty("app_metadata", out var metadata) &&
                       metadata.ValueKind == JsonValueKind.Object &&
                       metadata.TryGetProperty("role", out var assigned) &&
                       assigned.ValueKind == JsonValueKind.String &&
                       assigned.GetString() == "admin" ? "admin" : "client";
            return new UserProfile(email, role);
        }
        catch (HttpRequestException) { return null; }
        catch (JsonException) { return null; }
        catch (TaskCanceledException) when (!ct.IsCancellationRequested) { return null; }
    }
}
