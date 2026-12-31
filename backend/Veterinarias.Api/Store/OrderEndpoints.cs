using Veterinarias.Api.Accounts;
using Veterinarias.Api.Branding;

namespace Veterinarias.Api.Store;

public static class OrderEndpoints
{
    public static void MapOrderEndpoints(this WebApplication app)
    {
        var orders = app.MapGroup("/api/clinics/{clinicId:guid}/store/orders").RequireAuthorization();
        orders.MapGet("", (Guid clinicId, HttpContext ctx, AccountGateway gateway, string? status, int? limit, int? offset) =>
            (limit ?? 20) is < 1 or > 50 || (offset ?? 0) is < 0 or > 100000 ||
            (status is not null && status is not ("pending" or "ready" or "completed" or "cancelled"))
                ? Task.FromResult<IResult>(Results.Problem("Filtro inválido.", statusCode: 400))
                : Call(gateway, ctx, clinicId, "list", status: status, limit: limit, offset: offset));
        orders.MapPost("", (Guid clinicId, HttpContext ctx, AccountGateway gateway, OrderInput input) =>
        {
            var errors = input.Validate();
            return errors.Count > 0 ? Task.FromResult<IResult>(Results.ValidationProblem(errors)) :
                Call(gateway, ctx, clinicId, "create", input);
        });
        orders.MapPost("/{orderId:guid}/status", (Guid clinicId, Guid orderId, HttpContext ctx, AccountGateway gateway, OrderStatusInput input) =>
            input.Status is not ("ready" or "completed" or "cancelled")
                ? Task.FromResult<IResult>(Results.Problem("Estado inválido.", statusCode: 400))
                : Call(gateway, ctx, clinicId, "transition", orderId: orderId, status: input.Status));
    }

    private static Task<IResult> Call(AccountGateway gateway, HttpContext ctx, Guid clinicId, string action,
        OrderInput? input = null, Guid? orderId = null, string? status = null, int? limit = null, int? offset = null)
        => gateway.Call(ctx, "m13_orders", new {
            p_hostname = TenantHost.From(ctx), p_clinic_id = clinicId, p_action = action,
            p_request_id = input?.RequestId,
            p_items = input?.Items?.Select(i => new { productId = i!.ProductId, quantity = i.Quantity, priceCents = i.PriceCents }),
            p_order_id = orderId, p_status = status, p_limit = limit ?? 20, p_offset = offset ?? 0
        }, action == "create" ? "created" : "object");
}

public sealed record OrderLineInput(Guid ProductId, int Quantity, long PriceCents);
public sealed record OrderInput(Guid RequestId, OrderLineInput?[]? Items)
{
    public Dictionary<string, string[]> Validate()
    {
        var errors = new Dictionary<string, string[]>();
        if (RequestId == Guid.Empty) errors["requestId"] = ["Identificador de pedido inválido."];
        if (Items is null || Items.Length is < 1 or > 20 ||
            Items.Any(i => i is null || i.ProductId == Guid.Empty || i.Quantity is < 1 or > 99 || i.PriceCents is < 1 or > 1000000000) ||
            Items.Select(i => i!.ProductId).Distinct().Count() != Items.Length)
            errors["items"] = ["El carrito debe tener entre 1 y 20 productos distintos, con cantidades y precios válidos."];
        return errors;
    }
}
public sealed record OrderStatusInput(string? Status);
