using System.Globalization;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.AspNetCore.WebUtilities;
using Veterinarias.Api.Accounts;
using Veterinarias.Api.Auth;
using Veterinarias.Api.Branding;

namespace Veterinarias.Api.Payments;

public static class LivePaymentEndpoints
{
    public static void MapLivePaymentEndpoints(this WebApplication app)
    {
        var clinic = app.MapGroup("/api/clinics/{clinicId:guid}/live-payments").RequireAuthorization();
        clinic.MapGet("/availability", (Guid clinicId,HttpContext ctx,LivePaymentGateway mp) => mp.Availability(ctx,clinicId));
        clinic.MapGet("/history", (Guid clinicId,HttpContext ctx,LivePaymentGateway mp) => mp.History(ctx,clinicId));
        clinic.MapGet("/settings", (Guid clinicId,HttpContext ctx,LivePaymentGateway mp) => mp.Owner(ctx,clinicId,"status"));
        clinic.MapPut("/settings", (Guid clinicId,LivePriceInput input,HttpContext ctx,LivePaymentGateway mp) =>
            input.PriceCents is >=100 and <=100000 ? mp.Owner(ctx,clinicId,"price",input.PriceCents) : Task.FromResult<IResult>(Results.BadRequest()));
        clinic.MapPost("/connection/start", (Guid clinicId,HttpContext ctx,LivePaymentGateway mp) => mp.Start(ctx,clinicId));
        clinic.MapPost("/connection/finish", (Guid clinicId,LivePaymentOAuthInput input,HttpContext ctx,LivePaymentGateway mp) => mp.Finish(ctx,clinicId,input));
        clinic.MapGet("/appointments/{appointmentId:guid}", (Guid clinicId,Guid appointmentId,HttpContext ctx,LivePaymentGateway mp) => mp.Status(ctx,clinicId,appointmentId));
        clinic.MapPost("/appointments/{appointmentId:guid}/refresh", (Guid clinicId,Guid appointmentId,HttpContext ctx,LivePaymentGateway mp) => mp.Refresh(ctx,clinicId,appointmentId));
        clinic.MapPost("/appointments/{appointmentId:guid}/checkout", (Guid clinicId,Guid appointmentId,LivePriceInput input,HttpContext ctx,LivePaymentGateway mp) => input.ConfirmRealCharge && input.PriceCents is >=100 and <=100000 ? mp.Checkout(ctx,clinicId,appointmentId,input.PriceCents.Value) : Task.FromResult<IResult>(Results.BadRequest()));
        var review=app.MapGroup("/api/platform/live-payments/review").RequireAuthorization(Roles.SuperAdmin);
        review.MapGet("",(HttpContext ctx,LivePaymentGateway mp)=>mp.Review(ctx,"status"));
        review.MapPost("",(LiveSellerReviewInput input,HttpContext ctx,LivePaymentGateway mp)=>mp.Review(ctx,"approve",input.Revision,input.SellerId));
        var plans=app.MapGroup("/api/platform/billing-plans").RequireAuthorization(Roles.SuperAdmin);
        plans.MapGet("", (HttpContext ctx,AccountGateway db)=>db.Call(ctx,"m14_billing_plans",new {p_action="list"},"object"));
        plans.MapPut("/{code}", (string code,BillingPlanInput input,HttpContext ctx,AccountGateway db)=>db.Call(ctx,"m14_billing_plans",new {p_action="update",p_code=code,p_name=input.Name,p_monthly_cents=input.MonthlyCents,p_consultation_fee_bps=input.ConsultationFeeBps,p_product_fee_bps=input.ProductFeeBps,p_features=input.Features},"object"));
        var billing=app.MapGroup("/api/platform/clinics/{clinicId:guid}/billing").RequireAuthorization(Roles.SuperAdmin);
        billing.MapGet("", (Guid clinicId,HttpContext ctx,AccountGateway db)=>db.Call(ctx,"m14_clinic_billing",new {p_clinic_id=clinicId,p_action="status"},"object"));
        billing.MapPut("", (Guid clinicId,ClinicBillingInput input,HttpContext ctx,AccountGateway db)=>db.Call(ctx,"m14_clinic_billing",new {p_clinic_id=clinicId,p_action="assign",p_plan_code=input.PlanCode,p_expected_revision=input.ExpectedRevision},"object"));
        clinic.MapGet("/store/orders/{orderId:guid}/quote", (Guid clinicId,Guid orderId,HttpContext ctx,AccountGateway db)=>db.Call(ctx,"m14_store_payment_quote",new {p_hostname=TenantHost.From(ctx),p_clinic_id=clinicId,p_order_id=orderId},"object"));
        app.MapGet("/api/live-payments/mercadopago/callback", (HttpContext ctx,LivePaymentGateway mp,string? code,string? state,string? error) => mp.Callback(ctx,code,state,error)).AllowAnonymous();
        app.MapPost("/api/live-payments/mercadopago/webhook", (HttpContext ctx,LivePaymentGateway mp) => mp.Webhook(ctx)).AllowAnonymous();
    }
}
public sealed record ClinicBillingInput(string? PlanCode,Guid? ExpectedRevision);
public sealed record BillingPlanInput(string? Name,long? MonthlyCents,int? ConsultationFeeBps,int? ProductFeeBps,JsonElement? Features);
public sealed record LiveSellerReviewInput(Guid Revision,string? SellerId);
public sealed record LivePriceInput(long? PriceCents,bool ConfirmRealCharge=false);
public sealed record LivePaymentOAuthInput(string? Code,string? State);
public sealed record LivePaymentState(Guid User,Guid Clinic,long Expires,string Verifier,string ReturnPath);
public sealed record LiveGrant(string AccessToken,string Seller,long ExpiresAt,bool RealSellerVerified=false);

