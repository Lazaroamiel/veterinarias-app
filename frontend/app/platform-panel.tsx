"use client";

import { ArrowLeft, ArrowRight, Building2, CheckCircle2, CirclePlus, Clock, Globe, Mail, Palette, RefreshCw, Search, ShieldCheck, Stethoscope, Users } from "lucide-react";
import { useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";
import { directoryPath, platformRequest, type ClinicDirectory, type ClinicDetail, type ClinicSummary, type BrandSettings } from "../lib/platform-api";

const root = "/api/platform/clinics";
const labels: Record<string,string> = { pending:"Pendiente", active:"Activo", disabled:"Deshabilitado", accepted:"Aceptada", revoked:"Revocada", expired:"Vencida", unavailable:"No disponible", provisioned:"Alta de veterinaria", suspended:"Suspensión", reactivated:"Reactivación" };
function date(s: string | null) { return s ? new Intl.DateTimeFormat("es-AR", {dateStyle:"medium",timeStyle:"short"}).format(new Date(s)) : "—"; }
function message(error: unknown) { return error instanceof Error ? error.message : "No pudimos conectar con el servidor."; }
function value(data: FormData, key: string) { return String(data.get(key) ?? "").trim(); }
function optional(data: FormData, key: string) { return value(data,key) || null; }

function Status({active}: {active: boolean}) {
  return <span className={`platform-status ${active ? "positive" : "inactive"}`}><span aria-hidden="true"/>{active ? "Activa" : "Inactiva"}</span>;
}
function Tag({status}: {status:string}) { return <span className={`platform-status ${status === "active" || status === "accepted" ? "positive" : status === "pending" ? "pending" : "inactive"}`}>{labels[status] ?? status}</span>; }
function Field({name,label,required=false,type="text",maxLength,defaultValue,placeholder}: {name:string;label:string;required?:boolean;type?:string;maxLength?:number;defaultValue?:string|null;placeholder?:string}) {
  return <label className="platform-field"><span>{label}{required ? " *" : ""}</span><input name={name} required={required} type={type} maxLength={maxLength} defaultValue={defaultValue ?? ""} placeholder={placeholder}/></label>;
}
function ErrorText({error}: {error:string}) { return error ? <p className="platform-error" role="alert">{error}</p> : null; }
function Panel({title,icon,children}: {title:string;icon?:ReactNode;children:ReactNode}) {
  return <section className="schedule-panel platform-panel"><h2 className="platform-panel-title">{icon}{title}</h2>{children}</section>;
}

export function PlatformPanel({token,step,onNavigate,onBack}: {token:string;step:string;onNavigate:(step:string)=>void;onBack:()=>void}) {
  const [permit,setPermit] = useState<"loading"|"allowed"|"denied">("loading");
  const [error,setError] = useState("");
  const [attempt,setAttempt] = useState(0);
  useEffect(()=>{
    const controller = new AbortController();
    platformRequest<{globalRole:string}>(token,"/api/account/context","GET",undefined,controller.signal)
      .then(c=> {if(c.globalRole !== "superadmin") throw new Error("Acceso exclusivo de superadministradores."); if(!controller.signal.aborted) setPermit("allowed");})
      .catch(e=>{if(!controller.signal.aborted){setPermit("denied");setError(message(e));}});
    return ()=>controller.abort();
  },[token,attempt]);
  if (permit==="loading") return <section className="schedule-panel" aria-busy="true">Verificando acceso a la plataforma…</section>;
  if (permit==="denied") return <section className="schedule-panel"><h1>Acceso a la plataforma</h1><ErrorText error={error}/><button type="button" className="secondary" onClick={()=>{setPermit("loading");setAttempt(n=>n+1);}}>Reintentar</button></section>;
  if (step==="clinics/new") return <CreateClinic token={token} onBack={onBack} onCreated={clinic=>onNavigate("clinics/"+clinic.id)}/>;
  if (step.startsWith("clinics/")) return <ClinicView key={step} token={token} id={step.slice(8)} onBack={onBack}/>;
  return <Directory token={token} home={step==="home"} onNavigate={onNavigate}/>;
}

function Directory({token,home,onNavigate}: {token:string;home:boolean;onNavigate:(step:string)=>void}) {
  const [search,setSearch] = useState("");
  const [q,setQ] = useState("");
  const [status,setStatus] = useState("all");
  const [offset,setOffset] = useState(0);
  const [version,setVersion] = useState(0);
  const [page,setPage] = useState<ClinicDirectory|null>(null);
  const [stats,setStats] = useState<{active:number;inactive:number}|null>(null);
  const [error,setError] = useState("");
  const [loading,setLoading] = useState(true);
  useEffect(()=>{
    const controller = new AbortController();
    setLoading(true);setError("");setPage(null);
    platformRequest<ClinicDirectory>(token,directoryPath(status,q,10,offset),"GET",undefined,controller.signal)
      .then(p=>{if(!controller.signal.aborted)setPage(p);})
      .catch(e=>{if(!controller.signal.aborted)setError(message(e));})
      .finally(()=>{if(!controller.signal.aborted)setLoading(false);});
    return ()=>controller.abort();
  },[token,status,q,offset,version]);
  useEffect(()=>{
    const controller = new AbortController();
    Promise.all(["active","inactive"].map(s=>platformRequest<ClinicDirectory>(token,directoryPath(s,"",1),"GET",undefined,controller.signal)))
      .then(([a,b])=>{if(!controller.signal.aborted)setStats({active:a.total,inactive:b.total});})
      .catch(()=>{if(!controller.signal.aborted)setStats(null);});
    return ()=>controller.abort();
  },[token,version]);
  function searchSubmit(e:FormEvent){e.preventDefault();setOffset(0);setQ(search.trim());}
  function selectStatus(s:string){setOffset(0);setStatus(s);}
  return <div className="platform-layout">
    <div className="intro platform-intro"><div><h1>{home ? "Tu plataforma" : "Veterinarias"}</h1><p>Administrá las clínicas, sus responsables y su marca blanca.</p></div><button className="primary short" onClick={()=>onNavigate("clinics/new")}><CirclePlus size={19}/> Nueva veterinaria</button></div>
    <div className="platform-metrics" aria-label="Estado de veterinarias">
      <button type="button" className="platform-metric" onClick={()=>selectStatus("all")} aria-pressed={status==="all"}><span className="action-icon"><Building2 size={21}/></span><span><small>Veterinarias</small><strong>{stats ? stats.active+stats.inactive : "—"}</strong></span></button>
      <button type="button" className="platform-metric" onClick={()=>selectStatus("active")} aria-pressed={status==="active"}><span className="action-icon"><CheckCircle2 size={21}/></span><span><small>Activas</small><strong>{stats?.active ?? "—"}</strong></span></button>
      <button type="button" className="platform-metric" onClick={()=>selectStatus("inactive")} aria-pressed={status==="inactive"}><span className="action-icon"><Clock size={21}/></span><span><small>Inactivas</small><strong>{stats?.inactive ?? "—"}</strong></span></button>
    </div>
    {home&&<><SellerReview token={token}/><BillingPlans token={token}/></>}
    <section className="schedule-panel platform-directory">
      <div className="platform-section-heading"><div><h2>Directorio de veterinarias</h2><p className="schedule-meta">{page ? `${page.total} resultado${page.total===1?"":"s"}` : "Consultá las cuentas de la plataforma."}</p></div><button type="button" className="secondary platform-icon-button" title="Actualizar directorio" aria-label="Actualizar directorio" onClick={()=>setVersion(n=>n+1)}><RefreshCw size={18}/></button></div>
      <div className="platform-toolbar">
        <form onSubmit={searchSubmit} className="platform-search"><label className="platform-search-input"><Search size={18}/><input aria-label="Buscar veterinaria" placeholder="Nombre, marca o dominio" value={search} maxLength={200} onChange={e=>setSearch(e.target.value)}/></label><button type="submit" className="secondary">Buscar</button></form>
        <select aria-label="Filtrar por estado" value={status} onChange={e=>selectStatus(e.target.value)}><option value="all">Todos los estados</option><option value="active">Activas</option><option value="inactive">Inactivas</option></select>
      </div>
      <ErrorText error={error}/>
      {loading?<p className="platform-loading" role="status">Cargando veterinarias…</p>:page && (page.items.length===0?<div className="platform-empty"><span className="empty-icon"><Stethoscope size={26}/></span><h2>{q || status!=="all"?"No encontramos coincidencias":"Todavía no hay veterinarias"}</h2><p>{q || status!=="all"?"Probá otra búsqueda o cambiá el estado.":"Agregá la primera clínica para comenzar."}</p>{!q && status==="all"&&<button className="secondary" onClick={()=>onNavigate("clinics/new")}>Nueva veterinaria</button>}</div>:<>
        <div className="platform-table-wrap"><table className="platform-table"><thead><tr><th>Veterinaria</th><th>Estado</th><th>Propietarios</th><th>Dominios</th><th><span className="platform-sr-only">Acción</span></th></tr></thead><tbody>{page.items.map(c=><ClinicRow key={c.id} clinic={c} open={()=>onNavigate("clinics/"+c.id)}/>)}</tbody></table></div>
        <div className="platform-pagination"><span>{offset+1}–{offset+page.items.length} de {page.total}</span><div><button type="button" className="secondary" disabled={offset===0} onClick={()=>setOffset(n=>Math.max(0,n-10))}><ArrowLeft size={15}/> Anterior</button><button type="button" className="secondary" disabled={offset+10>=page.total} onClick={()=>setOffset(n=>n+10)}>Siguiente <ArrowRight size={15}/></button></div></div>
      </>)}
    </section>
  </div>;
}
function ClinicRow({clinic:c,open}: {clinic:ClinicSummary;open:()=>void}) {
  return <tr><td><div className="platform-clinic-name"><span className="action-icon"><Stethoscope size={19}/></span><div><strong>{c.name}</strong><small>{c.address}</small></div></div></td><td data-label="Estado"><Status active={c.isActive}/></td><td data-label="Propietarios">{c.ownerCount}<small>{c.pendingOwnerCount>0?`${c.pendingOwnerCount} pendiente(s)`:""}</small></td><td data-label="Dominios">{c.activeDomainCount} activo(s)<small>{c.pendingDomainCount>0?`${c.pendingDomainCount} pendiente(s)`:""}</small></td><td><button className="secondary clinic-open" onClick={open} aria-label={"Abrir ficha de "+c.name}>Ver ficha <ArrowRight size={15}/></button></td></tr>;
}
function ClinicFields({clinic}: {clinic?: ClinicSummary}) {
  return <div className="platform-form-grid"><Field name="name" label="Nombre de la veterinaria" required maxLength={200} defaultValue={clinic?.name}/><Field name="address" label="Dirección" required maxLength={500} defaultValue={clinic?.address}/><Field name="phone" label="Teléfono" type="tel" maxLength={50} defaultValue={clinic?.phone}/><Field name="email" label="Correo de contacto" type="email" maxLength={254} defaultValue={clinic?.email}/></div>;
}
function BrandFields({brand}: {brand?: BrandSettings}) {
  return <div className="platform-form-grid"><Field name="displayName" label="Nombre comercial" maxLength={100} defaultValue={brand?.displayName}/><Field name="logoUrl" label="URL HTTPS del logo" type="url" maxLength={2048} placeholder="https://..." defaultValue={brand?.logoUrl}/><Field name="primaryColor" label="Color principal (hexadecimal)" maxLength={7} placeholder="#7547AA" defaultValue={brand?.primaryColor}/><Field name="secondaryColor" label="Color secundario (hexadecimal)" maxLength={7} placeholder="#E8DBF4" defaultValue={brand?.secondaryColor}/><Field name="faviconUrl" label="URL HTTPS del ícono (opcional)" maxLength={2048} type="url" defaultValue={brand?.faviconUrl}/></div>;
}
function clinicData(d:FormData) { if(!value(d,"phone")&&!value(d,"email"))throw new Error("Indicá al menos un teléfono o correo de contacto."); return {name:value(d,"name"),address:value(d,"address"),phone:optional(d,"phone"),email:optional(d,"email")}; }
function brandData(d:FormData) { return {displayName:optional(d,"displayName"),logoUrl:optional(d,"logoUrl"),faviconUrl:optional(d,"faviconUrl"),primaryColor:optional(d,"primaryColor"),secondaryColor:optional(d,"secondaryColor")}; }

function CreateClinic({token,onBack,onCreated}: {token:string;onBack:()=>void;onCreated:(c:ClinicDetail)=>void}) {
  const [busy,setBusy]=useState(false); const [error,setError]=useState("");
  const request=useRef<{key:string;id:string}|null>(null);
  async function submit(e:FormEvent<HTMLFormElement>){
    e.preventDefault(); if(busy)return;setBusy(true);setError("");
    try {
      const d=new FormData(e.currentTarget);
      const brand=brandData(d);
      const body={clinic:clinicData(d),ownerEmail:value(d,"ownerEmail"),hostname:optional(d,"hostname"),branding:Object.values(brand).some(Boolean)?brand:null};
      const key=JSON.stringify(body); if(request.current?.key!==key)request.current={key,id:crypto.randomUUID()};
      const result=await platformRequest<ClinicDetail>(token,root,"POST",{...body,requestId:request.current.id});
      onCreated(result);
    }catch(e){setError(message(e));}finally{setBusy(false);}
  }
  return <div className="platform-layout"><div className="intro"><div><h1>Nueva veterinaria</h1><p>Creá una cuenta de clínica y la invitación de su propietario.</p></div></div>
    <form className="schedule-panel platform-create" onSubmit={submit}>
      <fieldset disabled={busy}><legend>Datos de la veterinaria</legend><ClinicFields/></fieldset>
      <fieldset disabled={busy}><legend>Propietario</legend><Field name="ownerEmail" label="Correo del propietario" required type="email" maxLength={254}/><p className="field-help">Se genera una invitación para este correo. El envío de emails sigue pendiente de SMTP.</p></fieldset>
      <fieldset disabled={busy}><legend>Marca blanca <small>Opcional</small></legend><BrandFields/><div className="platform-form-grid"><Field name="hostname" label="Dominio personalizado" placeholder="portal.veterinaria.com" maxLength={253}/></div><p className="field-help">El dominio quedará pendiente hasta que verifiques DNS y HTTPS en Render.</p></fieldset>
      <ErrorText error={error}/><div className="platform-actions"><button type="button" className="secondary" disabled={busy} onClick={onBack}>Cancelar</button><button type="submit" className="primary short" disabled={busy}>{busy?"Creando…":"Crear veterinaria"}<ArrowRight size={18}/></button></div>
    </form></div>;
}

function ClinicView({token,id,onBack}: {token:string;id:string;onBack:()=>void}) {
  const [clinic,setClinic]=useState<ClinicDetail|null>(null);const [error,setError]=useState("");const [notice,setNotice]=useState("");
  const [loading,setLoading]=useState(true);const [busy,setBusy]=useState(false);const [version,setVersion]=useState(0);
  const [tab,setTab]=useState("general");const [changeStatus,setChangeStatus]=useState(false);
  const [confirmedHost,setConfirmedHost]=useState<string|null>(null);
  const path=root+"/"+encodeURIComponent(id); const legacy="/api/clinics/"+encodeURIComponent(id);
  useEffect(()=>{const controller=new AbortController();setLoading(true);setError("");platformRequest<ClinicDetail>(token,path,"GET",undefined,controller.signal).then(c=>{if(!controller.signal.aborted)setClinic(c);}).catch(e=>{if(!controller.signal.aborted){setClinic(null);setError(message(e));}}).finally(()=>{if(!controller.signal.aborted)setLoading(false);});return()=>controller.abort();},[token,path,version]);
  async function run(label:string,fn:()=>Promise<unknown>,after?:()=>void){if(busy)return;setBusy(true);setNotice("");setError("");try{await fn();setNotice(label);after?.();setVersion(n=>n+1);}catch(e){setError(message(e));}finally{setBusy(false);}}
  function formAction(e:FormEvent<HTMLFormElement>,label:string,fn:(d:FormData)=>Promise<unknown>,reset=false){e.preventDefault();const form=e.currentTarget;const d=new FormData(form);void run(label,()=>fn(d),()=>{if(reset)form.reset();});}
  if(!clinic)return <section className="schedule-panel"><ErrorText error={error}/>{loading?<p role="status">Cargando ficha…</p>:<button className="secondary" onClick={onBack}>Volver al directorio</button>}</section>;
  const c=clinic;const lock=busy||loading;
  const portalUrl=c.portalSlug&&typeof window!=="undefined"?window.location.origin+"/v/"+c.portalSlug:"";
  return <div className="platform-layout">
    <div className="intro platform-intro"><div><button type="button" className="platform-text-button" onClick={onBack}><ArrowLeft size={16}/> Volver</button><div className="platform-title-row"><h1>{c.name}</h1><Status active={c.isActive}/></div><p>{c.address}</p></div><button className="secondary" disabled={lock} onClick={()=>setChangeStatus(v=>!v)}>{c.isActive?"Suspender clínica":"Reactivar clínica"}</button></div>
    {changeStatus&&<form className="schedule-panel platform-confirm" onSubmit={e=>formAction(e,c.isActive?"Veterinaria suspendida.":"Veterinaria reactivada.",async d=>{await platformRequest(token,path+"/status","PUT",{isActive:!c.isActive,reason:value(d,"reason")});setChangeStatus(false);},true)}>
      <h2>{c.isActive?"Suspender veterinaria":"Reactivar veterinaria"}</h2><p className="schedule-meta">{c.isActive?"Se restringirá el acceso a esta clínica, se revocarán las invitaciones pendientes y los dominios necesitarán una nueva verificación. No se borrarán datos.":"Se restaurará el acceso de las membresías activas. Los dominios e invitaciones deberán revisarse nuevamente."}</p>
      <Field name="reason" label="Motivo del cambio" required maxLength={500}/><div className="platform-actions"><button type="button" className="secondary" onClick={()=>setChangeStatus(false)}>Cerrar</button><button className="primary short" disabled={lock} type="submit">{c.isActive?"Confirmar suspensión":"Confirmar reactivación"}</button></div></form>}
    {notice&&<p className="notice" role="status">{notice}</p>}<ErrorText error={error}/>
    <div className="platform-tabbar" role="group" aria-label="Secciones de la ficha">
      {[[ "general","General"],["owners","Propietarios"],["branding","Marca y dominios"],["activity","Actividad"]].map(([key,label])=><button type="button" key={key} aria-pressed={tab===key} onClick={()=>{setTab(key);setConfirmedHost(null);}}>{label}</button>)}
    </div>
    {tab==="general"&&<><div className="platform-detail-metrics"><div className="schedule-panel"><Users size={21}/><strong>{c.staffCount}</strong><span>Personal habilitado</span></div><div className="schedule-panel"><Users size={21}/><strong>{c.clientCount}</strong><span>Clientes vinculados</span></div><div className="schedule-panel"><Globe size={21}/><strong>{c.activeDomainCount}</strong><span>Dominios activos</span></div></div>
      <Panel title="Datos de contacto" icon={<Building2 size={19}/>}><form onSubmit={e=>formAction(e,"Datos actualizados.",d=>platformRequest(token,legacy,"PUT",clinicData(d)))} key={c.id+JSON.stringify([c.name,c.address,c.phone,c.email])}><fieldset disabled={lock||!c.isActive}><ClinicFields clinic={c}/><div className="platform-actions"><button className="primary short" type="submit">Guardar cambios</button></div></fieldset></form>{!c.isActive&&<p className="field-help">Reactivá la clínica para editar sus datos.</p>}</Panel>
    </>}
    {tab==="owners"&&<><Panel title="Propietarios" icon={<Users size={19}/>}><div className="platform-records">{c.owners.length?c.owners.map(o=><div className="platform-record" key={o.userId}><div><strong>{o.fullName||o.email}</strong><small>{o.fullName?o.email:"Cuenta de propietario"}</small></div><Status active={o.isActive}/></div>):<p className="schedule-meta">Todavía no hay propietarios que hayan aceptado una invitación.</p>}</div>
      {c.isActive&&<form className="platform-inline-form" onSubmit={e=>formAction(e,"Invitación de propietario creada. Compartí el acceso por el canal acordado.",d=>platformRequest(token,legacy+"/invitations","POST",{email:value(d,"ownerEmail"),role:"owner"}),true)}><Field name="ownerEmail" label="Invitar propietario" type="email" required maxLength={254}/><button type="submit" className="primary short" disabled={lock}><Mail size={17}/> Crear invitación</button></form>}</Panel>
      <Panel title="Invitaciones" icon={<Mail size={19}/>}><div className="platform-records">{c.ownerInvitations.length?c.ownerInvitations.map(i=><div className="platform-record" key={i.id}><div><strong>{i.email}</strong><small>Vence {date(i.expiresAt)}</small></div><Tag status={i.status}/>{i.status==="pending"&&c.isActive&&<button type="button" className="secondary record-danger" disabled={lock} onClick={()=>{if(window.confirm("¿Revocar esta invitación pendiente?"))void run("Invitación revocada.",()=>platformRequest(token,legacy+"/invitations/"+i.id,"DELETE"));}}>Revocar</button>}</div>):<p className="schedule-meta">No hay invitaciones registradas.</p>}</div><p className="field-help">Las invitaciones todavía no se envían por correo automáticamente.</p></Panel></>}
    {tab==="general"&&portalUrl&&<Panel title="Portal gratuito" icon={<Globe size={19}/>}><p className="schedule-meta">Este enlace permite ingresar a la veterinaria sin comprar un dominio.</p>
      {c.isActive?<><a href={portalUrl} rel="noopener noreferrer" target="_blank" style={{overflowWrap:"anywhere"}}>{portalUrl}</a><div className="platform-actions"><button type="button" className="secondary" onClick={async()=>{try{await navigator.clipboard.writeText(portalUrl);setNotice("Enlace copiado.")}catch{setError("Seleccioná el enlace y copialo manualmente.")}}}>Copiar enlace</button><a href={portalUrl} target="_blank" rel="noopener noreferrer" className="primary short">Abrir portal</a></div></>:<p className="schedule-meta">Portal suspendido.</p>}</Panel>}
    {tab==="branding"&&<><Panel title="Identidad visual" icon={<Palette size={19}/>}><div className="platform-brand-preview"><span className="action-icon" style={{backgroundColor:c.branding.primaryColor||"#E8DBF4",color:c.branding.primaryColor?"white":"var(--accent)"}}><Stethoscope size={23}/></span><div><strong>{c.displayName}</strong><small>{c.branding.primaryColor||"Color predeterminado"} · {c.branding.secondaryColor||"Color secundario predeterminado"}</small></div></div><form key={JSON.stringify(c.branding)} onSubmit={e=>formAction(e,"Marca actualizada.",d=>platformRequest(token,legacy+"/branding","PUT",brandData(d)))}><fieldset disabled={lock||!c.isActive}><BrandFields brand={c.branding}/><div className="platform-actions"><button type="submit" className="primary short">Guardar marca</button></div></fieldset></form></Panel>
      <Panel title="Dominios personalizados" icon={<Globe size={19}/>}><div className="platform-records">{c.domains.length?c.domains.map(d=><div className="platform-domain" key={d.hostname}><div className="platform-record"><div><strong>{d.hostname}</strong><small>{d.verifiedAt?"Verificado "+date(d.verifiedAt):"DNS y HTTPS pendientes de confirmación"}</small></div><Tag status={d.status}/></div>{c.isActive&&<div className="platform-domain-actions">{d.status==="pending"&&<><label className="platform-check"><input type="checkbox" checked={confirmedHost===d.hostname} onChange={e=>setConfirmedHost(e.target.checked?d.hostname:null)}/> Confirmé DNS y HTTPS de este dominio en Render.</label><button className="secondary" type="button" disabled={lock||confirmedHost!==d.hostname} onClick={()=>void run("Dominio activado.",()=>platformRequest(token,legacy+"/domains/"+encodeURIComponent(d.hostname)+"/activate","POST",{confirmedInRender:true}),()=>setConfirmedHost(null))}>Activar dominio</button></>}{d.status==="disabled"?<button className="secondary" type="button" disabled={lock} onClick={()=>void run("Dominio reservado.",()=>platformRequest(token,legacy+"/domains","POST",{hostname:d.hostname}))}>Volver a registrar</button>:<button className="secondary record-danger" type="button" disabled={lock} onClick={()=>{if(window.confirm("¿Deshabilitar este dominio?"))void run("Dominio deshabilitado.",()=>platformRequest(token,legacy+"/domains/"+encodeURIComponent(d.hostname),"DELETE"));}}>Deshabilitar</button>}</div>}</div>):<p className="schedule-meta">No hay dominios registrados.</p>}</div>
      {c.isActive&&<form className="platform-inline-form" onSubmit={e=>formAction(e,"Dominio registrado como pendiente.",d=>platformRequest(token,legacy+"/domains","POST",{hostname:value(d,"hostname")}),true)}><Field name="hostname" label="Agregar dominio" required placeholder="portal.veterinaria.com" maxLength={253}/><button type="submit" className="primary short" disabled={lock}><CirclePlus size={17}/> Registrar</button></form>}<p className="field-help">El alta no cambia DNS ni compra dominios. Configurá el dominio en Render antes de activarlo.</p></Panel></>}
    {tab==="activity"&&<Panel title="Actividad de plataforma" icon={<ShieldCheck size={19}/>}><div className="platform-records">{c.events.length?c.events.map((e,index)=><div key={e.createdAt+e.action+index} className="platform-record"><div><strong>{labels[e.action]??e.action}</strong><small>{e.reason||"Alta de cuenta"} · {date(e.createdAt)}</small></div></div>):<p className="schedule-meta">No hay eventos de M04 registrados para esta clínica.</p>}</div></Panel>}
  </div>;
}

type DraftPlan={code:string;name:string;monthlyCents:number|null;consultationFeeBps:number|null;productFeeBps:number|null;features:string[];active:boolean};
function BillingPlans({token}:{token:string}){
  const [plans,setPlans]=useState<DraftPlan[]>([]),[error,setError]=useState(""),[busy,setBusy]=useState(false),[notice,setNotice]=useState("");
  const path="/api/platform/billing-plans";
  useEffect(()=>{const c=new AbortController();platformRequest<{plans:DraftPlan[]}>(token,path,"GET",undefined,c.signal).then(x=>{if(!c.signal.aborted)setPlans(x.plans)}).catch(e=>{if(!c.signal.aborted)setError(message(e))});return()=>c.abort()},[token]);
  async function save(e:FormEvent<HTMLFormElement>,plan:DraftPlan){
    e.preventDefault();setBusy(true);setError("");setNotice("");
    const f=new FormData(e.currentTarget);
    const amount=(key:string)=>{const raw=value(f,key);return raw===""?null:Math.round(Number(raw)*100)};
    try{const data=await platformRequest<{plans:DraftPlan[]}>(token,path+"/"+plan.code,"PUT",{name:value(f,"name"),monthlyCents:amount("monthly"),consultationFeeBps:amount("consultations"),productFeeBps:amount("products"),features:value(f,"features").split("\n").map(x=>x.trim()).filter(Boolean)});setPlans(data.plans);setNotice("Borrador guardado. No se activaron cobros.")}
    catch(e){setError(message(e))}finally{setBusy(false)}
  }
  return <Panel title="Planes de suscripción"><p className="field-help">Configurá precios y comisiones por plan. Los tres planes están desactivados; guardar no cobra ni crea suscripciones.</p>
    {plans.map(p=><form key={p.code+JSON.stringify(p)} className="plan-form" onSubmit={e=>void save(e,p)}>
      <h3>{p.name} · Borrador</h3>
      <label>Nombre <input name="name" required maxLength={80} defaultValue={p.name}/></label>
      <label>Abono mensual (ARS) <input name="monthly" type="number" min={1} max={1000000} step=".01" defaultValue={p.monthlyCents===null?"":p.monthlyCents/100}/></label>
      <label>Comisión consultas (%) <input name="consultations" type="number" min={0} max={30} step=".01" defaultValue={p.consultationFeeBps===null?"":p.consultationFeeBps/100}/></label>
      <label>Comisión tienda (%) <input name="products" type="number" min={0} max={30} step=".01" defaultValue={p.productFeeBps===null?"":p.productFeeBps/100}/></label>
      <label className="plan-features">Prestaciones (una por línea) <textarea name="features" rows={3} maxLength={5000} defaultValue={p.features.join("\n")}/></label>
      <button className="secondary" disabled={busy} type="submit">Guardar borrador</button>
    </form>)}
    <ErrorText error={error}/>{notice&&<p role="status">{notice}</p>}
  </Panel>
}

type SellerReviewStatus={enabled:boolean;clinicId:string;revision:string|null;sellerId:string|null;approvalPending:boolean;approved:boolean;expiresAt:string|null};
function SellerReview({token}:{token:string}){
  const [data,setData]=useState<SellerReviewStatus|null>(null),[error,setError]=useState(""),[busy,setBusy]=useState(false);
  const path="/api/platform/live-payments/review";
  async function load(){try{setData(await platformRequest<SellerReviewStatus>(token,path));setError("")}catch(e){setError(message(e))}}
  useEffect(()=>{void load()},[token]);
  async function approve(){
    if(!data?.revision||!data.sellerId||!data.approvalPending||busy)return;
    if(!window.confirm("¿Aprobar el vendedor "+data.sellerId+" para la clínica "+data.clinicId+"? Los cobros seguirán deshabilitados."))return;
    setBusy(true);setError("");
    try{setData(await platformRequest<SellerReviewStatus>(token,path,"POST",{revision:data.revision,sellerId:data.sellerId}))}
    catch(e){setError(message(e))}finally{setBusy(false)}
  }
  if(!data?.enabled&&!error)return null;
  return <section className="schedule-panel"><h2>Vinculación de Mercado Pago real</h2>
    <p>La aprobación no habilita cobros. Se requiere configurar el comprador del piloto por separado.</p>
    {data?.enabled&&<><p>Clínica: {data.clinicId}</p><p>{data.approved?"Vendedor aprobado":data.approvalPending?"Pendiente de aprobación":"Sin autorización vigente"}{data.sellerId?" · ID "+data.sellerId:""}</p>
    {data.expiresAt&&<p>Vencimiento: {date(data.expiresAt)}</p>}
    {data.approvalPending&&<button className="primary short" disabled={busy} onClick={()=>void approve()}>Aprobar vendedor</button>}</>}
    <button className="secondary" disabled={busy} onClick={()=>void load()}>Actualizar</button>
    {error&&<p role="alert" className="error">{error}</p>}
  </section>
}
