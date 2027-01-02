"use client";
import { useEffect, useState, type FormEvent } from "react";
import { CreditCard } from "lucide-react";
import { platformRequest as request } from "../lib/platform-api";

const base=(id:string)=>"/api/clinics/"+id+"/payments";
const money=(c:number)=>new Intl.NumberFormat("es-AR",{style:"currency",currency:"ARS"}).format(c/100);
const message=(e:unknown)=>e instanceof Error?e.message:"Operación no disponible.";
type Settings={connected:boolean;priceCents:number|null;feeBps:number};
type Order={status:"unpaid"|"creating"|"checkout"|"processing"|"approved"|"review"|"expired";amountCents:number|null;available:boolean;url:string|null;expiresAt:string|null};
const statuses:Record<Order["status"],string>={unpaid:"Sin pago de prueba",creating:"Orden en revisión",checkout:"Pendiente de pago de prueba",processing:"Procesando pago de prueba",approved:"Pago de prueba aprobado",review:"Requiere revisión",expired:"Orden cerrada o vencida"};
export function useTestPayments(token:string,cid:string){
  const [enabled,setEnabled]=useState(false);
  useEffect(()=>{
    const c=new AbortController();setEnabled(false);
    if(cid)request<{enabled:boolean}>(token,base(cid)+"/availability","GET",undefined,c.signal)
      .then(x=>{if(!c.signal.aborted)setEnabled(x.enabled===true)}).catch(()=>{});
    return()=>c.abort();
  },[token,cid]);
  return enabled;
}
type HistoryRow={id:string;appointmentId:string;createdAt:string;amountCents:number;feeCents:number;status:Order["status"];providerOrderId:string|null;providerStatus:string|null;providerUpdatedAt:string|null;lastWebhookAt:string|null};
type History={orders:HistoryRow[];hasMore:boolean};
const dateTime=(value:string)=>new Date(value).toLocaleString("es-AR",{dateStyle:"short",timeStyle:"short",timeZone:"America/Argentina/Buenos_Aires"});
function TestPaymentHistory({token,clinicId}:{token:string;clinicId:string}){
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
    <h2>Historial de cobros de prueba</h2>
    <p className="field-help">Últimas 50 órdenes. La comisión es la solicitada por la plataforma, no una liquidación real.</p>
    <button type="button" className="secondary" disabled={loading} onClick={()=>setVersion(x=>x+1)}>Actualizar historial</button>
    {loading&&<p role="status">Cargando historial…</p>}
    {error&&<p role="alert" className="error">{error}</p>}
    {history&&history.orders.length===0&&<p>Todavía no hay órdenes de prueba.</p>}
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
    {history?.hasMore&&<p className="field-help">Se muestran las 50 órdenes más recientes.</p>}
  </section>
}
export function TestPaymentSettings({token,clinicId}:{token:string;clinicId:string}){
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
      sessionStorage.setItem("vet-mp-test-pending",JSON.stringify({clinicId,state:r.state,returnPath:window.location.pathname}));
      window.location.assign(target.href);
    }catch(e){setError(message(e));setBusy(false)}
  }
  return <><section className="schedule-panel">
    <h2><CreditCard size={19}/> Mercado Pago — prueba</h2>
    <p className="notice">Usá solamente cuentas y medios de pago de prueba. No modifica la confirmación de turnos ni habilita cobros reales.</p>
    {data&&<><p>{data.connected?"Cuenta de prueba conectada.":"Cuenta de prueba aún no conectada."} Comisión de prueba: {data.feeBps/100}%.</p>
      <button className="secondary" type="button" disabled={busy} onClick={connect}>{data.connected?"Reconectar vendedor de prueba":"Conectar vendedor de prueba"}</button>
      <form className="platform-inline-form" onSubmit={save}>
        <label htmlFor="mp-test-price">Importe de consulta de prueba (ARS)<input id="mp-test-price" type="number" step="0.01" min={1} max={1000000} required value={amount} onChange={e=>setAmount(e.target.value)}/></label>
        <button type="submit" className="primary short" disabled={busy}>Guardar importe de prueba</button>
      </form>
    </>}
    {error&&<p className="error" role="alert">{error} <button className="secondary" onClick={()=>{setError("");void load()}}>Actualizar</button></p>}
  </section><TestPaymentHistory key={clinicId} token={token} clinicId={clinicId}/></>
}
function safeCheckout(url:string|null){
  if(!url)return false;
  try{const u=new URL(url);return ["https://www.mercadopago.com","https://www.mercadopago.com.ar","https://mercadopago.com","https://mercadopago.com.ar"].includes(u.origin)&&!u.username&&!u.password&&!u.hash&&u.pathname==="/checkout/v1/redirect"&&u.searchParams.getAll("order_id").length===1&&/^ORDTST[A-Z0-9]{26}$/.test(u.searchParams.get("order_id")??"")}catch{return false}
}
export function TestPaymentCard({token,clinicId,appointmentId,staff,version}:{token:string;clinicId:string;appointmentId:string;staff:boolean;version:number}){
  const [order,setOrder]=useState<Order|null>(null),[error,setError]=useState(""),[busy,setBusy]=useState(false);
  const path=base(clinicId)+"/appointments/"+appointmentId;
  async function load(){try{setOrder(await request<Order>(token,path));setError("")}catch(e){setError(message(e))}}
  useEffect(()=>{void load()},[token,path,version]);
  async function checkout(){
    if(!order?.available||order.amountCents===null||busy)return;
    setBusy(true);setError("");
    try{setOrder(await request<Order>(token,path+"/checkout","POST",{priceCents:order.amountCents}))}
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
    <strong>Pago de prueba</strong>
    {order&&<><p>{statuses[order.status]}{order.amountCents!==null?" · "+money(order.amountCents):""}</p>
      {!staff&&order.available&&order.status==="unpaid"&&<button type="button" className="secondary" disabled={busy} onClick={checkout}>Preparar Checkout de prueba</button>}
      {!staff&&safeCheckout(order.url)&&<a href={order.url!} className="primary short" rel="noreferrer">Abrir Mercado Pago (prueba)</a>}
      {order.status==="creating"&&<p className="field-help">Si no aparece el enlace, la orden necesita revisión. No se crea otro cobro.</p>}
    </>}
    <button className="secondary" type="button" disabled={busy} onClick={()=>void refresh()}>Actualizar pago de prueba</button>
    {error&&<p role="alert" className="error">{error}</p>}
  </section>
}
