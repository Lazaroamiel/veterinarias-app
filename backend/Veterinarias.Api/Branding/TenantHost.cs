using System.Text.Json;

namespace Veterinarias.Api.Branding;

public static class TenantHost
{
    // The platform host is reserved for staff and platform administration.
    // Do not trust X-Forwarded-Host, the body, or query parameters.
    public static string? From(HttpContext ctx)
    {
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
