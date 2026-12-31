using Veterinarias.Api.Accounts;
using Veterinarias.Api.Branding;
using Veterinarias.Api.Meet;

namespace Veterinarias.Api.Appointments;

public static class AppointmentEndpoints
{
    public static void MapAppointmentEndpoints(this WebApplication app)
    {
        var schedule = app.MapGroup("/api/clinics/{clinicId:guid}/schedule").RequireAuthorization();
        schedule.MapGet("/providers", (Guid clinicId, HttpContext ctx, AccountGateway gateway) =>
            gateway.Call(ctx, "m07_providers", new { p_clinic_id = clinicId }, "array"));
        schedule.MapGet("/slots", (Guid clinicId, DateTimeOffset? from, DateTimeOffset? to, Guid? providerId, HttpContext ctx, AccountGateway gateway) =>
            ValidRange(from, to, TimeSpan.FromHours(26)) ?
                gateway.Call(ctx, "m07_slots", new { p_clinic_id = clinicId, p_from = from, p_to = to, p_provider_id = providerId }, "array") : Bad("Rango de fecha inválido."));
        schedule.MapPost("/slots", (Guid clinicId, SlotInput input, HttpContext ctx, AccountGateway gateway) =>
        {
            if (input.ProviderId is null || input.StartsAt is null || input.StartsAt <= DateTimeOffset.UtcNow || input.StartsAt > DateTimeOffset.UtcNow.AddDays(365) ||
                input.Minutes is null or < 15 or > 180 || input.Count is null or < 1 or > 16 ||
                input.Minutes * input.Count > 720 || input.StartsAt.Value.AddMinutes(input.Minutes.Value * input.Count.Value) > DateTimeOffset.UtcNow.AddDays(365) ||
                input.Modality is not ("in-person" or "virtual")) return Bad("Revisá el profesional, la fecha, duración y cantidad de horarios.");
            return gateway.Call(ctx, "m07_publish", new { p_clinic_id = clinicId, p_provider_id = input.ProviderId,
                p_starts_at = input.StartsAt, p_minutes = input.Minutes, p_count = input.Count, p_modality = input.Modality }, "created");
        });
        schedule.MapDelete("/slots/{slotId:guid}", (Guid clinicId, Guid slotId, HttpContext ctx, AccountGateway gateway) =>
            gateway.Call(ctx, "m07_withdraw", new { p_clinic_id = clinicId, p_slot_id = slotId }, "noContent"));
        schedule.MapPost("/slots/{slotId:guid}/reserve", (Guid clinicId, Guid slotId, ReservationInput input, HttpContext ctx, AccountGateway gateway) =>
            input.PetId is null ? Bad("Elegí una mascota vinculada.") :
            gateway.Call(ctx, "m07_reserve", new { p_clinic_id = clinicId, p_slot_id = slotId, p_pet_id = input.PetId }, "created"));
        app.MapPost("/api/clinics/{clinicId:guid}/appointments/{appointmentId:guid}/{action}", async (Guid clinicId, Guid appointmentId, string action, HttpContext ctx, AccountGateway gateway, MeetGateway meet) =>
        {
            if (action is not ("confirm" or "cancel" or "complete" or "no-show")) return await Bad("Acción inválida.");
            var changed = await gateway.Call(ctx, "m07_transition", new { p_clinic_id = clinicId, p_appointment_id = appointmentId, p_action = action }, "object");
            return action == "confirm" ? await meet.AfterConfirm(ctx, clinicId, appointmentId, changed) : changed;
        }).RequireAuthorization();
        app.MapGet("/api/appointments", (DateTimeOffset? from, DateTimeOffset? to, HttpContext ctx, AccountGateway gateway) =>
            ValidRange(from, to, TimeSpan.FromDays(32)) ?
            gateway.Call(ctx, "m09_my_appointments", new { p_hostname = TenantHost.From(ctx), p_from = from, p_to = to }, "array") : Bad("Rango de fecha inválido.")).RequireAuthorization();
    }

    private static bool ValidRange(DateTimeOffset? from, DateTimeOffset? to, TimeSpan max) =>
        from is not null && to is not null && to > from && to.Value - from.Value <= max;
    private static Task<IResult> Bad(string message) => Task.FromResult<IResult>(Results.Problem(message, statusCode: 400));
}
public sealed record SlotInput(Guid? ProviderId, DateTimeOffset? StartsAt, int? Minutes, int? Count, string? Modality);
public sealed record ReservationInput(Guid? PetId);
