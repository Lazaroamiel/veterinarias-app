"use client";

import { useEffect, useState, type FormEvent, type ReactNode } from "react";
import { ArrowRight, CalendarDays, CirclePlus, Home, LogOut, PawPrint, ShoppingBag, Stethoscope, Video } from "lucide-react";
import { platformRequest as request } from "../lib/platform-api";
import type { Profile } from "../lib/session";
import { ClinicalHistory } from "./clinical-history";
import { FamilyAppointments, StaffAgenda } from "./live-appointments";
import { StoreCatalog } from "./store-catalog";

type Membership = { clinicId: string; clinicName: string; role: "client"|"owner"|"manager"|"veterinarian"|"receptionist"|"operator" };
type Invitation = { id: string; clinicId: string; clinicName: string; role: Membership["role"]; expiresAt: string };
type Context = { userId:string; globalRole:string; memberships:Membership[]; invitations:Invitation[] };
type Branding = {isWhiteLabel:boolean; clinicId?:string; displayName?:string};
type Link = { clinicId:string; clinicName:string; isAvailable:boolean };
type PetInput = {name:string;species:string;breed:string|null;age:number;ageUnit:"years"|"months";preexistingConditions:boolean};
type Pet = PetInput & {id:string;clinics:Link[]};
type Patient = Omit<PetInput,"preexistingConditions"> & {id:string;preexistingConditions:boolean|null;owner:{id:string;email:string;fullName:string|null;phone:string|null}};
type List<T> = {items:T[];total:number;limit:number;offset:number};
const PAGE_SIZE=20;
const labels:Record<Membership["role"],string>={client:"Cliente",owner:"Propietario de clínica",manager:"Administrador de clínica",veterinarian:"Veterinario",receptionist:"Recepción",operator:"Operador"};
const message=(e:unknown)=>e instanceof Error?e.message:"No pudimos completar la operación.";
const ageLabel=(p:{age:number;ageUnit:string})=>p.age+" "+(p.ageUnit==="months"?(p.age===1?"mes":"meses"):(p.age===1?"año":"años"));
const facts=(p:{species:string;breed:string|null;age:number;ageUnit:string})=>[p.species,p.breed,ageLabel(p)].filter(Boolean).join(" · ");

