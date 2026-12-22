using System.Net.Http.Headers;
using System.Security.Claims;
using System.Text.Encodings.Web;
using System.Text.Json;
using Microsoft.AspNetCore.Authentication;
using Microsoft.Extensions.Options;
namespace Veterinarias.Api.Auth;

public sealed class SupabaseAuthenticationHandler(
    IOptionsMonitor<AuthenticationSchemeOptions> options,
    ILoggerFactory logger, UrlEncoder encoder,
    IHttpClientFactory clients, IConfiguration config, IWebHostEnvironment environment)
    : AuthenticationHandler<AuthenticationSchemeOptions>(options, logger, encoder)
{
    protected override async Task<AuthenticateResult> HandleAuthenticateAsync()
    {
        if (!AuthenticationHeaderValue.TryParse(Request.Headers.Authorization, out var header) ||
            !header.Scheme.Equals("Bearer", StringComparison.OrdinalIgnoreCase) ||
            string.IsNullOrWhiteSpace(header.Parameter)) return AuthenticateResult.NoResult();

        var settings = PublicAuthSettings.From(config, environment.IsDevelopment());
        if (settings is null) return AuthenticateResult.Fail("Authentication is not configured.");
        using var req = new HttpRequestMessage(HttpMethod.Get, settings.Url + "/auth/v1/user");
        req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", header.Parameter);
        req.Headers.Add("apikey", settings.PublishableKey);
        try
        {
            using var res = await clients.CreateClient("supabase").SendAsync(req, Context.RequestAborted);
            if (!res.IsSuccessStatusCode) return AuthenticateResult.Fail("Invalid session.");
            using var json = JsonDocument.Parse(await res.Content.ReadAsStreamAsync(Context.RequestAborted));
            var user = json.RootElement;
            if (user.ValueKind != JsonValueKind.Object ||
                !user.TryGetProperty("id", out var id) || id.ValueKind != JsonValueKind.String ||
                !Guid.TryParse(id.GetString(), out var userId) ||
                !user.TryGetProperty("email", out var email) || email.ValueKind != JsonValueKind.String ||
                string.IsNullOrWhiteSpace(email.GetString())) return AuthenticateResult.Fail("Invalid user.");

            var claims = new[] {
                new Claim(ClaimTypes.NameIdentifier, userId.ToString()),
                new Claim(ClaimTypes.Email, email.GetString()!),
                new Claim(ClaimTypes.Role, Roles.FromVerifiedUser(user))
            };
            var principal = new ClaimsPrincipal(new ClaimsIdentity(claims, Scheme.Name));
            return AuthenticateResult.Success(new AuthenticationTicket(principal, Scheme.Name));
        }
        catch (HttpRequestException) { return AuthenticateResult.Fail("Unable to verify session."); }
        catch (JsonException) { return AuthenticateResult.Fail("Invalid provider response."); }
        catch (TaskCanceledException) when (!Context.RequestAborted.IsCancellationRequested)
        { return AuthenticateResult.Fail("Unable to verify session."); }
    }
}
