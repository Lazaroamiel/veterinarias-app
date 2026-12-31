using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.RegularExpressions;
using Veterinarias.Api.Auth;
using Veterinarias.Api.Branding;

namespace Veterinarias.Api.Accounts;

public static class AccountEndpoints
{
    public static void MapAccountEndpoints(this WebApplication app)
    {
        var account = app.MapGroup("/api/account").RequireAuthorization();
        account.MapGet("/context", (HttpContext ctx, AccountGateway gateway) =>
            gateway.Call(ctx, "m09_account_context", new { p_hostname = TenantHost.From(ctx) }, "object"));
        account.MapGet("/client-profile", (HttpContext ctx, AccountGateway gateway) =>
            gateway.Call(ctx, "m09_client_profile", new { p_hostname = TenantHost.From(ctx), p_action = "get" }, "object"));
        account.MapPut("/client-profile", (ClientProfileInput input, HttpContext ctx, AccountGateway gateway) =>
            string.IsNullOrWhiteSpace(input.FullName) || input.FullName.Trim().Length > 100 || input.Phone?.Trim().Length > 40
                ? Task.FromResult<IResult>(Results.Problem("Revisá el nombre y teléfono.", statusCode: 400))
                : gateway.Call(ctx, "m09_client_profile", new { p_hostname = TenantHost.From(ctx), p_action = "save", p_full_name = input.FullName.Trim(), p_phone = input.Phone?.Trim() }, "object"));
        account.MapPost("/join-clinic", (HttpContext ctx, AccountGateway gateway) =>
        {
            var host = TenantHost.From(ctx);
            if (TenantHost.Slug(ctx) is null) host = DomainInput.Normalize(ctx.Request.Host.Host.TrimEnd('.'));
            return host is null ? Task.FromResult<IResult>(Results.NotFound()) :
                gateway.Call(ctx, "m03_join_clinic", new { p_hostname = host }, "object");
        });
        account.MapPost("/invitations/{invitationId:guid}/accept", (Guid invitationId, HttpContext ctx, AccountGateway gateway) =>
            gateway.Call(ctx, "m09_accept_invitation", new { p_hostname = TenantHost.From(ctx), p_invitation_id = invitationId }, "object"));

        // Scope and permission come from the database, not a global 'admin' JWT claim.
        var clinic = app.MapGroup("/api/clinics/{clinicId:guid}").RequireAuthorization();
        clinic.MapGet("/invitations", (Guid clinicId, HttpContext ctx, AccountGateway gateway) =>
            gateway.Invite(ctx, "list", clinicId));
        clinic.MapPost("/invitations", (Guid clinicId, InvitationInput input, HttpContext ctx, AccountGateway gateway) =>
        {
            var errors = input.Validate();
            return errors.Count > 0 ? Task.FromResult<IResult>(Results.ValidationProblem(errors)) :
                gateway.Invite(ctx, "create", clinicId, input);
        });
        clinic.MapDelete("/invitations/{invitationId:guid}", (Guid clinicId, Guid invitationId, HttpContext ctx, AccountGateway gateway) =>
            gateway.Invite(ctx, "cancel", clinicId, invitationId: invitationId));
        clinic.MapGet("/team", (Guid clinicId, HttpContext ctx, AccountGateway gateway) =>
            gateway.Team(ctx, "list", clinicId));
        clinic.MapDelete("/team/{userId:guid}", (Guid clinicId, Guid userId, HttpContext ctx, AccountGateway gateway) =>
            gateway.Team(ctx, "revoke", clinicId, userId));
    }
}

public sealed record ClientProfileInput(string? FullName, string? Phone);

public sealed record InvitationInput(string? Email, string? Role)
{
    public Dictionary<string, string[]> Validate()
    {
        var errors = new Dictionary<string, string[]>();
        var email = Email?.Trim();
        if (string.IsNullOrEmpty(email) || email.Length > 254 ||
            !Regex.IsMatch(email, @"^[^\s@]+@[^\s@]+\.[^\s@]+$", RegexOptions.CultureInvariant))
            errors["email"] = ["Ingresá un correo válido."];
        if (Role is not ("owner" or "manager" or "veterinarian" or "receptionist"))
            errors["role"] = ["Rol de invitación inválido."];
        return errors;
    }
}