export function LiveMemberPortal({profile,token,brand,onLogout}:{profile:Profile;token:string;brand:ReactNode;onLogout:()=>void}) {
  const [section,setSection]=useState("home");
  const [context,setContext]=useState<Context|null>(null);
  const [branding,setBranding]=useState<Branding|null>(null);
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState("");
  const [notice,setNotice]=useState("");
  const [version,setVersion]=useState(0);
  const [clinicId,setClinicId]=useState("");
  useEffect(()=>{
    const abort=new AbortController();
    setContext(null);setError("");
    request<Context>(token,"/api/account/context","GET",undefined,abort.signal)
      .then(x=>{if(!abort.signal.aborted)setContext(x)})
      .catch(e=>{if(!abort.signal.aborted)setError(message(e))});
    request<Branding>(token,"/api/branding","GET",undefined,abort.signal)
      .then(x=>{if(!abort.signal.aborted)setBranding(x)}).catch(()=>{if(!abort.signal.aborted)setBranding(null)});
    return()=>abort.abort();
  },[token,version]);
  // Complete Google authorization only in the same signed-in tab that initiated it.
  useEffect(()=>{
    if(!context)return;
    const hash=new URLSearchParams(window.location.hash.slice(1));
    if(!hash.has("meet_code")&&!hash.has("meet_error"))return;
    const raw=sessionStorage.getItem("vet-meet-pending");
    try{
      const pending=JSON.parse(raw??"null") as {clinicId:string;state:string;returnPath?:string}|null;
      // OAuth always returns to the registered central callback. Restore only an
      // exact local portal path, never an arbitrary navigation target.
      if(window.location.pathname==="/"&&pending?.returnPath&&/^\/v\/[a-z0-9]+(?:-[a-z0-9]+)*\/?$/.test(pending.returnPath)&&pending.returnPath.length<=68){
        window.location.replace(pending.returnPath+window.location.hash);return;
      }
      window.history.replaceState({}, "", window.location.pathname+window.location.search);
      sessionStorage.removeItem("vet-meet-pending");
      if(!pending||hash.has("meet_error")||hash.get("meet_state")!==pending.state||!hash.get("meet_code")||
        !context.memberships.some(m=>m.clinicId===pending.clinicId&&["owner","veterinarian"].includes(m.role)))throw new Error("No se completó la conexión de Google. Volvé a intentarlo.");
      setClinicId(pending.clinicId);setSection("agenda");setBusy(true);
      request(token,"/api/clinics/"+pending.clinicId+"/meet/connection/finish","POST",{code:hash.get("meet_code"),state:pending.state})
        .then(()=>setNotice("Google Meet conectado a tu veterinaria.")).catch(e=>setError(message(e))).finally(()=>setBusy(false));
    }catch(e){setError(message(e))}
  },[context,token]);
  useEffect(()=>{
    if(!context)return;
    const hash=new URLSearchParams(window.location.hash.slice(1));
    if(hash.has("mp_live_code")||hash.has("mp_live_error")){
      const raw=sessionStorage.getItem("vet-mp-live-pending");
      window.history.replaceState({}, "", window.location.pathname+window.location.search);
      sessionStorage.removeItem("vet-mp-live-pending");
      try{
        const pending=JSON.parse(raw??"null") as {clinicId:string;state:string;returnPath:string}|null;
        const normalize=(s:string)=>s.replace(/\/$/,"");
        if(!pending||hash.has("mp_live_error")||hash.get("mp_live_state")!==pending.state||!hash.get("mp_live_code")||
          normalize(pending.returnPath)!==normalize(window.location.pathname)||!context.memberships.some(m=>m.clinicId===pending.clinicId&&m.role==="owner"))throw new Error("No se completó la conexión real de Mercado Pago.");
        setClinicId(pending.clinicId);setBusy(true);
        request<{approvalPending?:boolean}>(token,"/api/clinics/"+pending.clinicId+"/live-payments/connection/finish","POST",{code:hash.get("mp_live_code"),state:pending.state})
          .then(x=>{setNotice(x.approvalPending?"Cuenta autorizada. Pendiente de aprobación de la plataforma.":"Mercado Pago real conectado.");setSection("agenda")}).catch(e=>setError(message(e))).finally(()=>setBusy(false));
      }catch(e){setError(message(e))}
    }else if(hash.has("mp_code")||hash.has("mp_error")){
      const raw=sessionStorage.getItem("vet-mp-test-pending");
      window.history.replaceState({}, "", window.location.pathname+window.location.search);
      sessionStorage.removeItem("vet-mp-test-pending");
      try{
        const pending=JSON.parse(raw??"null") as {clinicId:string;state:string;returnPath:string}|null;
        const normalize=(s:string)=>s.replace(/\/$/,"");
        if(!pending||hash.has("mp_error")||hash.get("mp_state")!==pending.state||!hash.get("mp_code")||
          normalize(pending.returnPath)!==normalize(window.location.pathname)||!context.memberships.some(m=>m.clinicId===pending.clinicId&&m.role==="owner"))throw new Error("No se completó la conexión de prueba de Mercado Pago.");
        setClinicId(pending.clinicId);setBusy(true);
        request(token,"/api/clinics/"+pending.clinicId+"/payments/connection/finish","POST",{code:hash.get("mp_code"),state:pending.state})
          .then(()=>{setNotice("Mercado Pago de prueba conectado.");setSection("agenda")}).catch(e=>setError(message(e))).finally(()=>setBusy(false));
      }catch(e){setError(message(e))}
    }else if(new URLSearchParams(window.location.search).get("paymentLive")==="return"){
      window.history.replaceState({}, "", window.location.pathname);
      if(context.memberships.some(m=>m.role==="client")){setSection("appointments");setNotice("Volviste del checkout real. Consultá el estado del cobro; el regreso no confirma un pago.")}
    }else if(new URLSearchParams(window.location.search).get("paymentTest")==="return"){
      // Provider query parameters never confirm a payment. Only the webhook can do that.
      window.history.replaceState({}, "", window.location.pathname);
      if(context.memberships.some(m=>m.role==="client")){setSection("appointments");setNotice("Volviste del pago de prueba. Consultá el estado del turno; aún puede estar procesándose.")}
    }
  },[context,token]);
  const staff=context?.memberships.filter(x=>x.role!=="client")??[];
  const memberClinics=context?.memberships.filter(x=>x.role==="client")??[];
  const storeManagers=staff.filter(x=>x.role==="owner"||x.role==="manager");
  const selected=staff.find(x=>x.clinicId===clinicId)??staff[0];
  const menu=[{id:"home",label:"Inicio",icon:Home},
    ...(staff.length?[{id:"patients",label:"Pacientes",icon:Stethoscope},{id:"agenda",label:"Agenda",icon:CalendarDays}]:[]),
    ...(storeManagers.length?[{id:"products",label:"Productos",icon:ShoppingBag}]:[]),
    ...(memberClinics.length?[{id:"pets",label:"Mis mascotas",icon:PawPrint},{id:"appointments",label:"Mis turnos",icon:CalendarDays},{id:"consultations",label:"Consultas",icon:Video},{id:"store",label:"Tienda",icon:ShoppingBag}]:[])];
  const current=menu.find(x=>x.id===section)??menu[0];
  const role=staff.length?"Personal veterinario":"Paciente";
  async function accountAction(path:string,success:string) {
    if(busy)return;setBusy(true);setError("");setNotice("");
    try{await request(token,path,"POST");setNotice(success);setVersion(x=>x+1);}
    catch(e){setError(message(e));}finally{setBusy(false);}
  }
  return <div className="app-shell live-member-shell">
    <aside className="sidebar">{brand}<div className="nav-label">ESPACIO {staff.length?"VETERINARIO":"PERSONAL"}</div><nav aria-label="Navegación">
      {menu.map(item=><button key={item.id} className={current.id===item.id?"nav-button active":"nav-button"} aria-current={current.id===item.id?"page":undefined} onClick={()=>setSection(item.id)}><item.icon size={20}/>{item.label}</button>)}
    </nav><button className="logout" onClick={onLogout}><LogOut size={18}/> Cerrar sesión</button></aside>
    <div className="workspace"><header className="workspace-header"><div className="workspace-heading">{current.label}</div><div className="workspace-account"><div className="account"><span className="avatar">{role[0]}</span><span><strong>{role}</strong><small>{profile.email}</small></span></div><button className="mobile logout" aria-label="Cerrar sesión" onClick={onLogout}><LogOut size={18}/></button></div></header>
      <main className="dashboard">
      {error&&<p className="error" role="alert">{error} <button className="secondary short" onClick={()=>setVersion(x=>x+1)}>Reintentar</button></p>}
      {notice&&<p className="notice" role="status">{notice}</p>}
      {!context?<p className="notice" role="status">{error?"No pudimos verificar los permisos de tu cuenta.":"Verificando acceso…"}</p>: <>
      {current.id==="home"?<>
        <div className="intro"><div><div className="eyebrow">{staff.length?"TU VETERINARIA":"MI ESPACIO"}</div><h1>Hola, ¡bienvenido!</h1><p>{staff.length?"Gestioná los pacientes de tu veterinaria.":"Tu espacio para cuidar a tus mascotas en esta veterinaria."}</p></div>{(staff.length>0||memberClinics.length>0)&&<button className="primary short" onClick={()=>setSection(staff.length?"patients":"pets")}><CirclePlus size={18}/>{staff.length?"Pacientes":"Mis mascotas"}</button>}</div>
        {context.invitations.length>0&&<section className="schedule-panel"><h2>Invitaciones pendientes</h2>{context.invitations.map(i=><div key={i.id} className="patient-list-entry"><div><strong>{i.clinicName}</strong><p>{labels[i.role]}</p></div><button className="primary short" disabled={busy} onClick={()=>void accountAction("/api/account/invitations/"+i.id+"/accept","Invitación aceptada.")}>Aceptar invitación</button></div>)}</section>}
        {branding?.isWhiteLabel&&branding.clinicId&&!context.memberships.some(x=>x.clinicId===branding.clinicId)&&<section className="schedule-panel"><h2>{branding.displayName??"Esta veterinaria"}</h2><p>Creá tu ficha de cliente exclusiva de esta veterinaria. No se importarán datos de otras clínicas.</p><button className="primary short" disabled={busy} onClick={()=>void accountAction("/api/account/join-clinic","Registro completado.")}>Registrarme en esta veterinaria</button></section>}
        <div className="action-grid">{menu.slice(1).map(item=><button className="action-card" key={item.id} onClick={()=>setSection(item.id)}><span className="action-icon"><item.icon size={24}/></span><h2>{item.label}</h2><span className="card-link">Abrir módulo <ArrowRight size={17}/></span></button>)}</div>
        {memberClinics.length>0&&<ClientProfile token={token}/>}
        {!branding?.isWhiteLabel&&!staff.length&&<section className="schedule-panel"><h2>Acceso de clientes</h2><p>Ingresá desde el enlace de tu veterinaria para registrarte, cargar mascotas y solicitar turnos. Este sitio central no muestra un directorio de clínicas.</p></section>}
      </>:current.id==="products"?<StoreCatalog key="manage" token={token} clinics={storeManagers} manage userId={context.userId}/>:current.id==="store"?<StoreCatalog key="browse" token={token} clinics={memberClinics} manage={false} userId={context.userId}/>:current.id==="pets"?<FamilyPets token={token}/>:current.id==="patients"&&selected?<>
        <div className="intro"><div><h1>Pacientes</h1><p>Mascotas registradas en tu veterinaria.</p></div></div>
        <div className="schedule-panel schedule-fields"><label htmlFor="m05-clinic">Veterinaria</label><select id="m05-clinic" value={selected.clinicId} onChange={e=>setClinicId(e.target.value)}>{staff.map(m=><option key={m.clinicId} value={m.clinicId}>{m.clinicName}</option>)}</select><p className="field-help">{labels[selected.role]}</p></div>
        <ClinicPatients key={selected.clinicId} token={token} clinicId={selected.clinicId} clinical={["owner","veterinarian"].includes(selected.role)}/>
      </>:current.id==="appointments"?<FamilyAppointments key="all" token={token} clinics={memberClinics} onPets={()=>setSection("pets")}/>:current.id==="agenda"?<StaffAgenda token={token} clinics={staff} initialClinicId={clinicId}/>:current.id==="consultations"?<FamilyAppointments key="virtual" token={token} clinics={memberClinics} onPets={()=>setSection("pets")} virtualOnly/>:<><div className="intro"><h1>{current.label}</h1></div><p className="notice">Este módulo aún no está conectado.</p></>}
      </>}
      </main></div>
  </div>;
}

