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

public static class PaymentEndpoints
{
    public static void MapPaymentEndpoints(this WebApplication app)
    {
        var clinic = app.MapGroup("/api/clinics/{clinicId:guid}/payments").RequireAuthorization();
        clinic.MapGet("/availability", (Guid clinicId,HttpContext ctx,PaymentGateway mp) => Results.Ok(new {enabled=mp.Available(ctx,clinicId)}));
        clinic.MapGet("/settings", (Guid clinicId,HttpContext ctx,PaymentGateway mp) => mp.Owner(ctx,clinicId,"status"));
        clinic.MapPut("/settings", (Guid clinicId,PriceInput input,HttpContext ctx,PaymentGateway mp) =>
            input.PriceCents is >=100 and <=100000000 ? mp.Owner(ctx,clinicId,"price",input.PriceCents) : Task.FromResult<IResult>(Results.BadRequest()));
        clinic.MapPost("/connection/start", (Guid clinicId,HttpContext ctx,PaymentGateway mp) => mp.Start(ctx,clinicId));
        clinic.MapPost("/connection/finish", (Guid clinicId,PaymentOAuthInput input,HttpContext ctx,PaymentGateway mp) => mp.Finish(ctx,clinicId,input));
        clinic.MapGet("/appointments/{appointmentId:guid}", (Guid clinicId,Guid appointmentId,HttpContext ctx,PaymentGateway mp) => mp.Status(ctx,clinicId,appointmentId));
        clinic.MapPost("/appointments/{appointmentId:guid}/checkout", (Guid clinicId,Guid appointmentId,PriceInput input,HttpContext ctx,PaymentGateway mp) => input.PriceCents is >=100 and <=100000000 ? mp.Checkout(ctx,clinicId,appointmentId,input.PriceCents.Value) : Task.FromResult<IResult>(Results.BadRequest()));
        app.MapGet("/api/payments/mercadopago/callback", (HttpContext ctx,PaymentGateway mp,string? code,string? state,string? error) => mp.Callback(ctx,code,state,error)).AllowAnonymous();
        app.MapPost("/api/payments/mercadopago/webhook", (HttpContext ctx,PaymentGateway mp) => mp.Webhook(ctx)).AllowAnonymous();
    }
}
public sealed record PriceInput(long? PriceCents);
public sealed record PaymentOAuthInput(string? Code,string? State);
public sealed record PaymentState(Guid User,Guid Clinic,long Expires,string Verifier,string ReturnPath);
public sealed record TestGrant(string AccessToken,string Seller,long ExpiresAt);