public sealed class AccountGateway(IHttpClientFactory clients, IConfiguration config, IWebHostEnvironment environment)
{
    public Task<IResult> Invite(HttpContext ctx, string action, Guid? clinicId = null, InvitationInput? input = null, Guid? invitationId = null) =>
        Call(ctx, "m03_invites", new
        {
            p_action = action, p_clinic_id = clinicId, p_email = input?.Email?.Trim().ToLowerInvariant(),
            p_role = input?.Role, p_invitation_id = invitationId
        }, action == "list" ? "array" : action == "cancel" ? "noContent" : action == "create" ? "created" : "object");

    public Task<IResult> Team(HttpContext ctx, string action, Guid clinicId, Guid? userId = null) =>
        Call(ctx, "m03_team", new { p_action = action, p_clinic_id = clinicId, p_user_id = userId },
            action == "list" ? "array" : "noContent");

    public async Task<IResult> Call(HttpContext ctx, string rpc, object payload, string shape)
    {
        var settings = PublicAuthSettings.From(config, environment.IsDevelopment());
        if (settings is null) return Results.Problem("Datos sin configurar.", statusCode: 503);
        if (!AuthenticationHeaderValue.TryParse(ctx.Request.Headers.Authorization, out var token) || token is null ||
            !token.Scheme.Equals("Bearer", StringComparison.OrdinalIgnoreCase) || string.IsNullOrWhiteSpace(token.Parameter))
            return Results.Unauthorized();

        using var req = new HttpRequestMessage(HttpMethod.Post, settings.Url + "/rest/v1/rpc/" + rpc);
        req.Headers.Authorization = token;
        req.Headers.Add("apikey", settings.PublishableKey);
        var bytes = JsonSerializer.SerializeToUtf8Bytes(payload);
        req.Content = new ByteArrayContent(bytes);
        req.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json");
        req.Content.Headers.ContentLength = bytes.Length;
        try
        {
            using var response = await clients.CreateClient("supabase").SendAsync(req, ctx.RequestAborted);
            if (!response.IsSuccessStatusCode)
                return response.StatusCode switch
                {
                    HttpStatusCode.Unauthorized => Results.Unauthorized(),
                    HttpStatusCode.Forbidden => Results.StatusCode(403),
                    HttpStatusCode.BadRequest => Results.Problem("Solicitud inválida.", statusCode: 400),
                    HttpStatusCode.Conflict => Results.Problem("La operación entra en conflicto con el estado actual.", statusCode: 409),
                    _ => Results.Problem("Servicio de datos no disponible.", statusCode: 503)
                };
            using var doc = JsonDocument.Parse(await response.Content.ReadAsStreamAsync(ctx.RequestAborted));
            var data = doc.RootElement.Clone();
            if (data.ValueKind == JsonValueKind.Null) return Results.NotFound();
            if (shape == "array") return data.ValueKind == JsonValueKind.Array ? Results.Ok(data) :
                Results.Problem("Respuesta de datos inválida.", statusCode: 503);
            if (data.ValueKind != JsonValueKind.Object) return Results.Problem("Respuesta de datos inválida.", statusCode: 503);
            return shape switch
            {
                "noContent" => Results.NoContent(),
                "created" => Results.Json(data, statusCode: 201),
                _ => Results.Ok(data)
            };
        }
        catch (HttpRequestException) { return Results.Problem("Servicio de datos no disponible.", statusCode: 503); }
        catch (JsonException) { return Results.Problem("Respuesta de datos inválida.", statusCode: 503); }
        catch (TaskCanceledException) when (!ctx.RequestAborted.IsCancellationRequested)
        { return Results.Problem("El servicio de datos no respondió.", statusCode: 503); }
    }
}
