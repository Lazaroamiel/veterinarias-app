"use client";
import { useEffect, useState, type FormEvent } from "react";
import { CreditCard } from "lucide-react";
import { platformRequest as request } from "../lib/platform-api";

const base=(id:string)=>"/api/clinics/"+id+"/live-payments";
const money=(c:number)=>new Intl.NumberFormat("es-AR",{style:"currency",currency:"ARS"}).format(c/100);
const message=(e:unknown)=>e instanceof Error?e.message:"Operación no disponible.";
type Settings={connected:boolean;priceCents:number|null;feeBps:number;paymentEnabled?:boolean;approvalPending?:boolean;approved?:boolean;sellerId?:string|null};
type Order={status:"unpaid"|"creating"|"checkout"|"processing"|"approved"|"review"|"expired";amountCents:number|null;available:boolean;url:string|null;expiresAt:string|null};
const statuses:Record<Order["status"],string>={unpaid:"Sin pago real",creating:"Orden en revisión",checkout:"Pendiente de pago real",processing:"Procesando pago real",approved:"Pago real aprobado",review:"Requiere revisión",expired:"Orden cerrada o vencida"};
export function useLivePayments(token:string,cid:string){
  const [enabled,setEnabled]=useState({enabled:false,paymentsEnabled:false});
  useEffect(()=>{
    const c=new AbortController();setEnabled({enabled:false,paymentsEnabled:false});
    if(cid)request<{enabled:boolean;paymentsEnabled?:boolean}>(token,base(cid)+"/availability","GET",undefined,c.signal)
      .then(x=>{if(!c.signal.aborted)setEnabled({enabled:x.enabled===true,paymentsEnabled:x.enabled===true&&x.paymentsEnabled!==false})}).catch(()=>{});
    return()=>c.abort();
  },[token,cid]);
  return enabled;
}
type HistoryRow={id:string;appointmentId:string;createdAt:string;amountCents:number;feeCents:number;status:Order["status"];providerOrderId:string|null;providerStatus:string|null;providerUpdatedAt:string|null;lastWebhookAt:string|null};
type History={orders:HistoryRow[];hasMore:boolean};
const dateTime=(value:string)=>new Date(value).toLocaleString("es-AR",{dateStyle:"short",timeStyle:"short",timeZone:"America/Argentina/Buenos_Aires"});
function LivePaymentHistory({token,clinicId}:{token:string;clinicId:string}){
  const [history,setHistory]=useState<History|null>(null),[error,setError]=useState(""),[version,setVersion]=useState(0),[loading,setLoading]=useState(true);
  useEffect(()=>{
    const controller=new AbortController();setLoading(true);setHistory(null);setError("");
    request<History>(token,base(clinicId)+"/history","GET",undefined,controller.signal)
      .then(data=>{if(!controller.signal.aborted)setHistory(data)})
      .catch(e=>{if(!controller.signal.aborted)setError(message(e))})
      .finally(()=>{if(!controller.signal.aborted)setLoading(false)});
    return()=>controller.abort();
  },[token,clinicId,version]);
  return <section className="schedule-panel">
    <h2>Historial de cobros reales</h2>
    <p className="field-help">Operación del piloto. La comisión solicitada no confirma la liquidación; verificá también en Mercado Pago.</p>
    <button type="button" className="secondary" disabled={loading} onClick={()=>setVersion(x=>x+1)}>Actualizar historial</button>
    {loading&&<p role="status">Cargando historial…</p>}
    {error&&<p role="alert" className="error">{error}</p>}
    {history&&history.orders.length===0&&<p>Todavía no hay órdenes reales.</p>}
    {!!history?.orders.length&&<div className="platform-table-wrap"><table className="platform-table">
      <thead><tr><th>Orden</th><th>Importe</th><th>Comisión solicitada</th><th>Estado</th><th>Notificación</th></tr></thead>
      <tbody>{history.orders.map(row=><tr key={row.id}>
        <td data-label="Orden">{dateTime(row.createdAt)}<small>{row.providerOrderId??"Sin ID del proveedor"}</small><small>Turno: {row.appointmentId}</small></td>
        <td data-label="Importe">{money(row.amountCents)}</td>
        <td data-label="Comisión solicitada">{money(row.feeCents)}</td>
        <td data-label="Estado">{statuses[row.status]}{row.providerUpdatedAt&&<small>Proveedor: {dateTime(row.providerUpdatedAt)}</small>}</td>
        <td data-label="Notificación">{row.lastWebhookAt?<>Webhook recibido<small>{dateTime(row.lastWebhookAt)}</small></>:row.providerStatus?"Estado consultado, sin webhook":"Sin notificación verificada"}</td>
      </tr>)}</tbody>
    </table></div>}
    {history?.hasMore&&<p className="field-help">Historial limitado.</p>}
  </section>
}
export function LivePaymentSettings({token,clinicId}:{token:string;clinicId:string}){
  const [data,setData]=useState<Settings|null>(null),[amount,setAmount]=useState(""),[busy,setBusy]=useState(false),[error,setError]=useState("");
  async function load(){
    try{const x=await request<Settings>(token,base(clinicId)+"/settings");setData(x);setAmount(x.priceCents===null?"":String(x.priceCents/100))}
    catch(e){setError(message(e))}
  }
  useEffect(()=>{void load()},[token,clinicId]);
  async function save(e:FormEvent<HTMLFormElement>){
    e.preventDefault();setBusy(true);setError("");
    try{const x=await request<Settings>(token,base(clinicId)+"/settings","PUT",{priceCents:Math.round(Number(amount)*100)});setData(x)}
    catch(e){setError(message(e))}finally{setBusy(false)}
  }
  async function connect(){
    setBusy(true);setError("");
    try{
      const r=await request<{url:string;state:string}>(token,base(clinicId)+"/connection/start","POST");
      const target=new URL(r.url);if(target.origin!=="https://auth.mercadopago.com.ar"||target.pathname!=="/authorization")throw new Error("Enlace de autorización inválido.");
      sessionStorage.setItem("vet-mp-live-pending",JSON.stringify({clinicId,state:r.state,returnPath:window.location.pathname}));
      window.location.assign(target.href);
    }catch(e){setError(message(e));setBusy(false)}
  }
  return <><section className="schedule-panel">
    <h2><CreditCard size={19}/> Mercado Pago — cobros reales</h2>
    <p className="notice">{data?.paymentEnabled===false?"Vinculación de vendedor. Los cobros reales están deshabilitados.":"Piloto restringido: se utilizará dinero real. Solo una operación de hasta $1.000 ARS para el comprador autorizado."}</p>
    {data&&<><p>{data.approved?"Vendedor aprobado; cobros deshabilitados.":data.approvalPending?"Cuenta autorizada, pendiente de aprobación.":data.connected?"Cuenta real conectada.":"Cuenta real aún no conectada."} Comisión solicitada: {data.feeBps/100}%.</p>
      {!data.approved&&<button className="secondary" type="button" disabled={busy} onClick={connect}>{data.connected||data.approvalPending?"Reconectar vendedor real":"Conectar vendedor real"}</button>}
      {data.paymentEnabled!==false&&<>
      <form className="platform-inline-form" onSubmit={save}>
        <label htmlFor="mp-live-price">Importe de consulta real (ARS)<input id="mp-live-price" type="number" step="0.01" min={1} max={1000} required value={amount} onChange={e=>setAmount(e.target.value)}/></label>
        <button type="submit" className="primary short" disabled={busy}>Guardar importe real</button>
      </form></>}
    </>}
    {error&&<p className="error" role="alert">{error} <button className="secondary" onClick={()=>{setError("");void load()}}>Actualizar</button></p>}
  </section>{data&&data.paymentEnabled!==false&&<LivePaymentHistory key={clinicId} token={token} clinicId={clinicId}/>}</>
}
function safeCheckout(url:string|null){
  if(!url)return false;
  try{const u=new URL(url);return ["https://www.mercadopago.com","https://www.mercadopago.com.ar","https://mercadopago.com","https://mercadopago.com.ar"].includes(u.origin)&&!u.username&&!u.password&&!u.hash&&u.pathname==="/checkout/v1/redirect"&&u.searchParams.getAll("order_id").length===1&&/^ORD(?!TST)[A-Z0-9]{26}$/.test(u.searchParams.get("order_id")??"")}catch{return false}
}
export function LivePaymentCard({token,clinicId,appointmentId,staff,version}:{token:string;clinicId:string;appointmentId:string;staff:boolean;version:number}){
  const [order,setOrder]=useState<Order|null>(null),[error,setError]=useState(""),[busy,setBusy]=useState(false);
  const path=base(clinicId)+"/appointments/"+appointmentId;
  async function load(){try{setOrder(await request<Order>(token,path));setError("")}catch(e){setError(message(e))}}
  useEffect(()=>{void load()},[token,path,version]);
  async function checkout(){
    if(!order?.available||order.amountCents===null||busy)return;
    setBusy(true);setError("");
    try{if(!window.confirm("Vas a preparar un cobro REAL de "+money(order.amountCents)+". ¿Continuar?"))return;setOrder(await request<Order>(token,path+"/checkout","POST",{priceCents:order.amountCents,confirmRealCharge:true}))}
    catch(e){setError(message(e));try{setOrder(await request<Order>(token,path))}catch{}}
    finally{setBusy(false)}
  }
  async function refresh(){
    if(busy)return;
    setBusy(true);setError("");
    try{setOrder(await request<Order>(token,path+"/refresh","POST"))}
    catch(e){setError(message(e))}
    finally{setBusy(false)}
  }
  if(!order&&!error)return null;
  return <section className="schedule-panel">
    <strong>Pago real</strong>
    {order&&<><p>{statuses[order.status]}{order.amountCents!==null?" · "+money(order.amountCents):""}</p>
      {!staff&&order.available&&order.status==="unpaid"&&<button type="button" className="secondary" disabled={busy} onClick={checkout}>Preparar Checkout real</button>}
      {!staff&&safeCheckout(order.url)&&<a href={order.url!} className="primary short" rel="noreferrer">Abrir Mercado Pago (real)</a>}
      {order.status==="creating"&&<p className="field-help">Si no aparece el enlace, la orden necesita revisión. No se crea otro cobro.</p>}
    </>}
    <button className="secondary" type="button" disabled={busy} onClick={()=>void refresh()}>Actualizar pago real</button>
    {error&&<p role="alert" className="error">{error}</p>}
  </section>
}
