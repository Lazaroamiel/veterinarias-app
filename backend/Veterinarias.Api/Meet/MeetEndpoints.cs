using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.AspNetCore.WebUtilities;
using Veterinarias.Api.Accounts;

namespace Veterinarias.Api.Meet;

public static class MeetEndpoints
{
    public static void MapMeetEndpoints(this WebApplication app)
    {
        app.MapGet("/api/meet/status", (MeetGateway meet) => Results.Ok(new {automatic=meet.Ready})).RequireAuthorization();
        var connect = app.MapGroup("/api/clinics/{clinicId:guid}/meet/connection").RequireAuthorization();
        connect.MapGet("", (Guid clinicId, HttpContext ctx, MeetGateway meet) => meet.Status(ctx, clinicId));
        connect.MapPost("/start", (Guid clinicId, HttpContext ctx, MeetGateway meet) => meet.Start(ctx, clinicId));
        connect.MapPost("/finish", (Guid clinicId, OAuthInput input, HttpContext ctx, MeetGateway meet) => meet.Connect(ctx, clinicId, input));
        connect.MapDelete("", (Guid clinicId, HttpContext ctx, MeetGateway meet) => meet.Disconnect(ctx, clinicId));
        app.MapGet("/api/meet/google/callback", (string? code, string? state, string? error, HttpContext ctx, MeetGateway meet) =>
            meet.Callback(ctx, code, state, error)).AllowAnonymous();
        var room = app.MapGroup("/api/clinics/{clinicId:guid}/appointments/{appointmentId:guid}/meeting").RequireAuthorization();
        room.MapPut("", (Guid clinicId, Guid appointmentId, MeetUrlInput input, HttpContext ctx, MeetGateway meet) =>
            MeetGateway.ValidUrl(input.Url) ? meet.Manual(ctx, clinicId, appointmentId, input.Url!) :
            Task.FromResult<IResult>(Results.Problem("Ingresá un enlace de Google Meet válido.", statusCode: 400)));
        room.MapPost("/generate", (Guid clinicId, Guid appointmentId, HttpContext ctx, MeetGateway meet) => meet.Generate(ctx, clinicId, appointmentId));
    }
}
public sealed record OAuthInput(string? Code,string? State);
public sealed record MeetUrlInput(string? Url);
public sealed record MeetState(Guid User,Guid Clinic,long Expires,string Verifier);
public sealed record CalendarGrant(string RefreshToken,string CalendarId);
public sealed class MeetGateway(AccountGateway db, IHttpClientFactory clients, IConfiguration config, ILogger<MeetGateway> logger)
{
    const string Scope = "https://www.googleapis.com/auth/calendar.app.created";
    const string TokenUrl = "https://oauth2.googleapis.com/token";
    const string CalendarsUrl = "https://www.googleapis.com/calendar/v3/calendars";
    const string CallbackPath = "/api/meet/google/callback";
    private string? Origin => Uri.TryCreate(config["Meet:Origin"], UriKind.Absolute, out var u) &&
        u.Scheme == "https" && u.AbsolutePath == "/" && u.UserInfo == "" && u.Query == "" && u.Fragment == ""
        ? u.GetLeftPart(UriPartial.Authority) : null;
    private string? ClientId => config["Meet:ClientId"];
    private string? ClientSecret => config["Meet:ClientSecret"];
    private string? Proof => config["Meet:BackendProof"];
    private byte[]? Key { get { try { var key=Convert.FromBase64String(config["Meet:EncryptionKey"]??""); return key.Length==32?key:null; } catch(FormatException){ return null; } } }
    public bool Ready => Origin is not null && !string.IsNullOrWhiteSpace(ClientId) && !string.IsNullOrWhiteSpace(ClientSecret) &&
        Proof is { Length: >=40 and <=128 } && Key is not null;
    public static bool ValidUrl(string? s) => s is not null && Regex.IsMatch(s, @"\Ahttps://meet[.]google[.]com/[a-z]{3}-[a-z]{4}-[a-z]{3}\z", RegexOptions.CultureInvariant);
    private static IResult Failure() => Results.Problem("No pudimos generar la sala de Google Meet. Podés reintentar o cargar el enlace manualmente.",statusCode:503);
    private static IResult Conflict() => Results.Problem("El profesional todavía no conectó Google Meet o la sala ya está en curso.",statusCode:409);
    private static bool Object(IResult r, out JsonElement j)
    {
        if (r is IValueHttpResult vr && vr.Value is JsonElement el && el.ValueKind==JsonValueKind.Object) { j=el;return true; }
        j=default;return false;
    }
    private static string? String(JsonElement j,string name) => j.TryGetProperty(name,out var p)&&p.ValueKind==JsonValueKind.String?p.GetString():null;
    private static Guid User(HttpContext ctx)=>Guid.Parse(ctx.User.FindFirstValue(ClaimTypes.NameIdentifier)!);
    private static string Associated(Guid clinic,Guid provider)=>"m08-grant:"+clinic.ToString("D")+":"+provider.ToString("D");
    private string Seal(string value,string associated)
    {
        var bytes=Encoding.UTF8.GetBytes(value);var nonce=RandomNumberGenerator.GetBytes(12);var tag=new byte[16];var encrypted=new byte[bytes.Length];
        using var aes=new AesGcm(Key!,16);
        aes.Encrypt(nonce,bytes,encrypted,tag,Encoding.UTF8.GetBytes(associated));
        return WebEncoders.Base64UrlEncode(nonce.Concat(tag).Concat(encrypted).ToArray());
    }
    private string Open(string envelope,string associated)
    {
        var bytes=WebEncoders.Base64UrlDecode(envelope);
        if(bytes.Length<=28||bytes.Length>8192)throw new CryptographicException();
        var clear=new byte[bytes.Length-28];
        using var aes=new AesGcm(Key!,16);
        aes.Decrypt(bytes.AsSpan(0,12),bytes.AsSpan(28),bytes.AsSpan(12,16),clear,Encoding.UTF8.GetBytes(associated));
        return Encoding.UTF8.GetString(clear);
    }
    private Task<IResult> Connection(HttpContext ctx,Guid clinic,string action,string? sealedToken=null) =>
        db.Call(ctx,"m08_connection",new {p_clinic_id=clinic,p_action=action,p_sealed=sealedToken,p_proof=action is "save" or "load"?Proof:null},"object");
    private Task<IResult> Room(HttpContext ctx,Guid clinic,Guid appointment,string action,Guid? claim=null,string? url=null) =>
        db.Call(ctx,"m08_room",new {p_clinic_id=clinic,p_appointment_id=appointment,p_action=action,p_claim=claim,p_url=url,p_proof=(action=="publish"&&claim is null)?null:Proof},"object");
    public async Task<IResult> Status(HttpContext ctx,Guid clinic)
    {
        var r=await Connection(ctx,clinic,"status");
        if(!Object(r,out var j))return r;
        return Results.Ok(new {connected=j.GetProperty("connected").GetBoolean(),automatic=Ready,origin=Origin});
    }
    public async Task<IResult> Start(HttpContext ctx,Guid clinic)
    {
        if(!Ready)return Failure();
        // The connection is created only on the canonical host; clinic white-label hosts keep using it afterwards.
        if(!string.Equals(ctx.Request.Host.Value,new Uri(Origin!).Authority,StringComparison.OrdinalIgnoreCase))return Results.StatusCode(403);
        var auth=await Connection(ctx,clinic,"status");if(!Object(auth,out _))return auth;
        var verifier=WebEncoders.Base64UrlEncode(RandomNumberGenerator.GetBytes(32));
        var state=Seal(JsonSerializer.Serialize(new MeetState(User(ctx),clinic,DateTimeOffset.UtcNow.AddMinutes(10).ToUnixTimeSeconds(),verifier)),"m08-oauth-state");
        var challenge=WebEncoders.Base64UrlEncode(SHA256.HashData(Encoding.ASCII.GetBytes(verifier)));
        var url=QueryHelpers.AddQueryString("https://accounts.google.com/o/oauth2/v2/auth",new Dictionary<string,string?>{
            ["client_id"]=ClientId,["redirect_uri"]=Origin+CallbackPath,["response_type"]="code",["scope"]=Scope,
            ["access_type"]="offline",["prompt"]="consent select_account",["state"]=state,["code_challenge"]=challenge,["code_challenge_method"]="S256"});
        return Results.Ok(new {url,state});
    }
    public IResult Callback(HttpContext ctx,string? code,string? state,string? error)
    {
        if(!Ready||!string.Equals(ctx.Request.Host.Value,new Uri(Origin!).Authority,StringComparison.OrdinalIgnoreCase))return Results.NotFound();
        ctx.Response.Headers["Referrer-Policy"]="no-referrer";
        if(!string.IsNullOrEmpty(error)||string.IsNullOrEmpty(code)||string.IsNullOrEmpty(state)||code.Length>2048||state.Length>4096)
            return Results.Redirect(Origin+"/#meet_error=1");
        // Put the short-lived authorization code in the fragment (not a URL query on the portal).
        // The logged-in frontend compares state against this tab's sessionStorage, then exchanges with its own JWT.
        return Results.Redirect(Origin+"/#meet_code="+Uri.EscapeDataString(code)+"&meet_state="+Uri.EscapeDataString(state));
    }
    public async Task<IResult> Connect(HttpContext ctx,Guid clinic,OAuthInput input)
    {
        if(!Ready)return Failure();
        if(!string.Equals(ctx.Request.Host.Value,new Uri(Origin!).Authority,StringComparison.OrdinalIgnoreCase))return Results.StatusCode(403);
        if(input.Code is null||input.State is null||input.Code.Length is <1 or >2048||input.State.Length is <40 or >4096)return Results.BadRequest();
        try
        {
            var state=JsonSerializer.Deserialize<MeetState>(Open(input.State,"m08-oauth-state"));
            if(state is null||state.User!=User(ctx)||state.Clinic!=clinic||state.Expires<DateTimeOffset.UtcNow.ToUnixTimeSeconds())
                return Results.BadRequest();
            var auth=await Connection(ctx,clinic,"load");if(!Object(auth,out var previous))return auth;
            var grant=await Token(new Dictionary<string,string>{{"grant_type","authorization_code"},{"code",input.Code},{"redirect_uri",Origin+CallbackPath},{"code_verifier",state.Verifier}},ctx.RequestAborted);
            var refresh=String(grant,"refresh_token");var scope=String(grant,"scope");
            if(string.IsNullOrEmpty(refresh)||refresh.Length>4096||scope is null||!scope.Split(' ').Contains(Scope))return Failure();
            var access=String(grant,"access_token");
            if(string.IsNullOrEmpty(access))return Failure();
            // Reuse only a previous calendar belonging to this exact clinic/provider and accessible to the newly authorized Google account.
            var old=ReadGrant(String(previous,"sealedToken"),clinic,state.User);
            var calendarId=await EnsureCalendar(access,old?.CalendarId,ctx.RequestAborted);
            if(calendarId is null)return Failure();
            return await Connection(ctx,clinic,"save",Seal(JsonSerializer.Serialize(new CalendarGrant(refresh,calendarId)),Associated(clinic,state.User)));
        }
        catch(Exception ex) when(ex is CryptographicException or FormatException or JsonException or HttpRequestException or TaskCanceledException or InvalidOperationException or ArgumentException) {return Failure();}
    }
    public Task<IResult> Disconnect(HttpContext ctx,Guid clinic)=>Connection(ctx,clinic,"disconnect");
    public Task<IResult> Manual(HttpContext ctx,Guid clinic,Guid appointment,string url)=>Room(ctx,clinic,appointment,"publish",url:url);
    private async Task<JsonElement> Token(Dictionary<string,string> parameters,CancellationToken ct)
    {
        parameters["client_id"]=ClientId!;parameters["client_secret"]=ClientSecret!;
        using var response=await clients.CreateClient("google-meet").PostAsync(TokenUrl,new FormUrlEncodedContent(parameters),ct);
        response.EnsureSuccessStatusCode();
        using var doc=JsonDocument.Parse(await response.Content.ReadAsStreamAsync(ct));
        return doc.RootElement.Clone();
    }
    // Only known error enums are allowed into logs; never log Google messages, metadata, tokens or response bodies.
    private async Task LogGoogleFailure(HttpResponseMessage response,CancellationToken ct)
    {
        string status="UNKNOWN", reason="UNKNOWN";
        try
        {
            using var doc=JsonDocument.Parse(await response.Content.ReadAsStreamAsync(ct));
            if(doc.RootElement.ValueKind==JsonValueKind.Object && doc.RootElement.TryGetProperty("error",out var error) && error.ValueKind==JsonValueKind.Object)
            {
                status=String(error,"status") switch
                {
                    "PERMISSION_DENIED"=>"PERMISSION_DENIED",
                    "UNAUTHENTICATED"=>"UNAUTHENTICATED",
                    "INVALID_ARGUMENT"=>"INVALID_ARGUMENT",
                    "FAILED_PRECONDITION"=>"FAILED_PRECONDITION",
                    "RESOURCE_EXHAUSTED"=>"RESOURCE_EXHAUSTED",
                    "UNAVAILABLE"=>"UNAVAILABLE",
                    _=>"UNKNOWN"
                };
                if(error.TryGetProperty("details",out var details) && details.ValueKind==JsonValueKind.Array)
                {
                    foreach(var detail in details.EnumerateArray())
                    {
                        if(detail.ValueKind!=JsonValueKind.Object)continue;
                        var candidate=String(detail,"reason");
                        if(candidate is "SERVICE_DISABLED" or "ACCESS_TOKEN_SCOPE_INSUFFICIENT" or "IAM_PERMISSION_DENIED" or
                            "ACCESS_DENIED" or "CONSUMER_INVALID" or "BILLING_DISABLED" or "USER_PROJECT_DENIED" or
                            "API_KEY_SERVICE_BLOCKED" or "ORG_RESTRICTION_VIOLATION" or "RATE_LIMIT_EXCEEDED" or
                            "USER_NOT_AUTHORIZED" or "ACCOUNT_TYPE_NOT_SUPPORTED")
                        {reason=candidate;break;}
                    }
                }
            }
        }
        catch(JsonException) { /* Provider can return a non-JSON error. */ }
        logger.LogWarning("Google Calendar request failed: HTTP {HttpStatus}, GoogleStatus {GoogleStatus}, GoogleReason {GoogleReason}",
            (int)response.StatusCode,status,reason);
    }
    private CalendarGrant? ReadGrant(string? envelope,Guid clinic,Guid provider)
    {
        if(string.IsNullOrEmpty(envelope))return null;
        try
        {
            var grant=JsonSerializer.Deserialize<CalendarGrant>(Open(envelope,Associated(clinic,provider)));
            return grant is not null && grant.RefreshToken is {Length:>0 and <=4096} &&
                grant.CalendarId is {Length:>0 and <=512} ? grant:null;
        }
        catch(Exception ex) when(ex is CryptographicException or FormatException or JsonException or ArgumentException) {return null;}
    }
    private async Task<HttpResponseMessage> CalendarRequest(HttpMethod method,string url,string access,object? body,CancellationToken ct)
    {
        using var req=new HttpRequestMessage(method,url);
        req.Headers.Authorization=new AuthenticationHeaderValue("Bearer",access);
        if(body is not null)req.Content=JsonContent.Create(body);
        return await clients.CreateClient("google-meet").SendAsync(req,ct);
    }
    private static bool SupportsMeet(JsonElement calendar) =>
        calendar.TryGetProperty("conferenceProperties",out var properties) && properties.ValueKind==JsonValueKind.Object &&
        properties.TryGetProperty("allowedConferenceSolutionTypes",out var types) && types.ValueKind==JsonValueKind.Array &&
        types.EnumerateArray().Any(type=>type.ValueKind==JsonValueKind.String&&type.GetString()=="hangoutsMeet");
    private async Task<string?> EnsureCalendar(string access,string? existing,CancellationToken ct)
    {
        if(existing is not null)
        {
            using var current=await CalendarRequest(HttpMethod.Get,CalendarsUrl+"/"+Uri.EscapeDataString(existing),access,null,ct);
            if(current.IsSuccessStatusCode)
            {
                using var doc=JsonDocument.Parse(await current.Content.ReadAsStreamAsync(ct));
                return SupportsMeet(doc.RootElement)?existing:null;
            }
            // Only absence or inaccessible ownership of the previous calendar permits a new one.
            if(current.StatusCode is not (System.Net.HttpStatusCode.NotFound or System.Net.HttpStatusCode.Forbidden))
            {await LogGoogleFailure(current,ct);return null;}
        }
        using var created=await CalendarRequest(HttpMethod.Post,CalendarsUrl,access,new {summary="Veterinarias - Turnos virtuales"},ct);
        if(!created.IsSuccessStatusCode){await LogGoogleFailure(created,ct);return null;}
        using var result=JsonDocument.Parse(await created.Content.ReadAsStreamAsync(ct));
        var id=String(result.RootElement,"id");
        if(id is null||id.Length>512)return null;
        using var metadata=await CalendarRequest(HttpMethod.Get,CalendarsUrl+"/"+Uri.EscapeDataString(id),access,null,ct);
        if(!metadata.IsSuccessStatusCode){await LogGoogleFailure(metadata,ct);return null;}
        using var details=JsonDocument.Parse(await metadata.Content.ReadAsStreamAsync(ct));
        if(!SupportsMeet(details.RootElement)){logger.LogWarning("Google Calendar does not advertise Google Meet support");return null;}
        return id;
    }
    private async Task<string?> CreateCalendarMeeting(string access,string calendar,Guid appointment,DateTimeOffset starts,DateTimeOffset ends,CancellationToken ct)
    {
        var events=CalendarsUrl+"/"+Uri.EscapeDataString(calendar)+"/events";
        // Deterministic event ID (Calendar base32hex alphabet); retries read the same event, never create duplicates in this calendar.
        var eventId="vet"+appointment.ToString("N");
        var eventUrl=events+"/"+eventId;
        // No patient, clinic, clinical history, email addresses or invitees are sent to Google.
        using var created=await CalendarRequest(HttpMethod.Post,events+"?conferenceDataVersion=1&sendUpdates=none",access,
            new {id=eventId,summary="Consulta virtual",visibility="private",
                start=new {dateTime=starts.ToUniversalTime().ToString("O")},end=new {dateTime=ends.ToUniversalTime().ToString("O")},
                conferenceData=new {createRequest=new {requestId=eventId,conferenceSolutionKey=new {type="hangoutsMeet"}}}},ct);
        if(created.IsSuccessStatusCode)
        {
            using var doc=JsonDocument.Parse(await created.Content.ReadAsStreamAsync(ct));
            var room=String(doc.RootElement,"hangoutLink");
            if(ValidUrl(room))return room;
        }
        else if(created.StatusCode!=System.Net.HttpStatusCode.Conflict)
        {await LogGoogleFailure(created,ct);return null;}
        // Google generates conference details asynchronously; retry bounded GETs for this same event.
        for(var i=0;i<5;i++)
        {
            await Task.Delay(TimeSpan.FromSeconds(i==0?1:2),ct);
            using var current=await CalendarRequest(HttpMethod.Get,eventUrl,access,null,ct);
            if(!current.IsSuccessStatusCode){await LogGoogleFailure(current,ct);return null;}
            using var doc=JsonDocument.Parse(await current.Content.ReadAsStreamAsync(ct));
            var room=String(doc.RootElement,"hangoutLink");
            if(ValidUrl(room))return room;
            if(doc.RootElement.TryGetProperty("conferenceData",out var conference)&&conference.TryGetProperty("createRequest",out var request)&&
               request.TryGetProperty("status",out var state)&&String(state,"statusCode")=="failure")
            {logger.LogWarning("Google Calendar conference generation failed");return null;}
        }
        return null;
    }
    public async Task<IResult> Generate(HttpContext ctx,Guid clinic,Guid appointment)
    {
        if(!Ready)return Failure();
        var result=await Room(ctx,clinic,appointment,"claim");
        if(!Object(result,out var j))return result;
        if(ValidUrl(String(j,"meetingUrl")))return result;
        if(!Guid.TryParse(String(j,"claim"),out var claim)||!Guid.TryParse(String(j,"providerId"),out var provider)||String(j,"sealedToken") is not string envelope)
            return Conflict();
        var success=false;
        try
        {
            var grant=ReadGrant(envelope,clinic,provider);
            if(grant is null)return Results.Problem("Volvé a conectar Google desde Agenda para habilitar el calendario.",statusCode:409);
            if(!DateTimeOffset.TryParse(String(j,"startsAt"),out var starts)||!DateTimeOffset.TryParse(String(j,"endsAt"),out var ends)||ends<=starts)return Failure();
            var token=await Token(new Dictionary<string,string>{{"grant_type","refresh_token"},{"refresh_token",grant.RefreshToken}},ctx.RequestAborted);
            var access=String(token,"access_token");if(string.IsNullOrEmpty(access))return Failure();
            var url=await CreateCalendarMeeting(access,grant.CalendarId,appointment,starts,ends,ctx.RequestAborted);
            if(!ValidUrl(url))return Failure();
            var published=await Room(ctx,clinic,appointment,"publish",claim,url);
            success=Object(published,out var item)&&ValidUrl(String(item,"meetingUrl"));
            return published;
        }
        catch(Exception ex) when(ex is CryptographicException or FormatException or JsonException or HttpRequestException or TaskCanceledException or InvalidOperationException or ArgumentException) {return Failure();}
        finally
        {
            if(!success&&!ctx.RequestAborted.IsCancellationRequested)await Room(ctx,clinic,appointment,"release",claim);
        }
    }
    public async Task<IResult> AfterConfirm(HttpContext ctx,Guid clinic,Guid appointment,IResult confirmed)
    {
        if(!Ready||!Object(confirmed,out var j)||String(j,"status")!="confirmed"||String(j,"modality")!="virtual"||ValidUrl(String(j,"meetingUrl")))return confirmed;
        // Confirmation is independent of the external provider. Failed or missing grants leave an explicit retry option.
        var created=await Generate(ctx,clinic,appointment);
        return Object(created,out var room)&&ValidUrl(String(room,"meetingUrl"))?created:confirmed;
    }
}
