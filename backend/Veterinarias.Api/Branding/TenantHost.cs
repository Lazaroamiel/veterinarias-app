using System.Text.Json;
using System.Text.RegularExpressions;

namespace Veterinarias.Api.Branding;

public static class TenantHost
{
    private static readonly object ScopeKey = new();
    public static string? Slug(HttpContext ctx) => ctx.Items.TryGetValue(ScopeKey, out var value) ? value as string : null;
    // Rewrite before ASP.NET routing/static files, never from query, header or request body.
    public static async Task Route(HttpContext ctx, Func<Task> next)
    {
        if (!ctx.Request.Path.StartsWithSegments("/v", out var remaining))
        {
            await next(); return;
        }
        if (From(ctx) is not null)
        {
            ctx.Response.StatusCode = 404; return;
        }
        var tail = remaining.Value ?? "";
        if (!tail.StartsWith('/'))
        {
            ctx.Response.StatusCode = 404; return;
        }
        var split = tail.IndexOf('/', 1);
        var slug = split < 0 ? tail[1..] : tail[1..split];
        var suffix = split < 0 ? "" : tail[split..];
        if (slug.Length is < 1 or > 64 || !Regex.IsMatch(slug, @"\A[a-z0-9]+(-[a-z0-9]+)*\z", RegexOptions.CultureInvariant))
        {
            ctx.Response.StatusCode = 404; return;
        }
        ctx.Items[ScopeKey] = slug;
        if (suffix is "" or "/")
            ctx.Request.Path = "/index.html";
        else if (suffix.StartsWith("/api/", StringComparison.Ordinal))
            ctx.Request.Path = suffix;
        else
        {
            ctx.Response.StatusCode = 404; return;
        }
        await next();
    }

    // The platform host is reserved for staff and platform administration.
    // Do not trust X-Forwarded-Host, the body, or query parameters.
    public static string? From(HttpContext ctx)
    {
        if (Slug(ctx) is { } slug) return "portal:" + slug;
        var host = ctx.Request.Host.Host.TrimEnd('.').ToLowerInvariant();
        return host is "veterinarias-app.onrender.com" or "localhost" or "127.0.0.1" or "::1" or "[::1]" ? null : host;
    }

    public static async Task Enforce(HttpContext ctx, Func<Task> next)
    {
        if (From(ctx) is null || !ctx.Request.Path.StartsWithSegments("/api"))
        {
            await next(); return;
        }
        // The public branding endpoint and auth remain available. Scoped
        // account/family operations independently resolve and verify the host in SQL.
        if (ctx.Request.Path.StartsWithSegments("/api/platform") ||
            ctx.Request.Path.StartsWithSegments("/api/superadmin") ||
            ctx.Request.Path.StartsWithSegments("/api/admin"))
        {
            ctx.Response.StatusCode = 403; return;
        }
        if (ctx.Request.Path.StartsWithSegments("/api/clinics", out var remaining))
        {
            var segments = remaining.Value?.Split('/', StringSplitOptions.RemoveEmptyEntries) ?? [];
            if (segments.Length == 0 || !Guid.TryParse(segments[0], out var expected))
            {
                ctx.Response.StatusCode = 403; return;
            }
            var result = await ctx.RequestServices.GetRequiredService<BrandingGateway>().Resolve(ctx);
            if (result is IStatusCodeHttpResult status && status.StatusCode != 200)
            {
                ctx.Response.StatusCode = status.StatusCode ?? 503; return;
            }
            if (result is not IValueHttpResult value || value.Value is not JsonElement json ||
                !json.TryGetProperty("clinicId", out var clinic) || !clinic.TryGetGuid(out var actual) || actual != expected)
            {
                ctx.Response.StatusCode = 403; return;
            }
        }
        await next();
    }
}