public sealed class PaymentGateway(AccountGateway db,IHttpClientFactory clients,IConfiguration cfg,IWebHostEnvironment env)
{
    private const string CallbackPath="/api/payments/mercadopago/callback";
    private const string WebhookPath="/api/payments/mercadopago/webhook";
    private const string ApiBase="https://api.mercadopago.com";
    private string ProviderBase => env.IsDevelopment() && Uri.TryCreate(cfg["Payments:DevelopmentApiBase"],UriKind.Absolute,out var uri)
        && uri.Scheme=="http" && uri.IsLoopback && uri.AbsolutePath=="/" && uri.UserInfo=="" && uri.Query=="" && uri.Fragment==""
        ? uri.GetLeftPart(UriPartial.Authority) : ApiBase;
    private Guid? Pilot => Guid.TryParse(cfg["Payments:TestClinicId"],out var id)&&id!=Guid.Empty?id:null;
    private string? Origin => Uri.TryCreate(cfg["Payments:Origin"],UriKind.Absolute,out var u)&&u.Scheme=="https"&&u.AbsolutePath=="/"&&u.UserInfo==""&&u.Query==""&&u.Fragment==""
        ? u.GetLeftPart(UriPartial.Authority):null;
    private string? Proof=>cfg["Payments:BackendProof"];
    private string? Secret=>cfg["Payments:WebhookSecret"];
    private string? ClientId=>cfg["Payments:ClientId"];
    private string? ClientSecret=>cfg["Payments:ClientSecret"];
    private byte[]? Key {get {try{var k=Convert.FromBase64String(cfg["Payments:EncryptionKey"]??"");return k.Length==32?k:null;}catch(FormatException){return null;}}}
    // This module cannot switch to production via configuration.
    private bool Ready=>cfg["Payments:Mode"]=="test"&&Pilot.HasValue&&Origin is not null&&Proof is {Length:>=40 and <=128}
        &&Secret is {Length:>=20 and <=512}&&Key is not null&&!string.IsNullOrWhiteSpace(ClientId)&&!string.IsNullOrWhiteSpace(ClientSecret);
    private bool Canonical(HttpContext ctx)=>Origin is not null&&string.Equals(ctx.Request.Host.Value,new Uri(Origin).Authority,StringComparison.OrdinalIgnoreCase);
    public bool Available(HttpContext ctx,Guid clinic)=>Ready&&Pilot==clinic&&Canonical(ctx);
    private static IResult Unavailable()=>Results.Problem("Piloto de pagos no habilitado.",statusCode:503);
    private static IResult Failure()=>Results.Problem("No pudimos completar la operación de prueba. Actualizá el estado antes de reintentar.",statusCode:503);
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
    private static string Associated(Guid cid,string seller)=>"m11-test-grant:"+cid.ToString("D")+":"+seller;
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
    private TestGrant Grant(JsonElement j,Guid cid)
    {
        var seller=Str(j,"sellerId")??throw new JsonException();var envelope=Str(j,"sealedGrant")??throw new JsonException();
        var g=JsonSerializer.Deserialize<TestGrant>(Open(envelope,Associated(cid,seller)))??throw new JsonException();
        if(g.Seller!=seller||g.ExpiresAt<=DateTimeOffset.UtcNow.ToUnixTimeSeconds()||string.IsNullOrWhiteSpace(g.AccessToken))throw new CryptographicException();
        return g;
    }
    private Task<IResult> OwnerRpc(HttpContext ctx,Guid cid,string action,long? price=null,string? seller=null,string? seal=null,DateTimeOffset? expires=null)=>
        db.Call(ctx,"m11_test_owner",new {p_clinic_id=cid,p_action=action,p_proof=Proof,p_price_cents=price,p_seller=seller,p_sealed=seal,p_expires=expires},"object");
    public Task<IResult> Owner(HttpContext ctx,Guid clinic,string action,long? price=null)=>
        Available(ctx,clinic)?OwnerRpc(ctx,clinic,action,price):Task.FromResult(Unavailable());
    private Task<IResult> Order(HttpContext ctx,Guid cid,Guid aid,string action,Guid? order=null,string? preference=null,string? url=null,long? expected=null)=>
        db.Call(ctx,"m11_test_order",new {p_clinic_id=cid,p_appointment_id=aid,p_action=action,p_proof=Proof,p_order_id=order,p_preference=preference,p_url=url,p_expected_cents=expected},"object");
    public async Task<IResult> Start(HttpContext ctx,Guid clinic)
    {
        if(!Available(ctx,clinic))return Unavailable();
        var auth=await OwnerRpc(ctx,clinic,"status");if(!Obj(auth,out _))return auth;
        var path=TenantHost.Slug(ctx) is string slug?"/v/"+slug+"/":"/";
        var verifier=WebEncoders.Base64UrlEncode(RandomNumberGenerator.GetBytes(32));
        var state=Seal(JsonSerializer.Serialize(new PaymentState(User(ctx),clinic,DateTimeOffset.UtcNow.AddMinutes(10).ToUnixTimeSeconds(),verifier,path)),"m11-test-oauth");
        var url=QueryHelpers.AddQueryString("https://auth.mercadopago.com.ar/authorization",new Dictionary<string,string?>{
            ["client_id"]=ClientId,["response_type"]="code",["platform_id"]="mp",["redirect_uri"]=Origin+CallbackPath,
            ["state"]=state,["code_challenge"]=WebEncoders.Base64UrlEncode(SHA256.HashData(Encoding.ASCII.GetBytes(verifier))),["code_challenge_method"]="S256"});
        return Results.Ok(new {url,state});
    }
    private PaymentState? State(string? state)
    {
        if(state is null||state.Length is <40 or >4096)return null;
        try{var s=JsonSerializer.Deserialize<PaymentState>(Open(state,"m11-test-oauth"));
            return s is not null&&s.Clinic==Pilot&&s.Expires>DateTimeOffset.UtcNow.ToUnixTimeSeconds()&&ValidPath(s.ReturnPath)?s:null;}
        catch(Exception e) when(e is CryptographicException or FormatException or JsonException or ArgumentException){return null;}
    }
    public IResult Callback(HttpContext ctx,string? code,string? state,string? error)
    {
        if(!Ready||!Canonical(ctx)||TenantHost.Slug(ctx) is not null)return Results.NotFound();
        ctx.Response.Headers["Referrer-Policy"]="no-referrer";
        var s=State(state);if(s is null)return Results.BadRequest();
        if(!string.IsNullOrEmpty(error)||code is null||code.Length is <1 or >2048)return Results.Redirect(Origin+s.ReturnPath+"#mp_error=1");
        return Results.Redirect(Origin+s.ReturnPath+"#mp_code="+Uri.EscapeDataString(code)+"&mp_state="+Uri.EscapeDataString(state!));
    }
    public async Task<IResult> Finish(HttpContext ctx,Guid clinic,PaymentOAuthInput input)
    {
        if(!Available(ctx,clinic))return Unavailable();
        var s=State(input.State);
        var path=TenantHost.Slug(ctx) is string slug?"/v/"+slug+"/":"/";
        if(s is null||s.User!=User(ctx)||s.Clinic!=clinic||s.ReturnPath!=path||input.Code is null||input.Code.Length is <1 or >2048)return Results.BadRequest();
        var auth=await OwnerRpc(ctx,clinic,"status");if(!Obj(auth,out _))return auth;
        try
        {
            using var req=new HttpRequestMessage(HttpMethod.Post,ProviderBase+"/oauth/token"){Content=JsonContent.Create(new {
                client_id=ClientId,client_secret=ClientSecret,grant_type="authorization_code",code=input.Code,redirect_uri=Origin+CallbackPath,code_verifier=s.Verifier,test_token="true"})};
            var j=await Send(req,ctx.RequestAborted);
            var seller=NumericId(j,"user_id");var access=Str(j,"access_token");
            // Reject production credentials or ambiguous mode even when provider says success.
            if(!False(j,"live_mode")||seller is null||access is null||access.Length is <10 or >4096||
                !j.TryGetProperty("expires_in",out var duration)||!duration.TryGetInt64(out var seconds)||seconds<60||seconds>31536000)return Failure();
            var expires=DateTimeOffset.UtcNow.AddSeconds(seconds-30);
            var grant=Seal(JsonSerializer.Serialize(new TestGrant(access,seller,expires.ToUnixTimeSeconds())),Associated(clinic,seller));
            return await OwnerRpc(ctx,clinic,"connect",seller:seller,seal:grant,expires:expires);
        }
        catch(Exception e) when(Expected(e)){return Failure();}
    }
    private static bool Expected(Exception e)=>e is HttpRequestException or TaskCanceledException or JsonException or CryptographicException or FormatException or ArgumentException or InvalidOperationException or OverflowException or KeyNotFoundException;
    private async Task<JsonElement> Send(HttpRequestMessage req,CancellationToken ct)
    {
        using var response=await clients.CreateClient("mercado-pago").SendAsync(req,ct);response.EnsureSuccessStatusCode();
        using var doc=JsonDocument.Parse(await response.Content.ReadAsStreamAsync(ct));return doc.RootElement.Clone();
    }
    public static bool ValidCheckout(string? url)=>url is not null&&url.Length<=1500&&Uri.TryCreate(url,UriKind.Absolute,out var uri)&&
      uri.Scheme=="https"&&uri.IsDefaultPort&&uri.UserInfo==""&&uri.Fragment==""&&(uri.Host is "www.mercadopago.com" or "www.mercadopago.com.ar" or "mercadopago.com" or "mercadopago.com.ar")
      &&uri.AbsolutePath.StartsWith("/mla/checkout/",StringComparison.Ordinal);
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
    public async Task<IResult> Checkout(HttpContext ctx,Guid clinic,Guid appointment,long expected)
    {
        if(!Available(ctx,clinic)||TenantHost.Slug(ctx) is null)return Unavailable(); // the family must use its canonical portal
        var claimed=await Order(ctx,clinic,appointment,"claim",expected:expected);if(!Obj(claimed,out var order))return claimed;
        if(!Guid.TryParse(Str(order,"claim"),out var orderId))return PublicOrder(order);
        try
        {
            var grant=Grant(order,clinic);
            var price=order.GetProperty("amountCents").GetInt64();var fee=order.GetProperty("feeCents").GetInt64();
            var expires=order.GetProperty("expiresAt").GetDateTimeOffset();
            if(price is <100 or >100000000||fee<0||fee>price||expires<=DateTimeOffset.UtcNow)return Failure();
            var back=Origin+"/v/"+TenantHost.Slug(ctx)+"/?paymentTest=return";
            // No pet, contact, clinical notes or identity is sent to the provider.
            using var req=new HttpRequestMessage(HttpMethod.Post,ProviderBase+"/checkout/preferences"){Content=JsonContent.Create(new {
                items=new[]{new {id=orderId.ToString("D"),title="Consulta veterinaria - PRUEBA",quantity=1,currency_id="ARS",unit_price=price/100m}},
                marketplace_fee=fee/100m,external_reference=orderId.ToString("D"),notification_url=Origin+WebhookPath,
                back_urls=new {success=back,failure=back,pending=back},expires=true,
                expiration_date_from=DateTimeOffset.UtcNow.ToString("O"),expiration_date_to=expires.ToString("O")})};
            req.Headers.Authorization=new AuthenticationHeaderValue("Bearer",grant.AccessToken);
            req.Headers.Add("X-Idempotency-Key",orderId.ToString("D"));
            var j=await Send(req,ctx.RequestAborted);var pref=Str(j,"id");var url=Str(j,"init_point");
            if(pref is null||pref.Length is <1 or >150||!ValidCheckout(url)||NumericId(j,"collector_id")!=grant.Seller)return Failure();
            var published=await Order(ctx,clinic,appointment,"publish",orderId,pref,url);
            return Obj(published,out var item)?PublicOrder(item):published;
        }
        // A lost response does not create another checkout. Leave the immutable claim for review.
        catch(Exception e) when(Expected(e)){return Failure();}
    }
    public static bool ValidSignature(string id,string requestId,string signature,string secret,DateTimeOffset now)
    {
        if(!Regex.IsMatch(id,@"\A[0-9]{1,20}\z")||requestId.Length is <1 or >200||requestId.Contains(';')||signature.Length>500)return false;
        var fields=signature.Split(',').Select(x=>x.Trim().Split('=',2)).ToArray();
        if(fields.Count(x=>x.Length==2&&x[0]=="ts")!=1||fields.Count(x=>x.Length==2&&x[0]=="v1")!=1)return false;
        var ts=fields.Single(x=>x.Length==2&&x[0]=="ts")[1];var v1=fields.Single(x=>x.Length==2&&x[0]=="v1")[1];
        if(!Regex.IsMatch(ts,@"\A[0-9]{10,13}\z")||!long.TryParse(ts,out var stamp)||!Regex.IsMatch(v1,@"\A[0-9a-fA-F]{64}\z"))return false;
        var seconds=ts.Length==13?stamp/1000:stamp;
        if(Math.Abs(now.ToUnixTimeSeconds()-seconds)>600)return false;
        var actual=HMACSHA256.HashData(Encoding.UTF8.GetBytes(secret),Encoding.UTF8.GetBytes($"id:{id};request-id:{requestId};ts:{ts};"));
        return CryptographicOperations.FixedTimeEquals(actual,Convert.FromHexString(v1));
    }
    private async Task<IResult> Event(string action,CancellationToken ct,Guid? order=null,string? seller=null,string? payment=null,long? amount=null,
        string? currency=null,bool? live=null,string? status=null,DateTimeOffset? updated=null)
    {
        var settings=PublicAuthSettings.From(cfg,env.IsDevelopment());if(settings is null)return Unavailable();
        using var req=new HttpRequestMessage(HttpMethod.Post,settings.Url+"/rest/v1/rpc/m11_test_event"){Content=JsonContent.Create(new {
            p_clinic_id=Pilot,p_proof=Proof,p_action=action,p_order_id=order,p_seller=seller,p_payment_id=payment,p_amount_cents=amount,
            p_currency=currency,p_live=live,p_status=status,p_updated=updated})};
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
        if(q["type"]!="payment")return Results.Ok();
        try
        {
            var rpc=await Event("grant",ctx.RequestAborted);if(!Obj(rpc,out var grantItem))return rpc is IStatusCodeHttpResult st&&st.StatusCode==404?Results.Ok():Failure();
            var grant=Grant(grantItem,Pilot!.Value);
            using var req=new HttpRequestMessage(HttpMethod.Get,ProviderBase+"/v1/payments/"+id);
            req.Headers.Authorization=new AuthenticationHeaderValue("Bearer",grant.AccessToken);
            var j=await Send(req,ctx.RequestAborted);
            var amount=j.GetProperty("transaction_amount").GetDecimal();var status=Str(j,"status");
            if(!False(j,"live_mode")||NumericId(j,"id")!=id||NumericId(j,"collector_id")!=grant.Seller||Str(j,"currency_id")!="ARS"||
                !Guid.TryParse(Str(j,"external_reference"),out var reference)||amount<1||amount>1000000||amount*100!=decimal.Truncate(amount*100)||
                status is not ("pending" or "in_process" or "authorized" or "approved" or "rejected" or "cancelled" or "refunded" or "charged_back")
                ||!DateTimeOffset.TryParse(Str(j,"date_last_updated"),out var date))return Results.Ok();
            var recorded=await Event("record",ctx.RequestAborted,reference,grant.Seller,id,(long)(amount*100),"ARS",false,status,date);
            if(Obj(recorded,out _))return Results.Ok();
            return recorded is IStatusCodeHttpResult result&&result.StatusCode==404?Results.Ok():Failure();
        }
        catch(Exception e) when(Expected(e)){return Failure();}
    }
}
