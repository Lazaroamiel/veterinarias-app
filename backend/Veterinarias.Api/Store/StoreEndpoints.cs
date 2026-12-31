using Veterinarias.Api.Accounts;
using Veterinarias.Api.Branding;

namespace Veterinarias.Api.Store;

public static class StoreEndpoints
{
    public static void MapStoreEndpoints(this WebApplication app)
    {
        var products = app.MapGroup("/api/clinics/{clinicId:guid}/store/products").RequireAuthorization();
        products.MapGet("", (Guid clinicId, HttpContext ctx, AccountGateway gateway, string? q, int? limit, int? offset) =>
            (q?.Trim().Length ?? 0) > 100 || (limit ?? 20) is < 1 or > 100 || (offset ?? 0) is < 0 or > 100000
                ? Task.FromResult<IResult>(Results.Problem("Filtro o paginación inválidos.", statusCode: 400))
                : Call(gateway, ctx, clinicId, "list", q: q, limit: limit, offset: offset));
        products.MapPost("", (Guid clinicId, HttpContext ctx, AccountGateway gateway, ProductInput input) =>
            Write(gateway, ctx, clinicId, "create", input));
        products.MapPut("/{productId:guid}", (Guid clinicId, Guid productId, HttpContext ctx, AccountGateway gateway, ProductInput input) =>
            Write(gateway, ctx, clinicId, "update", input, productId));
    }

    private static Task<IResult> Write(AccountGateway gateway, HttpContext ctx, Guid clinicId, string action, ProductInput input, Guid? productId = null)
    {
        var errors = input.Validate(action == "update");
        return errors.Count > 0 ? Task.FromResult<IResult>(Results.ValidationProblem(errors))
            : Call(gateway, ctx, clinicId, action, productId, input);
    }
    private static Task<IResult> Call(AccountGateway gateway, HttpContext ctx, Guid clinicId, string action,
        Guid? productId = null, ProductInput? input = null, string? q = null, int? limit = null, int? offset = null)
        => gateway.Call(ctx, "m12_store", new {
            p_hostname = TenantHost.From(ctx), p_clinic_id = clinicId, p_action = action, p_product_id = productId,
            p_name = input?.Name?.Trim(), p_category = input?.Category?.Trim(), p_description = input?.Description?.Trim(),
            p_price_cents = input?.PriceCents, p_stock = input?.Stock, p_published = input?.Published, p_revision = input?.Revision,
            p_query = q?.Trim() ?? "", p_limit = limit ?? 20, p_offset = offset ?? 0
        }, action == "create" ? "created" : "object");
}

public sealed record ProductInput(string? Name, string? Category, string? Description, long? PriceCents, int? Stock, bool? Published, long? Revision)
{
    public Dictionary<string, string[]> Validate(bool updating)
    {
        var errors = new Dictionary<string, string[]>();
        if (string.IsNullOrWhiteSpace(Name) || Name.Trim().Length > 120) errors["name"] = ["Ingresá un nombre de hasta 120 caracteres."];
        if (string.IsNullOrWhiteSpace(Category) || Category.Trim().Length > 80) errors["category"] = ["Ingresá una categoría de hasta 80 caracteres."];
        if (Description?.Trim().Length > 1000) errors["description"] = ["La descripción admite hasta 1000 caracteres."];
        if (PriceCents is null or < 1 or > 1000000000) errors["priceCents"] = ["Ingresá un precio válido en pesos argentinos."];
        if (Stock is null or < 0 or > 1000000) errors["stock"] = ["Ingresá una cantidad de stock válida."];
        if (Published is null) errors["published"] = ["Indicá si el producto está publicado."];
        if (updating ? Revision is null or < 1 : Revision is not null) errors["revision"] = ["Actualizá el catálogo antes de guardar."];
        return errors;
    }
}
