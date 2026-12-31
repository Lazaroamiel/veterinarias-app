"use client";
import { useEffect, useState, type FormEvent } from "react";
import { CirclePlus, Package, Search, ShoppingBag } from "lucide-react";
import { platformRequest as request } from "../lib/platform-api";

type Clinic = {clinicId:string;clinicName:string};
type Product = {id:string;name:string;category:string;description:string;priceCents:number;currency:"ARS";available:boolean;stock?:number;published?:boolean;revision?:number};
type ProductList = {items:Product[];total:number;limit:number;offset:number};
const PAGE=20;
const money=new Intl.NumberFormat("es-AR",{style:"currency",currency:"ARS"});
const msg=(e:unknown)=>e instanceof Error?e.message:"No pudimos completar la operación.";
function cents(input:string){
  const match=input.trim().replace(",",".").match(/^([0-9]{1,8})(?:\.([0-9]{1,2}))?$/);
  return match?Number(match[1])*100+Number((match[2]??"").padEnd(2,"0")):NaN;
}
export function StoreCatalog({token,clinics,manage}:{token:string;clinics:Clinic[];manage:boolean}){
  const [clinicId,setClinicId]=useState(clinics[0]?.clinicId??"");
  const clinic=clinics.find(c=>c.clinicId===clinicId)??clinics[0];
  if(!clinic)return <p className="notice">No tenés acceso al catálogo.</p>;
  return <>
    <div className="intro"><div><h1>{manage?"Productos":"Tienda"}</h1><p>{manage?"Gestioná el catálogo y la disponibilidad de tu veterinaria.":"Conocé los productos disponibles en tu veterinaria."}</p></div></div>
    {clinics.length>1&&<div className="schedule-panel schedule-fields"><label htmlFor="store-clinic">Veterinaria</label><select id="store-clinic" value={clinic.clinicId} onChange={e=>setClinicId(e.target.value)}>{clinics.map(c=><option key={c.clinicId} value={c.clinicId}>{c.clinicName}</option>)}</select></div>}
    <ClinicCatalog key={clinic.clinicId+":"+String(manage)} token={token} clinic={clinic} manage={manage}/>
  </>;
}
function ClinicCatalog({token,clinic,manage}:{token:string;clinic:Clinic;manage:boolean}){
  const [query,setQuery]=useState(""),[filter,setFilter]=useState(""),[offset,setOffset]=useState(0),[version,setVersion]=useState(0);
  const [data,setData]=useState<ProductList|null>(null),[loading,setLoading]=useState(true),[busy,setBusy]=useState(false);
  const [edit,setEdit]=useState<Product|"new"|null>(null),[error,setError]=useState(""),[notice,setNotice]=useState("");
  const base="/api/clinics/"+clinic.clinicId+"/store/products";
  useEffect(()=>{
    const abort=new AbortController();
    setLoading(true);setData(null);setError("");
    const qs=new URLSearchParams({q:filter,offset:String(offset),limit:String(PAGE)});
    request<ProductList>(token,base+"?"+qs,"GET",undefined,abort.signal)
      .then(x=>{if(!abort.signal.aborted)setData(x)})
      .catch(e=>{if(!abort.signal.aborted)setError(msg(e))})
      .finally(()=>{if(!abort.signal.aborted)setLoading(false)});
    return()=>abort.abort();
  },[token,base,filter,offset,version]);
  async function save(e:FormEvent<HTMLFormElement>){
    e.preventDefault();if(!manage||busy||!edit)return;
    const f=new FormData(e.currentTarget);
    const priceCents=cents(String(f.get("price")));
    const stock=Number(f.get("stock"));
    if(!Number.isSafeInteger(priceCents)||priceCents<1||priceCents>1000000000||!Number.isInteger(stock)||stock<0||stock>1000000){
      setError("Revisá el precio y la cantidad de stock.");return;
    }
    const existing=edit==="new"?null:edit;
    const input={name:String(f.get("name")).trim(),category:String(f.get("category")).trim(),description:String(f.get("description")).trim(),priceCents,stock,published:f.get("published")==="on",revision:existing?.revision??null};
    setBusy(true);setError("");setNotice("");
    try{
      await request<Product>(token,existing?base+"/"+existing.id:base,existing?"PUT":"POST",input);
      setNotice(existing?"Producto actualizado.":"Producto creado.");setEdit(null);
      if(!existing){setQuery("");setFilter("");setOffset(0)}
      setVersion(v=>v+1);
    }catch(e){setError(msg(e))}finally{setBusy(false)}
  }
  const item=edit==="new"?undefined:edit??undefined;
  return <>
    <div className="store-toolbar">
      <form className="store-search" onSubmit={e=>{e.preventDefault();setFilter(query.trim());setOffset(0);setEdit(null)}}>
        <label className="store-search-label" htmlFor="store-search"><Search size={18}/> Buscar productos</label>
        <input id="store-search" value={query} maxLength={100} placeholder="Nombre o categoría" onChange={e=>setQuery(e.target.value)}/>
        <button className="secondary" type="submit" disabled={busy}>Buscar</button>
        {filter&&<button className="secondary" type="button" disabled={busy} onClick={()=>{setQuery("");setFilter("");setOffset(0);setEdit(null)}}>Limpiar</button>}
      </form>
      {manage&&<button className="primary short" disabled={busy} onClick={()=>{setEdit("new");setError("");setNotice("")}}><CirclePlus size={18}/> Nuevo producto</button>}
    </div>
    {error&&<p className="error" role="alert">{error} <button type="button" className="secondary short" disabled={busy} onClick={()=>{setEdit(null);setVersion(v=>v+1)}}>Actualizar lista</button></p>}
    {notice&&<p className="notice" role="status">{notice}</p>}
    {manage&&edit&&<form key={item?.id??"new"} className="pet-form" onSubmit={save}>
      <h2>{item?"Editar producto":"Nuevo producto"}</h2>
      <fieldset className="pet-form-grid" disabled={busy}>
        <div><label htmlFor="store-name">Nombre</label><input id="store-name" name="name" required maxLength={120} defaultValue={item?.name}/></div>
        <div><label htmlFor="store-category">Categoría</label><input id="store-category" name="category" required maxLength={80} placeholder="Ej. Alimentos" defaultValue={item?.category}/></div>
        <div><label htmlFor="store-price">Precio en ARS</label><input id="store-price" name="price" inputMode="decimal" required placeholder="0,00" defaultValue={item?(item.priceCents/100).toFixed(2):""}/></div>
        <div><label htmlFor="store-stock">Stock (unidades)</label><input id="store-stock" name="stock" type="number" min={0} max={1000000} step={1} required defaultValue={item?.stock??0}/></div>
        <div className="store-description"><label htmlFor="store-description">Descripción (opcional)</label><textarea id="store-description" name="description" maxLength={1000} rows={3} defaultValue={item?.description??""}/></div>
        <label className="store-publish"><input name="published" type="checkbox" defaultChecked={item?.published??false}/> Publicar en la tienda</label>
      </fieldset>
      <div className="pet-form-actions"><button type="submit" className="primary short" disabled={busy}>{busy?"Guardando…":"Guardar"}</button><button type="button" className="secondary" disabled={busy} onClick={()=>setEdit(null)}>Cancelar</button></div>
    </form>}
    {loading?<p role="status">Cargando productos…</p>:data?.items.length?<ul className="store-grid">{data.items.map(p=><li key={p.id} className="schedule-panel store-product">
      <div className="store-product-top"><span className="action-icon"><Package size={23}/></span><span className="store-availability">{manage?(p.published?"Publicado":"Borrador"):(p.available?"Disponible":"Sin stock")}</span></div>
      <p className="schedule-meta store-category">{p.category}</p>
      <h2>{p.name}</h2>
      {p.description&&<p className="store-product-description">{p.description}</p>}
      <div className="store-product-bottom"><strong>{money.format(p.priceCents/100)}</strong>{manage&&<span className="schedule-meta">{p.stock} unidades</span>}</div>
      {manage&&<button className="secondary" disabled={busy} onClick={()=>{setEdit(p);setNotice("");setError("");window.scrollTo({top:0,behavior:"smooth"})}}>Editar producto</button>}
    </li>)}</ul>:data&&!edit?<section className="empty module"><span className="empty-icon"><ShoppingBag size={32}/></span><h2>{filter?"No encontramos productos":"Todavía no hay productos"}</h2><p>{manage?"Creá un producto y publicalo cuando esté listo.":"Consultá nuevamente más adelante."}</p></section>:null}
    {!manage&&data&&data.items.length>0&&<p className="schedule-meta">Catálogo informativo. La compra online todavía no está habilitada.</p>}
    {data&&(data.total>0||offset>0)&&<div className="platform-actions"><span className="schedule-meta">{data.items.length?offset+1:0} – {Math.min(offset+data.items.length,data.total)} de {data.total}</span><button className="secondary" disabled={busy||offset===0} onClick={()=>{setEdit(null);setOffset(v=>Math.max(0,v-PAGE))}}>Anterior</button><button className="secondary" disabled={busy||offset+PAGE>=data.total} onClick={()=>{setEdit(null);setOffset(v=>v+PAGE)}}>Siguiente</button></div>}
  </>;
}
