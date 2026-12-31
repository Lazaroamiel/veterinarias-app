using System.Security.Claims;
using Microsoft.AspNetCore.Authentication;
using Veterinarias.Api.Auth;
using Veterinarias.Api.Clinics;
using Veterinarias.Api.Branding;
using Veterinarias.Api.Accounts;
using Veterinarias.Api.Platform;
using Veterinarias.Api.Pets;
using Veterinarias.Api.Clinical;
using Veterinarias.Api.Appointments;
using Veterinarias.Api.Meet;

var builder = WebApplication.CreateBuilder(args);
var origins = builder.Configuration.GetSection("Cors:Origins").Get<string[]>() ?? [];
builder.Services.AddCors(options => options.AddDefaultPolicy(policy =>
    policy.WithOrigins(origins).AllowAnyHeader().AllowAnyMethod()));
builder.Services.AddHttpClient("supabase", client => client.Timeout = TimeSpan.FromSeconds(10))
    .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
builder.Services.AddScoped<ClinicGateway>();
builder.Services.AddScoped<BrandingGateway>();
builder.Services.AddScoped<AccountGateway>();
// Calendar URLs include internal event identifiers; only the gateway emits sanitized diagnostics.
builder.Logging.AddFilter("System.Net.Http.HttpClient.google-meet", LogLevel.None);
builder.Services.AddHttpClient("google-meet", client => client.Timeout = TimeSpan.FromSeconds(8))
    .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
builder.Services.AddScoped<MeetGateway>();
builder.Services.AddAuthentication("Supabase")
    .AddScheme<AuthenticationSchemeOptions, SupabaseAuthenticationHandler>("Supabase", _ => {});
builder.Services.AddAuthorizationBuilder()
    .AddPolicy(Roles.Client, p => p.RequireRole(Roles.Client))
    .AddPolicy(Roles.Admin, p => p.RequireRole(Roles.Admin))
    .AddPolicy(Roles.SuperAdmin, p => p.RequireRole(Roles.SuperAdmin));

var app = builder.Build();
app.UseDefaultFiles();
app.UseStaticFiles();
app.UseCors();
app.Use(async (context, next) =>
{
    if (context.Request.Path.StartsWithSegments("/api"))
    {
        context.Response.Headers.CacheControl = "no-store";
        context.Response.Headers.Pragma = "no-cache";
    }
    await next();
});
app.UseAuthentication();
app.UseAuthorization();

app.MapGet("/health", () => Results.Ok(new { status = "ok" }));
app.MapGet("/api/config", (IConfiguration config, IWebHostEnvironment env) =>
{
    var settings = PublicAuthSettings.From(config, env.IsDevelopment());
    return settings is null
        ? Results.Problem("Autenticación sin configurar.", statusCode: 503)
        : Results.Ok(settings);
});
app.MapGet("/api/me", (ClaimsPrincipal user) => Results.Ok(new
{
    id = user.FindFirstValue(ClaimTypes.NameIdentifier),
    email = user.FindFirstValue(ClaimTypes.Email),
    role = user.FindFirstValue(ClaimTypes.Role),
})).RequireAuthorization();
app.MapGet("/api/admin/access", () => Results.Ok(new { allowed = true })).RequireAuthorization(Roles.Admin);
app.MapGet("/api/client/access", () => Results.Ok(new { allowed = true })).RequireAuthorization(Roles.Client);
app.MapGet("/api/superadmin/access", () => Results.Ok(new { allowed = true })).RequireAuthorization(Roles.SuperAdmin);
app.MapClinicEndpoints();
app.MapBrandingEndpoints();
app.MapAccountEndpoints();
app.MapPlatformEndpoints();
app.MapPetEndpoints();
app.MapClinicalEndpoints();
app.MapAppointmentEndpoints();
app.MapMeetEndpoints();
app.Run();
