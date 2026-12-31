using Veterinarias.Api.Accounts;
using Veterinarias.Api.Branding;

namespace Veterinarias.Api.Clinical;

public static class ClinicalEndpoints
{
    public static void MapClinicalEndpoints(this WebApplication app)
    {
        var family = app.MapGroup("/api/pets/{petId:guid}/history").RequireAuthorization();
        family.MapGet("", (Guid petId, HttpContext ctx, AccountGateway gateway, int? limit, int? offset) =>
            History(ctx, gateway, petId, null, limit, offset));
        var clinic = app.MapGroup("/api/clinics/{clinicId:guid}/patients/{petId:guid}/history").RequireAuthorization();
        clinic.MapGet("", (Guid clinicId, Guid petId, HttpContext ctx, AccountGateway gateway, int? limit, int? offset) =>
            History(ctx, gateway, petId, clinicId, limit, offset));
        clinic.MapPost("", (Guid clinicId, Guid petId, ClinicalInput input, HttpContext ctx, AccountGateway gateway) =>
        {
            var errors = input.Validate();
            if (errors.Count > 0) return Task.FromResult<IResult>(Results.ValidationProblem(errors));
            return gateway.Call(ctx, "m06_record", new {
                p_clinic_id = clinicId, p_pet_id = petId, p_kind = input.Kind, p_occurred_on = input.OccurredOn,
                p_title = input.Title?.Trim(), p_family_summary = input.FamilySummary?.Trim(),
                p_internal_note = string.IsNullOrWhiteSpace(input.InternalNote) ? null : input.InternalNote.Trim(),
                p_follow_up_on = input.FollowUpOn
            }, "created");
        });
    }
    private static Task<IResult> History(HttpContext ctx, AccountGateway gateway, Guid petId, Guid? clinicId, int? limit, int? offset) =>
        (limit ?? 20) is < 1 or > 100 || (offset ?? 0) is < 0 or > 100000
        ? Task.FromResult<IResult>(Results.Problem("Paginación inválida.", statusCode: 400))
        : clinicId is null
            ? gateway.Call(ctx, "m09_family_history", new { p_hostname = TenantHost.From(ctx), p_pet_id = petId, p_limit = limit ?? 20, p_offset = offset ?? 0 }, "object")
            : gateway.Call(ctx, "m09_staff_history", new { p_pet_id = petId, p_clinic_id = clinicId, p_limit = limit ?? 20, p_offset = offset ?? 0 }, "object");
}

public sealed record ClinicalInput(string? Kind, DateOnly? OccurredOn, string? Title, string? FamilySummary, string? InternalNote, DateOnly? FollowUpOn)
{
    public Dictionary<string, string[]> Validate()
    {
        var errors = new Dictionary<string, string[]>();
        if (Kind is not ("consultation" or "vaccination" or "treatment" or "correction")) errors["kind"] = ["Seleccioná un tipo de registro."];
        if (OccurredOn is null || OccurredOn < new DateOnly(1900,1,1) || OccurredOn > DateOnly.FromDateTime(DateTime.UtcNow)) errors["occurredOn"] = ["Ingresá una fecha válida, no futura."];
        if (string.IsNullOrWhiteSpace(Title) || Title.Trim().Length > 120) errors["title"] = ["Ingresá un título de hasta 120 caracteres."];
        if (string.IsNullOrWhiteSpace(FamilySummary) || FamilySummary.Trim().Length > 4000) errors["familySummary"] = ["Ingresá un resumen para la familia, de hasta 4000 caracteres."];
        if (InternalNote?.Trim().Length > 8000) errors["internalNote"] = ["Nota interna: máximo 8000 caracteres."];
        if (FollowUpOn is not null && (FollowUpOn < OccurredOn || FollowUpOn > new DateOnly(2100,12,31))) errors["followUpOn"] = ["Ingresá una próxima fecha válida, posterior o igual a la atención."];
        return errors;
    }
}