public sealed class LivePaymentGateway(AccountGateway db,IHttpClientFactory clients,IConfiguration cfg,IWebHostEnvironment env,ILogger<LivePaymentGateway> logger)
{
    private const string CallbackPath="/api/live-payments/mercadopago/callback";
    private const string WebhookPath="/api/live-payments/mercadopago/webhook";
    private const string ApiBase="https://api.mercadopago.com";
    private string ProviderBase => env.IsDevelopment() && Uri.TryCreate(cfg["LivePayments:DevelopmentApiBase"],UriKind.Absolute,out var uri)
        && uri.Scheme=="http" && uri.IsLoopback && uri.AbsolutePath=="/" && uri.UserInfo=="" && uri.Query=="" && uri.Fragment==""
        ? uri.GetLeftPart(UriPartial.Authority) : ApiBase;
    private string IdentityBase=>env.IsDevelopment()&&ProviderBase!=ApiBase?ProviderBase:"https://api.mercadolibre.com";
    private Guid? Pilot => Guid.TryParse(cfg["LivePayments:PilotClinicId"],out var id)&&id!=Guid.Empty?id:null;
    private string? Origin => Uri.TryCreate(cfg["LivePayments:Origin"],UriKind.Absolute,out var u)&&u.Scheme=="https"&&u.AbsolutePath=="/"&&u.UserInfo==""&&u.Query==""&&u.Fragment==""
        ? u.GetLeftPart(UriPartial.Authority):null;
    private string? Proof=>cfg["LivePayments:BackendProof"];
    private string? Secret=>cfg["LivePayments:WebhookSecret"];
    private string? ClientId=>cfg["LivePayments:ClientId"];
    private string? ClientSecret=>cfg["LivePayments:ClientSecret"];
    // Out-of-band pin: the independently verified real seller account.
    private string? ExpectedSeller=>cfg["LivePayments:ExpectedSellerId"];
    private bool ValidSellerPin=>ExpectedSeller is not null&&Regex.IsMatch(ExpectedSeller,@"\A[0-9]{1,20}\z",RegexOptions.CultureInvariant);
    private byte[]? Key {get {try{var k=Convert.FromBase64String(cfg["LivePayments:EncryptionKey"]??"");return k.Length==32?k:null;}catch(FormatException){return null;}}}
    // Disabled unless the explicitly isolated live pilot is configured.
    private bool CommonReady=>Pilot.HasValue&&Origin is not null&&Proof is {Length:>=40 and <=128}
        &&Secret is {Length:>=20 and <=512}&&Key is not null&&!string.IsNullOrWhiteSpace(ClientId)&&!string.IsNullOrWhiteSpace(ClientSecret);
    private bool Ready=>cfg["LivePayments:Mode"]=="live-pilot"&&CommonReady&&ValidSellerPin;
    private bool OnboardingReady=>cfg["LivePayments:Mode"]=="seller-onboarding"&&CommonReady;
    private bool ConnectionReady=>Ready||OnboardingReady;
    private bool Canonical(HttpContext ctx)=>Origin is not null&&string.Equals(ctx.Request.Host.Value,new Uri(Origin).Authority,StringComparison.OrdinalIgnoreCase);
    public bool Available(HttpContext ctx,Guid clinic)=>Ready&&Pilot==clinic&&Canonical(ctx);
    private bool ConnectionAvailable(HttpContext ctx,Guid clinic)=>ConnectionReady&&Pilot==clinic&&Canonical(ctx);
    public async Task<IResult> Availability(HttpContext ctx,Guid clinic)
    {
        if(Available(ctx,clinic))return Results.Ok(new {enabled=true,paymentsEnabled=true});
        if(ConnectionAvailable(ctx,clinic)&&Obj(await OnboardingRpc(ctx,clinic,"status"),out _))
            return Results.Ok(new {enabled=true,paymentsEnabled=false});
        return Results.Ok(new {enabled=false,paymentsEnabled=false});
    }
    public Task<IResult> Review(HttpContext ctx,string action,Guid? revision=null,string? seller=null)
    {
        if(!OnboardingReady||!Canonical(ctx))return Task.FromResult<IResult>(Results.Ok(new {enabled=false}));
        return db.Call(ctx,"m14_live_review",new {p_clinic_id=Pilot!.Value,p_action=action,p_proof=Proof,p_revision=revision,p_seller=seller},"object");
    }
    private Task<IResult> OnboardingRpc(HttpContext ctx,Guid cid,string action,string? seller=null,string? seal=null,DateTimeOffset? expires=null)=>
        db.Call(ctx,"m14_live_onboarding",new {p_clinic_id=cid,p_action=action,p_proof=Proof,p_seller=seller,p_sealed=seal,p_expires=expires},"object");
    private static IResult Unavailable()=>Results.Problem("Piloto de cobros reales no habilitado.",statusCode:503);
    private static IResult Failure()=>Results.Problem("No pudimos completar la operación de cobro. Actualizá el estado antes de reintentar.",statusCode:503);
    private static bool Obj(IResult r,out JsonElement e){if(r is IValueHttpResult v&&v.Value is JsonElement j&&j.ValueKind==JsonValueKind.Object){e=j;return true;}e=default;return false;}
    private static string? Str(JsonElement j,string name)=>j.TryGetProperty(name,out var x)&&x.ValueKind==JsonValueKind.String?x.GetString():null;
    private static bool False(JsonElement j,string name)=>j.TryGetProperty(name,out var x)&&x.ValueKind==JsonValueKind.False;
    private static string? NumericId(JsonElement j,string name)
    {
        if(!j.TryGetProperty(name,out var p))return null;
        var s=p.ValueKind==JsonValueKind.Number?p.GetRawText():p.ValueKind==JsonValueKind.String?p.GetString():null;
        return s is not null&&Regex.IsMatch(s,@"\A[0-9]{1,20}\z",RegexOptions.CultureInvariant)?s:null;
    }
    private static Guid User(HttpContext ctx)=>Guid.Parse(ctx.User.FindFirstValue(ClaimTypes.NameIdentifier)!);
    private static bool ValidPath(string path)=>path=="/"||(path.Length<=68&&Regex.IsMatch(path,@"\A/v/[a-z0-9]+(?:-[a-z0-9]+)*/\z"));
    private static string Associated(Guid cid,string seller)=>"m14-live-grant:"+cid.ToString("D")+":"+seller;
    private string Seal(string text,string associated)
    {
        var raw=Encoding.UTF8.GetBytes(text);var nonce=RandomNumberGenerator.GetBytes(12);var tag=new byte[16];var cipher=new byte[raw.Length];
        using var aes=new AesGcm(Key!,16);aes.Encrypt(nonce,raw,cipher,tag,Encoding.UTF8.GetBytes(associated));
        return WebEncoders.Base64UrlEncode(nonce.Concat(tag).Concat(cipher).ToArray());
    }
    private string Open(string envelope,string associated)
    {
        var bytes=WebEncoders.Base64UrlDecode(envelope);
        if(bytes.Length<=28||bytes.Length>12000)throw new CryptographicException();
        var clear=new byte[bytes.Length-28];using var aes=new AesGcm(Key!,16);
        aes.Decrypt(bytes.AsSpan(0,12),bytes.AsSpan(28),bytes.AsSpan(12,16),clear,Encoding.UTF8.GetBytes(associated));return Encoding.UTF8.GetString(clear);
    }
    private LiveGrant Grant(JsonElement j,Guid cid)
    {
        var seller=Str(j,"sellerId")??throw new JsonException();var envelope=Str(j,"sealedGrant")??throw new JsonException();
        var g=JsonSerializer.Deserialize<LiveGrant>(Open(envelope,Associated(cid,seller)))??throw new JsonException();
        if(!g.RealSellerVerified||g.Seller!=seller||ExpectedSeller is null||seller!=ExpectedSeller||g.ExpiresAt<=DateTimeOffset.UtcNow.ToUnixTimeSeconds()||!OrdersCredential(g.AccessToken))throw new CryptographicException();
        return g;
    }
    private Task<IResult> OwnerRpc(HttpContext ctx,Guid cid,string action,long? price=null,string? seller=null,string? seal=null,DateTimeOffset? expires=null)=>
        db.Call(ctx,"m14_live_owner",new {p_clinic_id=cid,p_action=action,p_proof=Proof,p_price_cents=price,p_seller=seller,p_sealed=seal,p_expires=expires},"object");
    public Task<IResult> Owner(HttpContext ctx,Guid clinic,string action,long? price=null)=>
        Available(ctx,clinic)?OwnerRpc(ctx,clinic,action,price):ConnectionAvailable(ctx,clinic)&&action=="status"?OnboardingRpc(ctx,clinic,action):Task.FromResult(Unavailable());
    public Task<IResult> History(HttpContext ctx,Guid clinic)=>
        Available(ctx,clinic)?db.Call(ctx,"m14_live_history",new {p_clinic_id=clinic,p_proof=Proof},"object"):Task.FromResult(Unavailable());
    private Task<IResult> Order(HttpContext ctx,Guid cid,Guid aid,string action,Guid? order=null,string? providerOrder=null,string? url=null,long? expected=null)=>
        db.Call(ctx,"m14_live_order",new {p_clinic_id=cid,p_appointment_id=aid,p_action=action,p_proof=Proof,p_order_id=order,p_provider_order=providerOrder,p_url=url,p_expected_cents=expected},"object");
    public async Task<IResult> Start(HttpContext ctx,Guid clinic)
    {
        if(!ConnectionAvailable(ctx,clinic))return Unavailable();
        var auth=await Owner(ctx,clinic,"status");if(!Obj(auth,out var status))return auth;
        if(OnboardingReady&&status.TryGetProperty("approved",out var approved)&&approved.ValueKind==JsonValueKind.True)return Results.Conflict();
        var path=TenantHost.Slug(ctx) is string slug?"/v/"+slug+"/":"/";
        var verifier=WebEncoders.Base64UrlEncode(RandomNumberGenerator.GetBytes(32));
        var state=Seal(JsonSerializer.Serialize(new LivePaymentState(User(ctx),clinic,DateTimeOffset.UtcNow.AddMinutes(10).ToUnixTimeSeconds(),verifier,path)),"m14-live-oauth");
        var url=QueryHelpers.AddQueryString("https://auth.mercadopago.com.ar/authorization",new Dictionary<string,string?>{
            ["client_id"]=ClientId,["response_type"]="code",["platform_id"]="mp",["redirect_uri"]=Origin+CallbackPath,
            ["state"]=state,["code_challenge"]=WebEncoders.Base64UrlEncode(SHA256.HashData(Encoding.ASCII.GetBytes(verifier))),["code_challenge_method"]="S256"});
        return Results.Ok(new {url,state});
    }
    private LivePaymentState? State(string? state)
    {
        if(state is null||state.Length is <40 or >4096)return null;
        try{var s=JsonSerializer.Deserialize<LivePaymentState>(Open(state,"m14-live-oauth"));
            return s is not null&&s.Clinic==Pilot&&s.Expires>DateTimeOffset.UtcNow.ToUnixTimeSeconds()&&ValidPath(s.ReturnPath)?s:null;}
        catch(Exception e) when(e is CryptographicException or FormatException or JsonException or ArgumentException){return null;}
    }
    public IResult Callback(HttpContext ctx,string? code,string? state,string? error)
    {
        if(!ConnectionReady||!Canonical(ctx)||TenantHost.Slug(ctx) is not null)return Results.NotFound();
        ctx.Response.Headers["Referrer-Policy"]="no-referrer";
        var s=State(state);if(s is null)return Results.BadRequest();
        if(!string.IsNullOrEmpty(error)||code is null||code.Length is <1 or >2048)return Results.Redirect(Origin+s.ReturnPath+"#mp_live_error=1");
        return Results.Redirect(Origin+s.ReturnPath+"#mp_live_code="+Uri.EscapeDataString(code)+"&mp_live_state="+Uri.EscapeDataString(state!));
    }
    // Require APP_USR, a real pinned seller, and an independent provider identity check.
    private static bool OrdersCredential(string? token)=>token is {Length:>=12 and <=4096}&&token.StartsWith("APP_USR-",StringComparison.Ordinal);
    private async Task<bool> VerifyRealSeller(string token,string seller,CancellationToken ct)
    {
        if(!OrdersCredential(token)||(!OnboardingReady&&(ExpectedSeller is null||seller!=ExpectedSeller)))return false;
        using var req=new HttpRequestMessage(HttpMethod.Get,IdentityBase+"/users/me");
        req.Headers.Authorization=new AuthenticationHeaderValue("Bearer",token);
        var j=await Send(req,ct);
        return j.ValueKind==JsonValueKind.Object&&NumericId(j,"id")==seller&&Str(j,"country_id")=="AR"
            &&j.TryGetProperty("tags",out var tags)&&tags.ValueKind==JsonValueKind.Array
            &&!tags.EnumerateArray().Any(x=>x.ValueKind==JsonValueKind.String&&x.GetString()=="test_user");
    }
    public async Task<IResult> Finish(HttpContext ctx,Guid clinic,LivePaymentOAuthInput input)
    {
        if(!ConnectionAvailable(ctx,clinic))return Unavailable();
        var s=State(input.State);
        var path=TenantHost.Slug(ctx) is string slug?"/v/"+slug+"/":"/";
        if(s is null||s.User!=User(ctx)||s.Clinic!=clinic||s.ReturnPath!=path||input.Code is null||input.Code.Length is <1 or >2048)return Results.BadRequest();
        var auth=await Owner(ctx,clinic,"status");if(!Obj(auth,out var status))return auth;
        if(OnboardingReady&&status.TryGetProperty("approved",out var approved)&&approved.ValueKind==JsonValueKind.True)return Results.Conflict();
        try
        {
            using var req=new HttpRequestMessage(HttpMethod.Post,ProviderBase+"/oauth/token"){Content=JsonContent.Create(new {
                client_id=ClientId,client_secret=ClientSecret,grant_type="authorization_code",code=input.Code,redirect_uri=Origin+CallbackPath,code_verifier=s.Verifier})};
            var j=await Send(req,ctx.RequestAborted);
            // Log only a fixed reason and field shape. Never log the OAuth body,
            // token, seller ID, code, state, verifier, secret, or exception message.
            if(j.ValueKind!=JsonValueKind.Object)
            {
                logger.LogWarning("M14 OAuth diagnostic: response_not_object");
                return Failure();
            }
            var seller=NumericId(j,"user_id");var access=Str(j,"access_token");
            var mode=j.TryGetProperty("live_mode",out var modeValue)?modeValue.ValueKind:JsonValueKind.Undefined;
            var validSeller=seller is not null;
            var validAccess=OrdersCredential(access);
            long seconds=0;
            var validDuration=j.TryGetProperty("expires_in",out var duration)&&duration.ValueKind==JsonValueKind.Number&&
                duration.TryGetInt64(out seconds)&&seconds>=60&&seconds<=31536000;
            // Real OAuth grants must explicitly report live_mode=true.
            var pinned=ExpectedSeller;
            var pinMatches=pinned is not null&&seller==pinned;
            var validMode=mode is JsonValueKind.True;
            if(!validMode||(!OnboardingReady&&!pinMatches)||!validSeller||!validAccess||!validDuration)
            {
                logger.LogWarning("M14 OAuth diagnostic: response_rejected mode={ModeKind} seller_valid={SellerValid} access_valid={AccessValid} expires_valid={ExpiresValid} pin_configured={PinConfigured} pin_matches={PinMatches}",
                    mode,validSeller,validAccess,validDuration,pinned is not null,pinMatches);
                return Failure();
            }
            if(!await VerifyRealSeller(access!,seller!,ctx.RequestAborted))
            {
                logger.LogWarning("M14 OAuth diagnostic: real_seller_identity_not_verified");
                return Failure();
            }
            var expires=DateTimeOffset.UtcNow.AddSeconds(seconds-30);
            var grant=Seal(JsonSerializer.Serialize(new LiveGrant(access!,seller!,expires.ToUnixTimeSeconds(),true)),Associated(clinic,seller!));
            var result=OnboardingReady?await OnboardingRpc(ctx,clinic,"stage",seller,grant,expires):await OwnerRpc(ctx,clinic,"connect",seller:seller,seal:grant,expires:expires);
            logger.LogInformation("M14 OAuth diagnostic: grant_store status={StatusCode} valid_response={ValidResponse}",
                (result as IStatusCodeHttpResult)?.StatusCode,Obj(result,out _));
            return result;
        }
        catch(Exception e) when(Expected(e))
        {
            logger.LogWarning("M14 OAuth diagnostic: exchange_exception kind={ExceptionKind} provider_status={ProviderStatus}",
                e.GetType().Name,e is HttpRequestException http?(int?)http.StatusCode:null);
            return Failure();
        }
    }
    private static bool Expected(Exception e)=>e is HttpRequestException or TaskCanceledException or JsonException or CryptographicException or FormatException or ArgumentException or InvalidOperationException or OverflowException or KeyNotFoundException;
    private async Task<JsonElement> Send(HttpRequestMessage req,CancellationToken ct)
    {
        var isOrder=req.RequestUri?.AbsolutePath is string path && (path=="/v1/orders"||path.StartsWith("/v1/orders/",StringComparison.Ordinal));
        // Production requests never carry x-test-token.
        using var response=await clients.CreateClient("mercado-pago").SendAsync(req,ct);
        if(isOrder&&!response.IsSuccessStatusCode)
        {
            // Provider values are untrusted. Log only a fixed allowlist of API codes
            // and the credential family; never log a body, token or unknown string.
            var code="other";var fields="none";
            try
            {
                using var error=JsonDocument.Parse(await response.Content.ReadAsStreamAsync(ct));
                var root=error.RootElement;
                var candidates=new List<string?>();
                if(root.ValueKind==JsonValueKind.Object)
                {
                    var raw=root.GetRawText();
                    fields=string.Join(",",new[]{"external_code","external_reference","expiration_time","marketplace_fee","total_amount","payer","email","auto_return","success_url","config","items","capture_mode","processing_mode"}.Where(field=>raw.Contains(field,StringComparison.OrdinalIgnoreCase)));
                    if(fields.Length==0)fields="none";
                    candidates.Add(Str(root,"error"));candidates.Add(Str(root,"code"));
                    if(root.TryGetProperty("errors",out var errors)&&errors.ValueKind==JsonValueKind.Array)
                        foreach(var item in errors.EnumerateArray().Take(10))
                            if(item.ValueKind==JsonValueKind.Object)candidates.Add(Str(item,"code"));
                }
                code=candidates.FirstOrDefault(x=>x is "invalid_credentials" or "empty_required_header" or "invalid_token" or "unauthorized" or "unauthorized_payer_token" or "forbidden" or "invalid_order_type" or "invalid_properties" or "idempotency_key_already_used" or "required_properties" or "unsupported_properties" or "property_value" or "property_type" or "invalid_email_for_sandbox" or "invalid_total_amount" or "order_items_total_amount_mismatch" or "invalid_header_value" or "minimum_items" or "maximum_items" or "bad_request")??"other";
            }
            catch(JsonException){}
            var token=req.Headers.Authorization?.Parameter;
            var family=token?.StartsWith("APP_USR-",StringComparison.Ordinal)==true?"app_usr":token?.StartsWith("TEST-",StringComparison.Ordinal)==true?"test":"other";
            logger.LogWarning("M14 Orders diagnostic: provider_status={ProviderStatus} code={Code} token_family={TokenFamily} fields={Fields}",(int)response.StatusCode,code,family,fields);
        }
        response.EnsureSuccessStatusCode();
        using var doc=JsonDocument.Parse(await response.Content.ReadAsStreamAsync(ct));return doc.RootElement.Clone();
    }
    private static bool LiveOrderId(string? id)=>id is not null&&Regex.IsMatch(id,@"\AORD(?!TST)[A-Z0-9]{26}\z",RegexOptions.CultureInvariant);
    private static string Money(long cents)=>(cents/100m).ToString("0.00",CultureInfo.InvariantCulture);
    private static long? Cents(JsonElement j,string name)
    {
        if(!j.TryGetProperty(name,out var value)||value.ValueKind!=JsonValueKind.String)return null;
        var raw=value.GetString();
        if(raw is null||!Regex.IsMatch(raw,@"\A[0-9]{1,9}(\.[0-9]{1,2})?\z")||
            !decimal.TryParse(raw,NumberStyles.AllowDecimalPoint,CultureInfo.InvariantCulture,out var amount))return null;
        return (long)(amount*100m);
    }
    // Missing marketplace_fee is expected only for an order sent without split.
    // The immutable SQL snapshot still rejects a missing/nonmatching positive fee.
    private static long? ProviderFee(JsonElement j)=>j.TryGetProperty("marketplace_fee",out _)?Cents(j,"marketplace_fee"):0L;
    // Reject the sandbox prefix and any explicit non-live mode.
    private bool VerifiedOrder(JsonElement j,string id,string seller)
    {
        if(!LiveOrderId(id)||Str(j,"id")!=id||NumericId(j,"user_id")!=seller||Str(j,"type")!="online"||
            Str(j,"processing_mode")!="manual"||Str(j,"currency")!="ARS"||Str(j,"country_code")!="ARG"||
            (j.TryGetProperty("live_mode",out var mode)&&mode.ValueKind!=JsonValueKind.True))return false;
        return j.TryGetProperty("integration_data",out var data)&&data.ValueKind==JsonValueKind.Object&&
            Str(data,"application_id")==ClientId;
    }
    public static bool ValidCheckout(string? url,string? expectedId=null)
    {
        if(url is null||url.Length>1500||!Uri.TryCreate(url,UriKind.Absolute,out var uri)||uri.Scheme!="https"||
          !uri.IsDefaultPort||uri.UserInfo!=""||uri.Fragment!=""||
          uri.Host is not ("www.mercadopago.com" or "www.mercadopago.com.ar" or "mercadopago.com" or "mercadopago.com.ar")||
          uri.AbsolutePath!="/checkout/v1/redirect")return false;
        var q=QueryHelpers.ParseQuery(uri.Query);
        return q.TryGetValue("order_id",out var ids)&&ids.Count==1&&LiveOrderId(ids[0])&&(expectedId is null||expectedId==ids[0]);
    }
    // Return a new projection; never forward an RPC object containing a credential or a claim.
    private static IResult PublicOrder(JsonElement j)
    {
        var status=Str(j,"status");if(status is not ("unpaid" or "checkout" or "creating" or "processing" or "approved" or "review" or "expired"))return Failure();
        var url=Str(j,"url");
        return Results.Ok(new {status,amountCents=j.TryGetProperty("amountCents",out var amount)&&amount.ValueKind==JsonValueKind.Number&&amount.TryGetInt64(out var cents)?(long?)cents:null,
            available=j.TryGetProperty("available",out var av)&&av.ValueKind==JsonValueKind.True,
            expiresAt=Str(j,"expiresAt"),url=ValidCheckout(url)?url:null});
    }
    public async Task<IResult> Status(HttpContext ctx,Guid clinic,Guid appointment)
    {
        if(!Available(ctx,clinic))return Unavailable();
        var r=await Order(ctx,clinic,appointment,"status");return Obj(r,out var j)?PublicOrder(j):r;
    }
    // Explicit, authorized reconciliation. The browser cannot supply provider IDs,
    // prices, seller credentials or statuses. Resolve the order through the scoped RPC.
    public async Task<IResult> Refresh(HttpContext ctx,Guid clinic,Guid appointment)
    {
        if(!Available(ctx,clinic))return Unavailable();
        var local=await Order(ctx,clinic,appointment,"status");
        if(!Obj(local,out var item))return local;
        var providerId=Str(item,"providerOrderId");
        if(providerId is null)return PublicOrder(item);
        if(!LiveOrderId(providerId)||!Guid.TryParse(Str(item,"id"),out var reference))return Failure();
        try
        {
            var recorded=await FetchAndRecord(providerId,ctx.RequestAborted,"reconcile",reference);
            if(!Obj(recorded,out _))return Failure();
            var updated=await Order(ctx,clinic,appointment,"status");
            return Obj(updated,out var result)?PublicOrder(result):updated;
        }
        catch(Exception e) when(Expected(e)){return Failure();}
    }
    public async Task<IResult> Checkout(HttpContext ctx,Guid clinic,Guid appointment,long expected)
    {
        if(!Available(ctx,clinic)||TenantHost.Slug(ctx) is null)return Unavailable(); // the family must use its canonical portal
        var payerEmail=ctx.User.FindFirstValue(ClaimTypes.Email);
        if(string.IsNullOrWhiteSpace(payerEmail)||payerEmail.EndsWith("@testuser.com",StringComparison.OrdinalIgnoreCase))return Results.BadRequest();
        var claimed=await Order(ctx,clinic,appointment,"claim",expected:expected);if(!Obj(claimed,out var order))return claimed;
        if(!Guid.TryParse(Str(order,"claim"),out var orderId))return PublicOrder(order);
        try
        {
            var grant=Grant(order,clinic);
            if(!await VerifyRealSeller(grant.AccessToken,grant.Seller,ctx.RequestAborted))return Failure();
            var price=order.GetProperty("amountCents").GetInt64();var fee=order.GetProperty("feeCents").GetInt64();
            var expires=order.GetProperty("expiresAt").GetDateTimeOffset();
            if(price is <100 or >100000||fee<0||fee>price||expires<=DateTimeOffset.UtcNow)return Failure();
            var back=Origin+"/v/"+TenantHost.Slug(ctx)+"/?paymentLive=return";
            // Only payer email is sent, never animal or clinical details.
            var minutes=(int)Math.Floor((expires-DateTimeOffset.UtcNow).TotalMinutes);
            if(minutes<1||minutes>20)return Failure();
            using var req=new HttpRequestMessage(HttpMethod.Post,ProviderBase+"/v1/orders"){Content=JsonContent.Create(new {
                type="online",processing_mode="manual",capture_mode="automatic_async",
                total_amount=Money(price),marketplace_fee=fee==0?null:Money(fee),external_reference=orderId.ToString("D"),
                payer=new {email=payerEmail},expiration_time="PT"+minutes.ToString(CultureInfo.InvariantCulture)+"M",
                // The optional item external_code is limited to 30 characters; the order UUID
                // remains in external_reference and X-Idempotency-Key instead.
                items=new[]{new {title="Consulta veterinaria",quantity=1,unit_price=Money(price)}},
                config=new {online=new {success_url=back,failure_url=back,pending_url=back,auto_return="all"}}},options:new JsonSerializerOptions(JsonSerializerDefaults.Web){DefaultIgnoreCondition=System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull})};
            req.Headers.Authorization=new AuthenticationHeaderValue("Bearer",grant.AccessToken);
            req.Headers.Add("X-Idempotency-Key",orderId.ToString("D"));
            var j=await Send(req,ctx.RequestAborted);var providerOrder=Str(j,"id");var url=Str(j,"checkout_url");
            if(providerOrder is null||!VerifiedOrder(j,providerOrder,grant.Seller)||!ValidCheckout(url,providerOrder)||
                Str(j,"external_reference")!=orderId.ToString("D")||Cents(j,"total_amount")!=price||ProviderFee(j)!=fee||
                Str(j,"status")!="created")return Failure();
            var published=await Order(ctx,clinic,appointment,"publish",orderId,providerOrder,url);
            return Obj(published,out var item)?PublicOrder(item):published;
        }
        // A lost response does not create another checkout. Leave the immutable claim for review.
        catch(Exception e) when(Expected(e)){return Failure();}
    }
    public static bool ValidSignature(string id,string requestId,string signature,string secret,DateTimeOffset now)
    {
        if(!LiveOrderId(id.ToUpperInvariant())||requestId.Length is <1 or >200||requestId.Contains(';')||signature.Length>500)return false;
        var fields=signature.Split(',').Select(x=>x.Trim().Split('=',2)).ToArray();
        if(fields.Count(x=>x.Length==2&&x[0]=="ts")!=1||fields.Count(x=>x.Length==2&&x[0]=="v1")!=1)return false;
        var ts=fields.Single(x=>x.Length==2&&x[0]=="ts")[1];var v1=fields.Single(x=>x.Length==2&&x[0]=="v1")[1];
        if(!Regex.IsMatch(ts,@"\A[0-9]{10,13}\z")||!long.TryParse(ts,out var stamp)||!Regex.IsMatch(v1,@"\A[0-9a-fA-F]{64}\z"))return false;
        var seconds=ts.Length==13?stamp/1000:stamp;
        if(Math.Abs(now.ToUnixTimeSeconds()-seconds)>600)return false;
        var expected=Convert.FromHexString(v1);var key=Encoding.UTF8.GetBytes(secret);
        // Alphanumeric IDs may be normalized by the provider before signing.
        var normalized=HMACSHA256.HashData(key,Encoding.UTF8.GetBytes($"id:{id.ToLowerInvariant()};request-id:{requestId};ts:{ts};"));
        var exact=HMACSHA256.HashData(key,Encoding.UTF8.GetBytes($"id:{id};request-id:{requestId};ts:{ts};"));
        return CryptographicOperations.FixedTimeEquals(normalized,expected)|CryptographicOperations.FixedTimeEquals(exact,expected);
    }
    private async Task<IResult> Event(string action,CancellationToken ct,Guid? order=null,string? seller=null,string? providerOrder=null,long? amount=null,
        long? fee=null,long? paid=null,string? currency=null,string? status=null,DateTimeOffset? updated=null)
    {
        var settings=PublicAuthSettings.From(cfg,env.IsDevelopment());if(settings is null)return Unavailable();
        using var req=new HttpRequestMessage(HttpMethod.Post,settings.Url+"/rest/v1/rpc/m14_live_event"){Content=JsonContent.Create(new {
            p_clinic_id=Pilot,p_proof=Proof,p_action=action,p_order_id=order,p_seller=seller,p_provider_order=providerOrder,p_amount_cents=amount,p_fee_cents=fee,p_paid_cents=paid,
            p_currency=currency,p_status=status,p_updated=updated})};
        req.Headers.Add("apikey",settings.PublishableKey);
        using var res=await clients.CreateClient("supabase").SendAsync(req,ct);
        if(!res.IsSuccessStatusCode)return Failure();
        using var doc=JsonDocument.Parse(await res.Content.ReadAsStreamAsync(ct));
        return doc.RootElement.ValueKind==JsonValueKind.Object?Results.Ok(doc.RootElement.Clone()):Results.NotFound();
    }
    public async Task<IResult> Webhook(HttpContext ctx)
    {
        if(!Ready||!Canonical(ctx)||TenantHost.Slug(ctx) is not null)return Results.NotFound();
        var q=ctx.Request.Query;var id=q["data.id"].ToString();
        if(q["data.id"].Count!=1||ctx.Request.Headers["x-request-id"].Count!=1||ctx.Request.Headers["x-signature"].Count!=1||
            !ValidSignature(id,ctx.Request.Headers["x-request-id"].ToString(),ctx.Request.Headers["x-signature"].ToString(),Secret!,DateTimeOffset.UtcNow))return Results.Unauthorized();
        if(q["type"]!="order"&&q["type"]!="orders_v2")return Results.Ok();
        id=id.ToUpperInvariant();
        try
        {
            var recorded=await FetchAndRecord(id,ctx.RequestAborted,"record");
            if(Obj(recorded,out _))return Results.Ok();
            return recorded is IStatusCodeHttpResult result&&result.StatusCode==404?Results.Ok():Failure();
        }
        catch(Exception e) when(Expected(e)){return Failure();}
    }
    // Shared verification for signed webhooks and authorized reconciliation.
    private async Task<IResult> FetchAndRecord(string id,CancellationToken ct,string source,Guid? expectedReference=null)
    {
        if(!LiveOrderId(id)||source is not ("record" or "reconcile"))return Failure();
        var rpc=await Event("grant",ct);
        if(!Obj(rpc,out var grantItem))return rpc is IStatusCodeHttpResult st&&st.StatusCode==404?Results.NotFound():Failure();
        var grant=Grant(grantItem,Pilot!.Value);
        using var req=new HttpRequestMessage(HttpMethod.Get,ProviderBase+"/v1/orders/"+id);
        req.Headers.Authorization=new AuthenticationHeaderValue("Bearer",grant.AccessToken);
        var j=await Send(req,ct);
        var status=Str(j,"status");var detail=Str(j,"status_detail");
        var identity=VerifiedOrder(j,id,grant.Seller);
        var referenceValid=Guid.TryParse(Str(j,"external_reference"),out var reference)&&(!expectedReference.HasValue||reference==expectedReference.Value);
        var amountValue=Cents(j,"total_amount");var feeValue=ProviderFee(j);var paidValue=Cents(j,"total_paid_amount");
        var updated=DateTimeOffset.TryParse(Str(j,"last_updated_date"),CultureInfo.InvariantCulture,DateTimeStyles.None,out var date);
        // Unprocessed and terminal unpaid orders can omit total_paid_amount.
        // Only accept omission if there are no payment transactions.
        // Never infer an approved payment, or a zero amount when payments exist.
        bool noPayments=!j.TryGetProperty("transactions",out var tx)||tx.ValueKind==JsonValueKind.Null||
            (tx.ValueKind==JsonValueKind.Object&&(!tx.TryGetProperty("payments",out var ps)||ps.ValueKind==JsonValueKind.Null||
            (ps.ValueKind==JsonValueKind.Array&&ps.GetArrayLength()==0)));
        if((status is "created" or "canceled" or "expired" or "failed")&&noPayments&&(!j.TryGetProperty("total_paid_amount",out var pd)||pd.ValueKind==JsonValueKind.Null))
            paidValue=0;
        var diagnosticStatus=status is "created" or "processed" or "processing" or "action_required" or "failed" or "canceled" or "expired" or "refunded" or "charged_back"?status:"unknown";
        if(!identity||!referenceValid||amountValue is not long amount||amount is <100 or >100000||
            feeValue is not long fee||fee<0||fee>amount||paidValue is not long paid||!updated)
        {
            // Fixed booleans and allowlisted status only; never output payment body,
            // payer, seller, account IDs, raw timestamps, credentials or amounts.
            logger.LogWarning("M14 order check: status={Status} identity_ok={Identity} reference_ok={Reference} amount_present={Amount} fee_present={Fee} paid_present={Paid} date_ok={Date}",
                diagnosticStatus,identity,referenceValid,amountValue.HasValue,feeValue.HasValue,paidValue.HasValue,updated);
            return Failure();
        }
        var mapped=status switch {
            "created"=>"created",
            "processed" when detail=="accredited"&&paid==amount=>"approved",
            "processed"=>"review",
            "processing" or "action_required"=>"processing",
            "failed" or "canceled" or "expired"=>"expired",
            "refunded" or "charged_back"=>"review",
            _=>null};
        if(mapped is null)return Failure();
        // For any terminal or ambiguous state with funds, flag review instead of reopening checkout.
        if((mapped is "expired" or "created")&&paid>0)mapped="review";
        var recorded=await Event(source,ct,reference,grant.Seller,id,amount,fee,paid,"ARS",mapped,date);
        logger.LogInformation("M14 verified payment status: source={Source} state={State} persisted={Persisted}",source,mapped,Obj(recorded,out _));
        return recorded;
    }

}
