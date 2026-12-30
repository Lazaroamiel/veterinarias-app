using Veterinarias.Api.Accounts;
using Veterinarias.Api.Auth;
using Veterinarias.Api.Branding;
using Veterinarias.Api.Clinics;

namespace Veterinarias.Api.Platform;

public static class PlatformEndpoints
{
    public static void MapPlatformEndpoints(this WebApplication app)
    {
        var group = app.MapGroup("/api/platform/clinics").RequireAuthorization(Roles.SuperAdmin);
        group.MapGet("", (HttpContext ctx, AccountGateway gateway, string? status, string? q, int? limit, int? offset) =>
        {
            var s = status ?? "all";
            var search = q?.Trim();
            if (s is not ("all" or "active" or "inactive") || search?.Length > 200 ||
                (limit ?? 25) is < 1 or > 100 || (offset ?? 0) < 0)
                return Task.FromResult<IResult>(Results.Problem("Filtros inválidos.", statusCode: 400));
            return gateway.Call(ctx, "m04_platform_overview", new
            {
                p_clinic_id = (Guid?)null, p_status = s, p_query = search,
                p_limit = limit ?? 25, p_offset = offset ?? 0
            }, "object");
        });
        group.MapGet("/{clinicId:guid}", (Guid clinicId, HttpContext ctx, AccountGateway gateway) =>
            gateway.Call(ctx, "m04_platform_overview", new { p_clinic_id = clinicId }, "object"));
        group.MapPost("", (ProvisionClinicInput input, HttpContext ctx, AccountGateway gateway) =>
        {
            var errors = input.Validate();
            if (errors.Count > 0) return Task.FromResult<IResult>(Results.ValidationProblem(errors));
            var c = input.Clinic!;
            var b = input.Branding;
            return gateway.Call(ctx, "m04_provision_clinic", new
            {
                p_request_id = input.RequestId,
                p_clinic = new
                {
                    name = c.Name?.Trim(), address = c.Address?.Trim(), phone = c.Phone?.Trim(),
                    email = c.Email?.Trim(), depositAmount = c.DepositAmount, reviewMinutes = c.ReviewMinutes,
                    paymentMinutes = c.PaymentMinutes
                },
                p_owner_email = input.OwnerEmail!.Trim().ToLowerInvariant(),
                p_hostname = DomainInput.Normalize(input.Hostname),
                p_branding = b is null ? null : new
                {
                    displayName = b.DisplayName?.Trim(), logoUrl = b.LogoUrl?.Trim(),
                    faviconUrl = b.FaviconUrl?.Trim(), primaryColor = b.PrimaryColor?.Trim(),
                    secondaryColor = b.SecondaryColor?.Trim()
                }
            }, "created");
        });
        group.MapPut("/{clinicId:guid}/status", (Guid clinicId, ClinicStatusInput input, HttpContext ctx, AccountGateway gateway) =>
        {
            var reason = input.Reason?.Trim();
            if (input.IsActive is null || string.IsNullOrEmpty(reason) || reason.Length > 500)
                return Task.FromResult<IResult>(Results.Problem("Indicá el estado y un motivo (máximo 500 caracteres).", statusCode: 400));
            return gateway.Call(ctx, "m04_set_clinic_status", new
            {
                p_clinic_id = clinicId, p_is_active = input.IsActive, p_reason = reason
            }, "object");
        });
    }
}

public sealed record ClinicStatusInput(bool? IsActive, string? Reason);

public sealed record ProvisionClinicInput(Guid? RequestId, ClinicInput? Clinic, string? OwnerEmail,
    string? Hostname = null, BrandingInput? Branding = null)
{
    public Dictionary<string, string[]> Validate()
    {
        var errors = new Dictionary<string, string[]>();
        if (RequestId is null || RequestId == Guid.Empty) errors["requestId"] = ["Identificador de solicitud requerido."];
        if (Clinic is null) errors["clinic"] = ["Datos de veterinaria requeridos."];
        else foreach (var error in Clinic.Validate()) errors["clinic." + error.Key] = error.Value;
        var ownerErrors = new InvitationInput(OwnerEmail, "owner").Validate();
        if (ownerErrors.TryGetValue("email", out var emailErrors)) errors["ownerEmail"] = emailErrors;
        if (!string.IsNullOrWhiteSpace(Hostname) && DomainInput.Normalize(Hostname) is null)
            errors["hostname"] = ["Dominio inválido."];
        if (Branding is not null)
            foreach (var error in Branding.Validate()) errors["branding." + error.Key] = error.Value;
        return errors;
    }
}
