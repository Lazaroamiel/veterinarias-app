using Veterinarias.Api.Accounts;

namespace Veterinarias.Api.Pets;

public static class PetEndpoints
{
    public static void MapPetEndpoints(this WebApplication app)
    {
        var pets = app.MapGroup("/api/pets").RequireAuthorization();
        pets.MapGet("", (HttpContext ctx, AccountGateway gateway, int? limit, int? offset) =>
            ValidPage(limit, offset) ? Call(gateway, ctx, "list", limit: limit, offset: offset) : BadPage());
        pets.MapGet("/{petId:guid}", (Guid petId, HttpContext ctx, AccountGateway gateway) =>
            Call(gateway, ctx, "get", petId));
        pets.MapPost("", (PetInput input, HttpContext ctx, AccountGateway gateway) =>
            Write(gateway, ctx, "create", input));
        pets.MapPut("/{petId:guid}", (Guid petId, PetInput input, HttpContext ctx, AccountGateway gateway) =>
            Write(gateway, ctx, "update", input, petId));
        pets.MapDelete("/{petId:guid}", (Guid petId, HttpContext ctx, AccountGateway gateway) =>
            Call(gateway, ctx, "archive", petId));
        pets.MapPut("/{petId:guid}/clinics/{clinicId:guid}", (Guid petId, Guid clinicId, HttpContext ctx, AccountGateway gateway) =>
            Call(gateway, ctx, "link", petId, clinicId: clinicId));
        pets.MapDelete("/{petId:guid}/clinics/{clinicId:guid}", (Guid petId, Guid clinicId, HttpContext ctx, AccountGateway gateway) =>
            Call(gateway, ctx, "unlink", petId, clinicId: clinicId));
        var patients = app.MapGroup("/api/clinics/{clinicId:guid}/patients").RequireAuthorization();
        patients.MapGet("", (Guid clinicId, HttpContext ctx, AccountGateway gateway, string? q, int? limit, int? offset) =>
            !ValidPage(limit, offset) || q?.Trim().Length > 100 ? BadPage() :
            gateway.Call(ctx, "m05_patients", new { p_clinic_id = clinicId, p_pet_id = (Guid?)null, p_query = q?.Trim() ?? "", p_limit = limit ?? 50, p_offset = offset ?? 0 }, "object"));
        patients.MapGet("/{petId:guid}", (Guid clinicId, Guid petId, HttpContext ctx, AccountGateway gateway) =>
            gateway.Call(ctx, "m05_patients", new { p_clinic_id = clinicId, p_pet_id = petId, p_query = "", p_limit = 1, p_offset = 0 }, "object"));
    }

    private static bool ValidPage(int? limit, int? offset) => (limit ?? 50) is >= 1 and <= 100 && (offset ?? 0) is >= 0 and <= 100000;
    private static Task<IResult> BadPage() => Task.FromResult<IResult>(Results.Problem("Filtro o paginación inválidos.", statusCode: 400));
    private static Task<IResult> Write(AccountGateway gateway, HttpContext ctx, string action, PetInput input, Guid? id = null)
    {
        var errors = input.Validate();
        return errors.Count > 0 ? Task.FromResult<IResult>(Results.ValidationProblem(errors)) : Call(gateway, ctx, action, id, input);
    }
    private static Task<IResult> Call(AccountGateway gateway, HttpContext ctx, string action, Guid? id = null,
        PetInput? input = null, Guid? clinicId = null, int? limit = null, int? offset = null) =>
        gateway.Call(ctx, "m05_pets", new {
            p_action = action, p_pet_id = id, p_name = input?.Name?.Trim(), p_species = input?.Species?.Trim(),
            p_breed = string.IsNullOrWhiteSpace(input?.Breed) ? null : input.Breed.Trim(),
            p_age = input?.Age, p_age_unit = input?.AgeUnit, p_conditions = input?.PreexistingConditions,
            p_clinic_id = clinicId, p_limit = limit ?? 50, p_offset = offset ?? 0
        }, action == "create" ? "created" : action == "archive" ? "noContent" : "object");
}

public sealed record PetInput(string? Name, string? Species, string? Breed, int? Age, string? AgeUnit, bool? PreexistingConditions)
{
    public Dictionary<string, string[]> Validate()
    {
        var errors = new Dictionary<string, string[]>();
        if (string.IsNullOrWhiteSpace(Name) || Name.Trim().Length > 100) errors["name"] = ["Ingresá un nombre de hasta 100 caracteres."];
        if (string.IsNullOrWhiteSpace(Species) || Species.Trim().Length > 80) errors["species"] = ["Ingresá una especie de hasta 80 caracteres."];
        if (Breed?.Trim().Length > 100) errors["breed"] = ["Raza: máximo 100 caracteres."];
        if (AgeUnit is not ("months" or "years")) errors["ageUnit"] = ["Seleccioná meses o años."];
        if (Age is null or < 0 or > 1200 || (AgeUnit == "years" && Age > 100)) errors["age"] = ["Ingresá una edad válida."];
        if (PreexistingConditions is null) errors["preexistingConditions"] = ["Indicá si tiene enfermedades preexistentes."];
        return errors;
    }
}
