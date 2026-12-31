using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Veterinarias.Api.Auth;

namespace Veterinarias.Api.Branding;

public static class BrandingEndpoints
{
    public static void MapBrandingEndpoints(this WebApplication app)
    {
        // Host determines presentation only, never authorization or data access.
        // Do not accept a caller-supplied clinic ID or X-Forwarded-Host for this lookup.
        app.MapGet("/api/branding", (HttpContext ctx, BrandingGateway gateway) => gateway.Resolve(ctx));
        var group = app.MapGroup("/api/clinics/{clinicId:guid}").RequireAuthorization(Roles.SuperAdmin);
        group.MapGet("/branding", (Guid clinicId, HttpContext ctx, BrandingGateway gateway) =>
            gateway.Manage(ctx, clinicId, "getBranding"));
        group.MapPut("/branding", (Guid clinicId, BrandingInput input, HttpContext ctx, BrandingGateway gateway) =>
        {
            var errors = input.Validate();
            return errors.Count > 0 ? Task.FromResult<IResult>(Results.ValidationProblem(errors)) :
                gateway.Manage(ctx, clinicId, "saveBranding", input: input);
        });
        group.MapGet("/domains", (Guid clinicId, HttpContext ctx, BrandingGateway gateway) =>
            gateway.Manage(ctx, clinicId, "listDomains"));
        group.MapPost("/domains", (Guid clinicId, DomainInput input, HttpContext ctx, BrandingGateway gateway) =>
            Domain(ctx, gateway, clinicId, "registerDomain", input.Hostname));
        group.MapPost("/domains/{hostname}/activate", (Guid clinicId, string hostname, DomainActivation input, HttpContext ctx, BrandingGateway gateway) =>
            input.ConfirmedInRender ? Domain(ctx, gateway, clinicId, "activateDomain", hostname) :
                Task.FromResult<IResult>(Results.Problem("Confirmá primero el dominio y HTTPS en Render.", statusCode: 400)));
        group.MapDelete("/domains/{hostname}", (Guid clinicId, string hostname, HttpContext ctx, BrandingGateway gateway) =>
            Domain(ctx, gateway, clinicId, "disableDomain", hostname));
    }

    private static Task<IResult> Domain(HttpContext ctx, BrandingGateway gateway, Guid clinicId, string action, string? hostname)
    {
        var normalized = DomainInput.Normalize(hostname);
        return normalized is null ? Task.FromResult<IResult>(Results.Problem("Ingresá un dominio válido, sin protocolo, puerto ni ruta.", statusCode: 400)) :
            gateway.Manage(ctx, clinicId, action, normalized);
    }
}

public sealed record DomainInput(string? Hostname)
{
    public static string? Normalize(string? raw)
    {
        var s = raw?.Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(s) || s.Length > 253 || s == "onrender.com" || s.EndsWith(".onrender.com", StringComparison.Ordinal) ||
            s.EndsWith(".localhost", StringComparison.Ordinal)) return null;
        var labels = s.Split('.');
        if (labels.Length < 2 || labels[^1].Length == 0 || labels[^1][0] is < 'a' or > 'z') return null;
        foreach (var label in labels)
        {
            if (label.Length is < 1 or > 63 || !IsAlphaNumeric(label[0]) || !IsAlphaNumeric(label[^1]) ||
                label.Any(c => !IsAlphaNumeric(c) && c != '-')) return null;
        }
        return s;
    }
    private static bool IsAlphaNumeric(char c) => c is >= 'a' and <= 'z' or >= '0' and <= '9';
}
public sealed record DomainActivation(bool ConfirmedInRender);

public sealed record BrandingInput(string? DisplayName = null, string? LogoUrl = null, string? FaviconUrl = null,
    string? PrimaryColor = null, string? SecondaryColor = null)
{
    private static bool ValidColor(string? value) => string.IsNullOrWhiteSpace(value) ||
        Regex.IsMatch(value.Trim(), @"^#[0-9A-Fa-f]{6}$", RegexOptions.CultureInvariant);
    private static bool ValidAssetUrl(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return true;
        var s = value.Trim();
        return s.Length <= 2048 && Regex.IsMatch(s, @"^https://[a-zA-Z0-9.-]+(/[^\s?#]*)?$", RegexOptions.CultureInvariant) &&
            Uri.TryCreate(s, UriKind.Absolute, out var uri) && uri.Scheme == "https" &&
            uri.HostNameType == UriHostNameType.Dns && uri.UserInfo.Length == 0 && uri.Query.Length == 0 && uri.Fragment.Length == 0;
    }
    public Dictionary<string, string[]> Validate()
    {
        var errors = new Dictionary<string, string[]>();
        if (DisplayName?.Trim().Length > 100) errors["displayName"] = ["Máximo 100 caracteres."];
        if (!ValidAssetUrl(LogoUrl)) errors["logoUrl"] = ["Usá una URL HTTPS pública sin credenciales ni parámetros."];
        if (!ValidAssetUrl(FaviconUrl)) errors["faviconUrl"] = ["Usá una URL HTTPS pública sin credenciales ni parámetros."];
        if (!ValidColor(PrimaryColor)) errors["primaryColor"] = ["Usá un color hexadecimal #RRGGBB."];
        if (!ValidColor(SecondaryColor)) errors["secondaryColor"] = ["Usá un color hexadecimal #RRGGBB."];
        return errors;
    }
}

