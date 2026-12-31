"use client";
import { useEffect, useState } from "react";
import { Package, ShoppingBag } from "lucide-react";
import { platformRequest as request } from "../lib/platform-api";
type Status = "pending"|"ready"|"completed"|"cancelled";
export type OrderLine = {productId:string;name:string;priceCents:number;quantity:number};
type Order = {id:string;status:Status;totalCents:number;createdAt:string;items:OrderLine[];clientName?:string;clientEmail?:string};
type OrderList = {items:Order[];total:number;limit:number;offset:number};
const statusName:Record<Status,string>={pending:"Pendiente",ready:"Listo para retirar",completed:"Entregado",cancelled:"Cancelado"};
const money=new Intl.NumberFormat("es-AR",{style:"currency",currency:"ARS"});
const errorMessage=(e:unknown)=>e instanceof Error?e.message:"No pudimos completar la operación.";
export function StoreOrders({token,clinicId,manage}:{token:string;clinicId:string;manage:boolean}){
  const [data,setData]=useState<OrderList|null>(null),[filter,setFilter]=useState(""),[offset,setOffset]=useState(0),[version,setVersion]=useState(0);
  const [error,setError]=useState(""),[notice,setNotice]=useState(""),[busy,setBusy]=useState<string|null>(null),[loading,setLoading]=useState(true);
  const base="/api/clinics/"+clinicId+"/store/orders";
  useEffect(()=>{
    const abort=new AbortController();setLoading(true);setError("");setData(null);
    const qs=new URLSearchParams({limit:"20",offset:String(offset)});if(filter)qs.set("status",filter);
    request<OrderList>(token,base+"?"+qs,"GET",undefined,abort.signal)
      .then(result=>{if(!abort.signal.aborted)setData(result)})
      .catch(e=>{if(!abort.signal.aborted)setError(errorMessage(e))})
      .finally(()=>{if(!abort.signal.aborted)setLoading(false)});
    return()=>abort.abort();
  },[token,base,filter,offset,version]);
  async function change(order:Order,status:Status){
    if(busy)return;
    if(status==="cancelled"&&!window.confirm("¿Cancelar este pedido? Se devolverán sus unidades al stock."))return;
    setBusy(order.id);setNotice("");setError("");
    try{
      await request<Order>(token,base+"/"+order.id+"/status","POST",{status});
      setNotice("Pedido actualizado.");setVersion(x=>x+1);
    }catch(e){setError(errorMessage(e))}finally{setBusy(null)}
  }
  return <section className="store-orders">
    <div className="store-toolbar"><div className="schedule-fields"><label htmlFor="orders-filter">Estado del pedido</label>
      <select id="orders-filter" value={filter} disabled={!!busy} onChange={e=>{setFilter(e.target.value);setOffset(0)}}><option value="">Todos</option>{Object.entries(statusName).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></div>
      <button className="secondary" disabled={loading||!!busy} onClick={()=>setVersion(v=>v+1)}>Actualizar pedidos</button></div>
    <p className="schedule-meta">Retiro en la veterinaria. Los pedidos no incluyen cobro online.</p>
    {notice&&<p role="status" className="notice">{notice}</p>}{error&&<p role="alert" className="error">{error}</p>}
    {loading?<p role="status">Cargando pedidos…</p>:data?.items.length?<ul className="store-order-list">{data.items.map(o=><li className="schedule-panel store-order" key={o.id}>
      <div className="store-product-top"><div><h2>Pedido #{o.id.slice(0,8).toUpperCase()}</h2><p className="schedule-meta">{new Date(o.createdAt).toLocaleString("es-AR")}</p></div><span className="store-availability">{statusName[o.status]}</span></div>
      {manage&&<p><strong>{o.clientName}</strong>{o.clientEmail!==o.clientName?<> · {o.clientEmail}</>:null}</p>}
      <ul className="store-lines">{o.items.map(i=><li key={i.productId}><span>{i.quantity} × {i.name}</span><strong>{money.format(i.quantity*i.priceCents/100)}</strong></li>)}</ul>
      <div className="store-product-bottom"><span>Total del pedido</span><strong>{money.format(o.totalCents/100)}</strong></div>
      <div className="platform-actions">
        {manage&&o.status==="pending"&&<button className="primary short" disabled={!!busy} onClick={()=>void change(o,"ready")}>Marcar listo para retirar</button>}
        {manage&&o.status==="ready"&&<button className="primary short" disabled={!!busy} onClick={()=>void change(o,"completed")}>Marcar entregado</button>}
        {(o.status==="pending"||(manage&&o.status==="ready"))&&<button className="secondary record-danger" disabled={!!busy} onClick={()=>void change(o,"cancelled")}>Cancelar pedido</button>}
      </div>
    </li>)}</ul>:data?<section className="empty module"><span className="empty-icon"><Package size={30}/></span><h2>No hay pedidos</h2><p>{manage?"Los pedidos de la tienda aparecerán acá.":"Cuando hagas un pedido, vas a poder seguir su estado acá."}</p></section>:null}
    {data&&(data.total>0||offset>0)&&<div className="platform-actions"><span className="schedule-meta">{data.items.length?offset+1:0} – {Math.min(offset+data.items.length,data.total)} de {data.total}</span>
      <button className="secondary" disabled={!!busy||offset===0} onClick={()=>setOffset(v=>Math.max(0,v-20))}>Anterior</button><button className="secondary" disabled={!!busy||offset+20>=data.total} onClick={()=>setOffset(v=>v+20)}>Siguiente</button></div>}
  </section>;
}
export function CartPanel({lines,locked,busy,onQuantity,onSubmit,onClear}:{lines:OrderLine[];locked:boolean;busy:boolean;onQuantity:(productId:string,quantity:number)=>void;onSubmit:()=>void;onClear:()=>void}){
  const total=lines.reduce((sum,l)=>sum+l.priceCents*l.quantity,0);
  return <section className="schedule-panel store-cart" aria-label="Carrito">
    <div className="store-product-top"><h2><ShoppingBag size={20}/> Carrito ({lines.reduce((sum,l)=>sum+l.quantity,0)})</h2>
      {!!lines.length&&!locked&&<button className="secondary short" disabled={busy} onClick={onClear}>Vaciar carrito</button>}</div>
    {!lines.length?<p className="schedule-meta">Agregá productos disponibles para preparar un pedido.</p>:<>
      <ul className="store-lines">{lines.map(l=><li key={l.productId}><div><strong>{l.name}</strong><p className="schedule-meta">{money.format(l.priceCents/100)} por unidad</p></div><div className="store-quantity">
        <label className="schedule-meta">Cantidad <input type="number" aria-label={"Cantidad de "+l.name} min={1} max={99} step={1} value={l.quantity} disabled={locked||busy}
          onChange={e=>{const n=Number(e.target.value);if(Number.isInteger(n)&&n>=1&&n<=99)onQuantity(l.productId,n)}}/></label>
        <button className="secondary short" disabled={locked||busy} onClick={()=>onQuantity(l.productId,0)}>Quitar</button></div></li>)}</ul>
      <div className="store-product-bottom"><span>Total estimado</span><strong>{money.format(total/100)}</strong></div>
      <p className="schedule-meta">Retiro en la veterinaria. No se efectuará ningún cobro online. Precio y stock se validan al registrar el pedido.</p>
      {locked&&<p className="notice">Si la respuesta anterior no llegó, reintentá el mismo pedido. No se duplicará.</p>}
      <button className="primary short" disabled={busy} onClick={onSubmit}>{busy?"Registrando…":locked?"Reintentar el mismo pedido":"Confirmar pedido sin pago"}</button>
    </>}
  </section>;
}