function Pagination({data,offset,change,busy}:{data:List<unknown>|null;offset:number;change:(v:number)=>void;busy:boolean}) {
  if(!data||(!data.total&&!offset))return null;
  return <div className="platform-actions"><span className="schedule-meta">{data.total?offset+1:0} – {Math.min(offset+data.items.length,data.total)} de {data.total}</span><button className="secondary" disabled={busy||offset===0} onClick={()=>change(Math.max(0,offset-PAGE_SIZE))}>Anterior</button><button className="secondary" disabled={busy||offset+PAGE_SIZE>=data.total} onClick={()=>change(offset+PAGE_SIZE)}>Siguiente</button></div>;
}
function useList<T>(token:string,path:string,version:number) {
  const [data,setData]=useState<List<T>|null>(null);
  const [error,setError]=useState("");
  const [loading,setLoading]=useState(true);
  useEffect(()=>{
    const abort=new AbortController();
    setData(null);setError("");setLoading(true);
    request<List<T>>(token,path,"GET",undefined,abort.signal).then(d=>{if(!abort.signal.aborted)setData(d)})
      .catch(e=>{if(!abort.signal.aborted)setError(message(e))}).finally(()=>{if(!abort.signal.aborted)setLoading(false)});
    return()=>abort.abort();
  },[token,path,version]);
  return {data,error,loading};
}

