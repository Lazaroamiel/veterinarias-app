using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Veterinarias.Api.Auth;

namespace Veterinarias.Api.Clinics;

public static class ClinicEndpoints
{
    public static void MapClinicEndpoints(this WebApplication app)
    {
        var group = app.MapGroup("/api/clinics");
        group.MapGet("", (HttpContext ctx, ClinicGateway gateway) => gateway.Call(ctx, "list"))
            .RequireAuthorization(p => p.RequireRole(Roles.Admin, Roles.SuperAdmin));
        group.MapGet("/{id:guid}", (Guid id, HttpContext ctx, ClinicGateway gateway) => gateway.Call(ctx, "get", id))
            .RequireAuthorization(p => p.RequireRole(Roles.Admin, Roles.SuperAdmin));
        group.MapPost("", (ClinicInput input, HttpContext ctx, ClinicGateway gateway) =>
            Mutate(ctx, gateway, "create", null, input)).RequireAuthorization(Roles.SuperAdmin);
        group.MapPut("/{id:guid}", (Guid id, ClinicInput input, HttpContext ctx, ClinicGateway gateway) =>
            Mutate(ctx, gateway, "update", id, input)).RequireAuthorization(Roles.SuperAdmin);
        group.MapDelete("/{id:guid}", (Guid id, HttpContext ctx, ClinicGateway gateway) => gateway.Call(ctx, "archive", id))
            .RequireAuthorization(Roles.SuperAdmin);
    }

    private static Task<IResult> Mutate(HttpContext context, ClinicGateway gateway, string action, Guid? id, ClinicInput input)
    {
        var errors = input.Validate();
        return errors.Count > 0
            ? Task.FromResult<IResult>(Results.ValidationProblem(errors))
            : gateway.Call(context, action, id, input);
    }
}

public sealed record ClinicInput(string? Name, string? Address, string? Phone, string? Email,
    decimal? DepositAmount = null, int? ReviewMinutes = null, int? PaymentMinutes = null)
{
    public Dictionary<string, string[]> Validate()
    {
        var errors = new Dictionary<string, string[]>();
        if (string.IsNullOrWhiteSpace(Name) || Name.Trim().Length > 200) errors["name"] = ["Nombre obligatorio (máximo 200 caracteres)."];
        if (string.IsNullOrWhiteSpace(Address) || Address.Trim().Length > 500) errors["address"] = ["Dirección obligatoria (máximo 500 caracteres)."];
        if (string.IsNullOrWhiteSpace(Phone) && string.IsNullOrWhiteSpace(Email)) errors["contact"] = ["Indicá al menos un teléfono o correo."];
        if (Phone?.Trim().Length > 50) errors["phone"] = ["Teléfono demasiado largo."];
        if (!string.IsNullOrWhiteSpace(Email) && (Email.Trim().Length > 254 ||
            !Regex.IsMatch(Email.Trim(), @"^[^\s@]+@[^\s@]+\.[^\s@]+$", RegexOptions.CultureInvariant)))
            errors["email"] = ["Correo inválido."];
        if (DepositAmount is decimal d && (d < 0 || d > 9999999999.99m || decimal.Round(d, 2) != d))
            errors["depositAmount"] = ["Importe de seña inválido."];
        if (ReviewMinutes is <= 0) errors["reviewMinutes"] = ["El plazo debe ser positivo."];
        if (PaymentMinutes is <= 0) errors["paymentMinutes"] = ["El plazo debe ser positivo."];
        return errors;
    }
}

public sealed class ClinicGateway(IHttpClientFactory clients, IConfiguration config, IWebHostEnvironment environment)
{
    // Use the caller's verified bearer token and the publishable key; a secret
    // key isn't necessary. PostgreSQL independently verifies live membership/role.
    public async Task<IResult> Call(HttpContext ctx, string action, Guid? id = null, ClinicInput? input = null)
    {
        var settings = PublicAuthSettings.From(config, environment.IsDevelopment());
        if (settings is null) return Results.Problem("Datos sin configurar.", statusCode: 503);
        if (!AuthenticationHeaderValue.TryParse(ctx.Request.Headers.Authorization, out var token) || token is null ||
            !token.Scheme.Equals("Bearer", StringComparison.OrdinalIgnoreCase) || string.IsNullOrWhiteSpace(token.Parameter))
            return Results.Unauthorized();

        using var req = new HttpRequestMessage(HttpMethod.Post, settings.Url + "/rest/v1/rpc/m02_clinics");
        req.Headers.Authorization = token;
        req.Headers.Add("apikey", settings.PublishableKey);
        var json = JsonSerializer.Serialize(new
        {
            p_action = action, p_id = id, p_name = input?.Name?.Trim(), p_address = input?.Address?.Trim(),
            p_phone = input?.Phone?.Trim(), p_email = input?.Email?.Trim(),
            p_deposit_amount = input?.DepositAmount, p_review_minutes = input?.ReviewMinutes, p_payment_minutes = input?.PaymentMinutes
        });
        req.Content = new StringContent(json, Encoding.UTF8, "application/json");
        try
        {
            using var response = await clients.CreateClient("supabase").SendAsync(req, ctx.RequestAborted);
            if (!response.IsSuccessStatusCode)
                return response.StatusCode switch
                {
                    HttpStatusCode.Unauthorized => Results.Unauthorized(),
                    HttpStatusCode.Forbidden => Results.StatusCode(403),
                    HttpStatusCode.BadRequest => Results.Problem("Datos de veterinaria inválidos.", statusCode: 400),
                    HttpStatusCode.Conflict => Results.Problem("No se puede archivar una veterinaria con un operador activo.", statusCode: 409),
                    _ => Results.Problem("Servicio de datos no disponible.", statusCode: 503)
                };
            using var document = JsonDocument.Parse(await response.Content.ReadAsStreamAsync(ctx.RequestAborted));
            var data = document.RootElement.Clone();
            if (data.ValueKind == JsonValueKind.Null) return Results.NotFound();
            if (action == "list") return data.ValueKind == JsonValueKind.Array
                ? Results.Ok(data) : Results.Problem("Respuesta de datos inválida.", statusCode: 503);
            if (data.ValueKind != JsonValueKind.Object || !data.TryGetProperty("id", out var key) ||
                key.ValueKind != JsonValueKind.String || !Guid.TryParse(key.GetString(), out var clinicId))
                return Results.Problem("Respuesta de datos inválida.", statusCode: 503);
            return action switch
            {
                "create" => Results.Created($"/api/clinics/{clinicId}", data),
                "archive" => Results.NoContent(),
                _ => Results.Ok(data)
            };
        }
        catch (HttpRequestException) { return Results.Problem("Servicio de datos no disponible.", statusCode: 503); }
        catch (JsonException) { return Results.Problem("Respuesta de datos inválida.", statusCode: 503); }
        catch (TaskCanceledException) when (!ctx.RequestAborted.IsCancellationRequested)
        { return Results.Problem("El servicio de datos no respondió.", statusCode: 503); }
    }
}