public sealed class BrandingGateway(IHttpClientFactory clients, IConfiguration config, IWebHostEnvironment environment)
{
    public Task<IResult> Resolve(HttpContext ctx)
    {
        if (TenantHost.Slug(ctx) is { } slug)
            return Call(ctx, "m10_portal_branding", new { p_slug = slug }, "resolvePortal", false);
        var hostname = DomainInput.Normalize(ctx.Request.Host.Host.TrimEnd('.'));
        if (hostname is null) return Task.FromResult<IResult>(Results.Ok(new { isWhiteLabel = false }));
        return Call(ctx, "wl_resolve_branding", new { p_hostname = hostname }, "resolve", false);
    }
    public Task<IResult> Manage(HttpContext ctx, Guid clinicId, string action, string? hostname = null, BrandingInput? input = null) =>
        Call(ctx, "wl_manage", new
        {
            p_action = action, p_clinic_id = clinicId, p_hostname = hostname,
            p_display_name = input?.DisplayName?.Trim(), p_logo_url = input?.LogoUrl?.Trim(), p_favicon_url = input?.FaviconUrl?.Trim(),
            p_primary_color = input?.PrimaryColor?.Trim(), p_secondary_color = input?.SecondaryColor?.Trim()
        }, action, true);

    private async Task<IResult> Call(HttpContext ctx, string rpc, object payload, string action, bool authenticated)
    {
        var settings = PublicAuthSettings.From(config, environment.IsDevelopment());
        if (settings is null) return Results.Problem("Datos sin configurar.", statusCode: 503);
        using var req = new HttpRequestMessage(HttpMethod.Post, settings.Url + "/rest/v1/rpc/" + rpc);
        if (authenticated)
        {
            if (!AuthenticationHeaderValue.TryParse(ctx.Request.Headers.Authorization, out var token) || token is null ||
                !token.Scheme.Equals("Bearer", StringComparison.OrdinalIgnoreCase) || string.IsNullOrWhiteSpace(token.Parameter)) return Results.Unauthorized();
            req.Headers.Authorization = token;
        }
        req.Headers.Add("apikey", settings.PublishableKey);
        req.Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json");
        try
        {
            using var res = await clients.CreateClient("supabase").SendAsync(req, ctx.RequestAborted);
            if (!res.IsSuccessStatusCode) return res.StatusCode switch
            {
                HttpStatusCode.Unauthorized => Results.Unauthorized(),
                HttpStatusCode.Forbidden => Results.StatusCode(403),
                HttpStatusCode.BadRequest => Results.Problem("Configuración inválida.", statusCode: 400),
                HttpStatusCode.Conflict => Results.Problem("Dominio ya asignado o transición no permitida.", statusCode: 409),
                _ => Results.Problem("Servicio de datos no disponible.", statusCode: 503)
            };
            using var doc = JsonDocument.Parse(await res.Content.ReadAsStreamAsync(ctx.RequestAborted));
            var result = doc.RootElement.Clone();
            if (result.ValueKind == JsonValueKind.Null)
                return action == "resolve" ? Results.Ok(new { isWhiteLabel = false }) : Results.NotFound();
            if (action == "listDomains") return result.ValueKind == JsonValueKind.Array ? Results.Ok(result) :
                Results.Problem("Respuesta de datos inválida.", statusCode: 503);
            if (result.ValueKind != JsonValueKind.Object) return Results.Problem("Respuesta de datos inválida.", statusCode: 503);
            if (action == "disableDomain") return Results.NoContent();
            return Results.Ok(result);
        }
        catch (HttpRequestException) { return Results.Problem("Servicio de datos no disponible.", statusCode: 503); }
        catch (JsonException) { return Results.Problem("Respuesta de datos inválida.", statusCode: 503); }
        catch (TaskCanceledException) when (!ctx.RequestAborted.IsCancellationRequested)
        { return Results.Problem("El servicio de datos no respondió.", statusCode: 503); }
    }
}