function FamilyPets({token}:{token:string}) {
  const [edit,setEdit]=useState<Pet|"new"|null>(null);
  const [history,setHistory]=useState<string|null>(null);
  const [offset,setOffset]=useState(0);
  const [version,setVersion]=useState(0);
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState("");
  const [notice,setNotice]=useState("");
  const {data,error:loadError,loading}=useList<Pet>(token,"/api/pets?limit="+PAGE_SIZE+"&offset="+offset,version);
  function start(p:Pet|"new"){setEdit(p);setError("");setNotice("");}
  async function mutate(path:string,method:string,body:unknown,success:string,done?:()=>void){
    if(busy)return;setBusy(true);setError("");setNotice("");
    try{await request(token,path,method,body);done?.();setNotice(success);setVersion(x=>x+1);}
    catch(e){setError(message(e))}finally{setBusy(false)}
  }
  function save(e:FormEvent<HTMLFormElement>){
    e.preventDefault();const f=new FormData(e.currentTarget);
    const body:PetInput={name:String(f.get("name")).trim(),species:String(f.get("species")).trim(),
      breed:String(f.get("breed")).trim()||null,age:Number(f.get("age")),ageUnit:f.get("ageUnit")==="months"?"months":"years",
      preexistingConditions:f.get("conditions")==="yes"};
    if(edit==="new")void mutate("/api/pets","POST",body,"Mascota registrada.",()=>{setEdit(null);setOffset(0)});
    else if(edit)void mutate("/api/pets/"+edit.id,"PUT",body,"Datos actualizados.",()=>setEdit(null));
  }
  const p=edit==="new"?undefined:edit??undefined;
  return <>
    <div className="intro pets-heading"><div><h1>Mis mascotas</h1><p>Registrá los perfiles de tus mascotas en esta veterinaria.</p></div><button className="primary short" disabled={busy} onClick={()=>start("new")}><CirclePlus size={20}/> Agregar mascota</button></div>
    {(error||loadError)&&<p className="error" role="alert">{error||loadError}{loadError&&<button className="secondary" onClick={()=>setVersion(x=>x+1)}>Reintentar</button>}</p>}
    {notice&&<p className="notice" role="status">{notice}</p>}
    {edit&&<form key={p?.id??"new"} className="pet-form" onSubmit={save}>
      <h2>{p?"Editar mascota":"Agregar mascota"}</h2>
      <fieldset disabled={busy} className="pet-form-grid">
        <div><label htmlFor="m05-name">Nombre</label><input id="m05-name" name="name" required maxLength={100} defaultValue={p?.name}/></div>
        <div><label htmlFor="m05-species">Especie</label><input id="m05-species" name="species" required maxLength={80} defaultValue={p?.species} placeholder="Ej. perro"/></div>
        <div><label htmlFor="m05-breed">Raza (opcional)</label><input id="m05-breed" name="breed" maxLength={100} defaultValue={p?.breed??""}/></div>
        <div className="pet-age-fields"><div><label htmlFor="m05-age">Edad</label><input id="m05-age" name="age" required type="number" min={0} max={1200} step={1} defaultValue={p?.age}/></div>
          <div><label htmlFor="m05-unit">Unidad de edad</label><select id="m05-unit" name="ageUnit" defaultValue={p?.ageUnit??"years"}><option value="years">Años</option><option value="months">Meses</option></select></div></div>
      </fieldset>
      <fieldset className="pet-conditions" disabled={busy}><legend>Enfermedades preexistentes</legend><label><input name="conditions" type="radio" value="yes" required defaultChecked={p?.preexistingConditions===true}/> Sí</label><label><input name="conditions" type="radio" value="no" required defaultChecked={p?.preexistingConditions===false}/> No</label></fieldset>
      <div className="pet-form-actions"><button className="primary short" disabled={busy} type="submit">Guardar mascota</button><button type="button" className="secondary" disabled={busy} onClick={()=>setEdit(null)}>Cancelar</button></div>
    </form>}
    {loading?<p role="status">Cargando mascotas…</p>:data?.items.length?<ul className="pet-list">{data.items.map(p=><li key={p.id} className="schedule-panel">
      <div className="patient-list-entry family-pet"><span className="action-icon"><PawPrint size={24}/></span><div><h2>{p.name}</h2><p>{facts(p)}</p><p>Enfermedades preexistentes: {p.preexistingConditions?"Sí":"No"}</p></div>
      <div className="record-actions">
      <button className="secondary" disabled={busy} onClick={()=>start(p)}>Editar</button><button className="secondary record-danger" disabled={busy} onClick={()=>{if(window.confirm("¿Archivar a "+p.name+"? Dejará de mostrarse en esta veterinaria."))void mutate("/api/pets/"+p.id,"DELETE",undefined,"Mascota archivada.",()=>{setEdit(null);if(data.items.length===1&&offset>0)setOffset(offset-PAGE_SIZE)})}}>Archivar</button>
      <button className="secondary" onClick={()=>setHistory(history===p.id?null:p.id)} aria-expanded={history===p.id}>Ver historia clínica</button>
      </div></div>
      {history===p.id&&<ClinicalHistory key={p.id} token={token} petId={p.id} petName={p.name} onClose={()=>setHistory(null)}/>}
    </li>)}</ul>:data&&!edit?<section className="empty module"><span className="empty-icon"><PawPrint size={32}/></span><h2>Todavía no hay mascotas cargadas</h2><p>Agregá tu primera mascota.</p></section>:null}
    <Pagination data={data} offset={offset} change={setOffset} busy={busy||loading}/>
  </>;
}
function ClientProfile({token}:{token:string}){
  const [name,setName]=useState(""),[phone,setPhone]=useState(""),[loading,setLoading]=useState(true),[busy,setBusy]=useState(false),[error,setError]=useState(""),[notice,setNotice]=useState("");
  useEffect(()=>{
    const abort=new AbortController();
    request<{fullName:string|null;phone:string|null}>(token,"/api/account/client-profile","GET",undefined,abort.signal)
      .then(x=>{if(!abort.signal.aborted){setName(x.fullName??"");setPhone(x.phone??"");setLoading(false)}})
      .catch(e=>{if(!abort.signal.aborted){setError(message(e));setLoading(false)}});
    return()=>abort.abort();
  },[token]);
  async function save(e:FormEvent<HTMLFormElement>){
    e.preventDefault();setBusy(true);setError("");setNotice("");
    try{await request(token,"/api/account/client-profile","PUT",{fullName:name.trim(),phone:phone.trim()||null});setNotice("Datos de contacto actualizados.")}
    catch(e){setError(message(e))}finally{setBusy(false)}
  }
  return <section className="schedule-panel"><h2>Mis datos en esta veterinaria</h2>
    {error&&<p className="error" role="alert">{error}</p>}{notice&&<p className="notice" role="status">{notice}</p>}
    {loading?<p>Cargando datos…</p>:<form className="pet-form-grid" onSubmit={save}>
      <div><label htmlFor="client-name">Nombre y apellido</label><input id="client-name" required maxLength={100} value={name} onChange={e=>setName(e.target.value)}/></div>
      <div><label htmlFor="client-phone">Teléfono (opcional)</label><input id="client-phone" type="tel" maxLength={40} value={phone} onChange={e=>setPhone(e.target.value)}/></div>
      <button className="primary short" type="submit" disabled={busy}>Guardar datos</button>
    </form>}
  </section>
}
function ClinicPatients({token,clinicId,clinical}:{token:string;clinicId:string;clinical:boolean}){
  const [history,setHistory]=useState<string|null>(null);
  const [query,setQuery]=useState("");const [filter,setFilter]=useState("");const [offset,setOffset]=useState(0);const [version,setVersion]=useState(0);
  const path="/api/clinics/"+clinicId+"/patients?"+new URLSearchParams({q:filter,limit:String(PAGE_SIZE),offset:String(offset)});
  const {data,error,loading}=useList<Patient>(token,path,version);
  return <>
    <form className="schedule-panel schedule-fields patient-search" onSubmit={e=>{e.preventDefault();setFilter(query.trim());setOffset(0)}}>
      <label htmlFor="m05-patient-search">Buscar por mascota o dueño</label><input id="m05-patient-search" type="search" maxLength={100} value={query} onChange={e=>setQuery(e.target.value)}/><button className="secondary">Buscar</button>
    </form>
    {error&&<p className="error" role="alert">{error} <button className="secondary" onClick={()=>setVersion(x=>x+1)}>Reintentar</button></p>}
    {loading?<p role="status">Cargando pacientes…</p>:data?.items.length?<ul className="pet-list">{data.items.map(p=><li key={p.id} className="schedule-panel patient-profile">
      <span className="action-icon"><PawPrint size={24}/></span><div><h2>{p.name}</h2><p>{facts(p)}</p>{p.preexistingConditions!==null&&<p>Enfermedades preexistentes: {p.preexistingConditions?"Sí":"No"}</p>}<h3>Dueño</h3><p>{p.owner.fullName??p.owner.email}</p>{p.owner.fullName&&<p>{p.owner.email}</p>}{p.owner.phone&&<p>{p.owner.phone}</p>}{clinical&&<button className="secondary" onClick={()=>setHistory(history===p.id?null:p.id)} aria-expanded={history===p.id}>Ver historia clínica</button>}</div>{clinical&&history===p.id&&<ClinicalHistory key={p.id} token={token} petId={p.id} clinicId={clinicId} petName={p.name} onClose={()=>setHistory(null)}/>}</li>)}</ul>:data&&<p className="notice">No hay mascotas compartidas para esta búsqueda.</p>}
    <Pagination data={data} offset={offset} change={setOffset} busy={loading}/>
  </>;
}
