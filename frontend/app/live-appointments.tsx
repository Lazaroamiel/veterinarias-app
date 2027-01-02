"use client";

import { useEffect, useState, type FormEvent } from "react";
import { CalendarPlus, CalendarDays, Clock3, Video } from "lucide-react";
import { AppointmentCalendar, AppointmentDay } from "./appointment-calendar";
import { platformRequest as request } from "../lib/platform-api";
import { useTestPayments, TestPaymentSettings, TestPaymentCard } from "./test-payments";
import { useLivePayments, LivePaymentSettings, LivePaymentCard } from "./live-payments";

type Clinic={clinicId:string;clinicName:string;role:string};
type Provider={id:string;name:string};
type Modality="in-person"|"virtual";
type Status="pending"|"confirmed"|"cancelled"|"expired"|"completed"|"no_show";
type Appointment={id:string;slotId:string;clinicId:string;clinicName:string;petId:string;petName:string;providerName:string;startsAt:string;endsAt:string;modality:Modality;status:Status;reviewUntil:string;clientName?:string;meetingUrl?:string|null};
type Slot={id:string;providerId:string;providerName:string;startsAt:string;endsAt:string;modality:Modality;availability:"available"|"reserved"|"withdrawn"|"past"|"unavailable";appointment?:Appointment|null};
type Pet={id:string;name:string;clinics:{clinicId:string;isAvailable:boolean}[]};
const modes:Record<Modality,string>={"in-person":"Presencial",virtual:"Virtual"};
const statuses:Record<Status,string>={pending:"Pendiente de confirmación",confirmed:"Confirmado",cancelled:"Cancelado",expired:"Vencido",completed:"Atendido",no_show:"Ausente"};
const slotLabels:Record<Slot["availability"],string>={available:"Disponible",reserved:"Reservado",withdrawn:"Retirado",past:"Finalizado",unavailable:"No disponible"};
const dayKey=(v:Date)=>[v.getFullYear(),String(v.getMonth()+1).padStart(2,"0"),String(v.getDate()).padStart(2,"0")].join("-");
const time=(s:string)=>new Date(s).toLocaleTimeString("es-AR",{hour:"2-digit",minute:"2-digit"});
const dateTime=(s:string)=>new Date(s).toLocaleString("es-AR",{day:"numeric",month:"short",hour:"2-digit",minute:"2-digit"});
const dateOf=(s:string)=>dayKey(new Date(s));
const errorText=(e:unknown)=>e instanceof Error?e.message:"No pudimos completar la operación.";
const active=(s:Status)=>s==="pending"||s==="confirmed";
function range(d:Date,month=false){
  const from=month?new Date(d.getFullYear(),d.getMonth(),1):new Date(d.getFullYear(),d.getMonth(),d.getDate());
  const to=month?new Date(d.getFullYear(),d.getMonth()+1,1):new Date(d.getFullYear(),d.getMonth(),d.getDate()+1);
  return new URLSearchParams({from:from.toISOString(),to:to.toISOString()}).toString();
}
const schedule=(cid:string)=>"/api/clinics/"+cid+"/schedule";
function transition(a:Appointment,action:string){return "/api/clinics/"+a.clinicId+"/appointments/"+a.id+"/"+action}
function useRemote<T>(token:string,path:string|null,version:number) {
  const [data,setData]=useState<T|null>(null),[loading,setLoading]=useState(false),[error,setError]=useState("");
  useEffect(()=>{
    const ctl=new AbortController(); setData(null);setError("");setLoading(!!path);
    if(path) request<T>(token,path,"GET",undefined,ctl.signal).then(v=>{if(!ctl.signal.aborted)setData(v)})
      .catch(e=>{if(!ctl.signal.aborted)setError(errorText(e))}).finally(()=>{if(!ctl.signal.aborted)setLoading(false)});
    return()=>ctl.abort();
  },[token,path,version]);
  return {data,loading,error};
}
function useMutations(token:string){
  const [version,setVersion]=useState(0),[busy,setBusy]=useState(false),[error,setError]=useState(""),[notice,setNotice]=useState("");
  const refresh=()=>setVersion(v=>v+1);
  async function mutate(path:string,method:string,body:unknown,success:string,done?:()=>void){
    if(busy)return;
    setBusy(true);setError("");setNotice("");
    try{await request(token,path,method,body);setNotice(success);done?.();refresh()}
    catch(e){setError(errorText(e));refresh()}
    finally{setBusy(false)}
  }
  return {version,busy,error,notice,refresh,mutate};
}
function Feedback({loading,error,notice,refresh}:{loading?:boolean;error?:string;notice?:string;refresh:()=>void}){
  return <>{error&&<p className="error" role="alert">{error} <button type="button" className="secondary" onClick={refresh}>Actualizar</button></p>}{notice&&<p className="notice" role="status">{notice}</p>}{loading&&<p className="schedule-meta" role="status">Cargando agenda…</p>}</>;
}
function ClinicPicker({clinics,selected,onChange,id}:{clinics:Clinic[];selected:string;onChange:(s:string)=>void;id:string}){
  return <div className="schedule-panel schedule-fields"><div><label htmlFor={id}>Veterinaria</label><select id={id} value={selected} onChange={e=>onChange(e.target.value)}>{clinics.map(c=><option value={c.clinicId} key={c.clinicId}>{c.clinicName}</option>)}</select></div></div>;
}
function Status({status}:{status:Status}){return <span className={"live-turn-tag live-turn-"+status}>{statuses[status]}</span>}
const validMeet=(url:unknown):url is string=>typeof url==="string"&&/^https:\/\/meet\.google\.com\/[a-z]{3}-[a-z]{4}-[a-z]{3}$/.test(url);
function MeetingLink({a,staff,busy,onMeeting,automatic}:{a:Appointment;staff:boolean;busy:boolean;onMeeting?:(a:Appointment,url?:string)=>void;automatic?:boolean}){
  const [url,setUrl]=useState("");
  if(a.status!=="confirmed"||a.modality!=="virtual"||Date.parse(a.endsAt)+30*60*1000<=Date.now())return null;
  if(validMeet(a.meetingUrl))return <div className="schedule-actions"><a className="primary short" href={a.meetingUrl} target="_blank" rel="noopener noreferrer"><Video size={18}/> Ingresar a videollamada</a><span className="schedule-meta">El profesional admite a los participantes en Google Meet.</span></div>;
  return staff?<section className="schedule-panel meet-room"><strong>Videollamada pendiente</strong>
    {automatic&&<button className="secondary" type="button" disabled={busy} onClick={()=>onMeeting?.(a)}>Generar con Google Meet</button>}
    <p className="schedule-meta">También podés crear una reunión nueva en <a href="https://meet.google.com/" target="_blank" rel="noopener noreferrer">Google Meet</a> y guardar su enlace. No reutilices una sala de otro turno.</p>
    <form className="platform-inline-form" onSubmit={e=>{e.preventDefault();if(validMeet(url.trim()))onMeeting?.(a,url.trim())}}>
      <label htmlFor={"meet-"+a.id}>Enlace de Google Meet<input id={"meet-"+a.id} type="url" placeholder="https://meet.google.com/abc-defg-hij" value={url} onChange={e=>setUrl(e.target.value)} required maxLength={80}/></label>
      <button type="submit" className="primary short" disabled={busy||!validMeet(url.trim())}>Guardar enlace</button>
    </form>
  </section>:<p className="schedule-meta">La veterinaria aún no publicó el enlace de videollamada.</p>;
}
function AppointmentCard({a,staff,busy,onAction,onMeeting,automatic}:{a:Appointment;staff:boolean;busy:boolean;onAction:(a:Appointment,action:string)=>void;onMeeting?:(a:Appointment,url?:string)=>void;automatic?:boolean}){
  const future=Date.parse(a.startsAt)>Date.now();
  return <article className="schedule-record live-turn-card">
    <div className="schedule-record-heading"><h3>{a.petName}</h3><Status status={a.status}/></div>
    <p><Clock3 size={15}/> {dateTime(a.startsAt)} – {time(a.endsAt)}</p>
    <p>{a.providerName} · {modes[a.modality]}</p><p className="schedule-meta">{staff?a.clientName:a.clinicName}</p>
    {a.status==="pending"&&<p className="schedule-meta">Confirmación hasta {dateTime(a.reviewUntil)}</p>}
    <MeetingLink a={a} staff={staff} busy={busy} onMeeting={onMeeting} automatic={automatic}/>
    <div className="schedule-actions">
      {staff&&a.status==="pending"&&future&&<button type="button" className="primary short" disabled={busy} onClick={()=>onAction(a,"confirm")}>Confirmar turno</button>}
      {active(a.status)&&(staff||future)&&<button type="button" className="secondary record-danger" disabled={busy} onClick={()=>{if(window.confirm("¿Cancelar este turno?"))onAction(a,"cancel")}}>Cancelar turno</button>}
      {staff&&a.status==="confirmed"&&!future&&<><button type="button" className="primary short" disabled={busy} onClick={()=>onAction(a,"complete")}>Marcar atendido</button><button type="button" className="secondary" disabled={busy} onClick={()=>onAction(a,"no-show")}>Marcar ausente</button></>}
    </div>
  </article>;
}
function AvailabilityForm({providers,date,busy,onPublish,onCancel}:{providers:Provider[];date:Date;busy:boolean;onPublish:(body:unknown,date:Date)=>void;onCancel:()=>void}){
  function submit(e:FormEvent<HTMLFormElement>){
    e.preventDefault();const f=new FormData(e.currentTarget);const start=new Date(String(f.get("start")));
    if(!Number.isFinite(start.getTime()))return;
    onPublish({providerId:String(f.get("provider")),startsAt:start.toISOString(),minutes:Number(f.get("minutes")),count:Number(f.get("count")),modality:String(f.get("modality"))},start);
  }
  return <form className="schedule-panel live-turn-form" onSubmit={submit}>
    <h2>Publicar disponibilidad</h2>
    {!providers.length?<p className="notice">No hay profesionales activos. Invitá a un veterinario primero.</p>:<>
      <fieldset className="schedule-fields" disabled={busy}>
        <div><label htmlFor="slot-provider">Profesional</label><select id="slot-provider" name="provider" required>{providers.map(p=><option value={p.id} key={p.id}>{p.name}</option>)}</select></div>
        <div><label htmlFor="slot-mode">Modalidad</label><select id="slot-mode" name="modality"><option value="in-person">Presencial</option><option value="virtual">Virtual</option></select></div>
        <div><label htmlFor="slot-start">Fecha y hora de inicio</label><input name="start" id="slot-start" type="datetime-local" defaultValue={dayKey(date)+"T09:00"} required/></div>
        <div><label htmlFor="slot-duration">Duración (minutos)</label><input id="slot-duration" name="minutes" type="number" min={15} max={180} defaultValue={30} required/></div>
        <div><label htmlFor="slot-count">Cantidad de horarios consecutivos</label><input id="slot-count" name="count" type="number" min={1} max={16} defaultValue={1} required/></div>
      </fieldset>
      <p className="field-help">Hasta 12 horas por bloque. Las horas se muestran en la zona horaria de tu dispositivo.</p>
    </>}
    <div className="pet-form-actions">
      {providers.length>0&&<button type="submit" className="primary short" disabled={busy}>Publicar horarios</button>}
      <button type="button" className="secondary" disabled={busy} onClick={onCancel}>Cerrar</button>
    </div>
  </form>;
}
type MeetConnection={connected:boolean;automatic:boolean;origin:string|null};
const connectionPath=(cid:string)=>"/api/clinics/"+cid+"/meet/connection";
function MeetConnectionPanel({token,clinicId,data,onRefresh}:{token:string;clinicId:string;data:MeetConnection|null;onRefresh:()=>void}){
  const [busy,setBusy]=useState(false),[error,setError]=useState("");
  async function connect(){
    setBusy(true);setError("");
    try{
      const r=await request<{url:string;state:string}>(token,connectionPath(clinicId)+"/start","POST");
      const target=new URL(r.url);
      if(target.origin!=="https://accounts.google.com"||target.pathname!=="/o/oauth2/v2/auth")throw new Error("No pudimos iniciar la conexión.");
      sessionStorage.setItem("vet-meet-pending",JSON.stringify({clinicId,state:r.state,returnPath:window.location.pathname}));
      window.location.assign(target.href);
    }catch(e){setError(errorText(e));setBusy(false)}
  }
  async function disconnect(){
    if(!window.confirm("¿Desconectar Google Meet en esta veterinaria? Los enlaces existentes no se eliminan."))return;
    setBusy(true);setError("");
    try{await request(token,connectionPath(clinicId),"DELETE");onRefresh()}catch(e){setError(errorText(e))}finally{setBusy(false)}
  }
  if(!data)return null;
  const canonical=data.origin===window.location.origin;
  return <section className="schedule-panel meet-connection">
    <h2><Video size={19}/> Google Meet</h2>
    {!data.automatic?<p className="schedule-meta">La generación automática aún no está habilitada por la plataforma. Podés guardar enlaces manualmente.</p>:<>
      <p className="schedule-meta">{data.connected?"Tu cuenta Google está vinculada a esta veterinaria.":"Vinculá tu cuenta Google para generar salas al confirmar un turno virtual."}</p>
      <div className="schedule-actions">{canonical?<button className="secondary" disabled={busy} onClick={connect}>{data.connected?"Volver a conectar Google":"Conectar Google Meet"}</button>:data.origin&&<a className="secondary" href={data.origin} target="_blank" rel="noopener noreferrer">Configurar en el portal principal</a>}
      {data.connected&&<button className="secondary" disabled={busy} onClick={disconnect}>Desconectar</button>}</div>
    </>}
    {error&&<p role="alert" className="error">{error}</p>}
  </section>;
}
export function StaffAgenda({token,clinics,initialClinicId}:{token:string;clinics:Clinic[];initialClinicId?:string}){
  const [cid,setCid]=useState(initialClinicId||clinics[0]?.clinicId||"");
  const current=clinics.find(c=>c.clinicId===cid)??clinics[0];
  return <>
    <div className="intro"><div><h1>Agenda</h1><p>Publicá horarios, confirmá solicitudes y gestioná los turnos de tu clínica.</p></div></div>
    {current?<><ClinicPicker clinics={clinics} selected={current.clinicId} onChange={setCid} id="agenda-clinic"/><StaffCalendar key={current.clinicId} token={token} clinicId={current.clinicId} providerRole={["owner","veterinarian"].includes(current.role)} owner={current.role==="owner"}/></>:<p className="notice">No tenés veterinarias asignadas.</p>}
  </>;
}
function StaffCalendar({token,clinicId,providerRole,owner}:{token:string;clinicId:string;providerRole:boolean;owner:boolean}){
  const [date,setDate]=useState(()=>new Date()),[provider,setProvider]=useState(""),[showForm,setShowForm]=useState(false);
  const m=useMutations(token);
  const providers=useRemote<Provider[]>(token,schedule(clinicId)+"/providers",m.version);
  const selectedProvider=providers.data?.some(p=>p.id===provider)?provider:"";
  const slots=useRemote<Slot[]>(token,schedule(clinicId)+"/slots?"+range(date)+(selectedProvider?"&providerId="+encodeURIComponent(selectedProvider):""),m.version);
  const rows=slots.data??[];
  const testPayments=useTestPayments(token,clinicId);
  const {enabled:livePayments,paymentsEnabled}=useLivePayments(token,clinicId);
  const connection=useRemote<MeetConnection>(token,providerRole?connectionPath(clinicId):null,m.version);
  const integration=useRemote<{automatic:boolean}>(token,"/api/meet/status",m.version);
  const onMeeting=(a:Appointment,url?:string)=>void m.mutate(transition(a,"meeting")+(url?"":"/generate"),url?"PUT":"POST",url?{url}:undefined,"Enlace de videollamada guardado.");
  const onAction=(a:Appointment,action:string)=>void m.mutate(transition(a,action),"POST",undefined,({confirm:"Turno confirmado.",cancel:"Turno cancelado.",complete:"Atención registrada.", "no-show":"Ausencia registrada."} as Record<string,string>)[action]);
  return <div className="live-schedule">
    {providerRole&&<MeetConnectionPanel token={token} clinicId={clinicId} data={connection.data} onRefresh={m.refresh}/>}
    {livePayments&&owner&&<LivePaymentSettings token={token} clinicId={clinicId}/>}
    {!livePayments&&testPayments&&owner&&<TestPaymentSettings token={token} clinicId={clinicId}/>}
    <div className="schedule-panel live-agenda-toolbar"><button type="button" className="primary short" disabled={m.busy||providers.loading} onClick={()=>setShowForm(v=>!v)}><CalendarPlus size={18}/> Publicar disponibilidad</button>
      <div className="schedule-fields"><label htmlFor="agenda-professional">Profesional</label><select id="agenda-professional" value={selectedProvider} onChange={e=>setProvider(e.target.value)}><option value="">Todos</option>{providers.data?.map(p=><option key={p.id} value={p.id}>{p.name}</option>)}</select></div>
      <button type="button" className="secondary" disabled={m.busy} onClick={m.refresh}>Actualizar agenda</button></div>
    {showForm&&<AvailabilityForm key={dayKey(date)} providers={providers.data??[]} date={date} busy={m.busy} onPublish={(body,start)=>void m.mutate(schedule(clinicId)+"/slots","POST",body,"Horarios publicados.",()=>{setDate(start);setShowForm(false);setProvider("")})} onCancel={()=>setShowForm(false)}/>}
    <Feedback loading={slots.loading||providers.loading} error={m.error||slots.error||providers.error} notice={m.notice} refresh={m.refresh}/>
    <div className="appointments-layout">
      <AppointmentCalendar now={Date.now()} selectedDate={date} onSelectDate={setDate} dates={[]} entryLabel={{singular:"horario",plural:"horarios"}}/>
      <AppointmentDay selectedDate={date}>
        {!slots.loading&&!slots.error&&!rows.length&&<p className="appointment-empty">No hay horarios publicados para este día.</p>}
        <div className="schedule-stack">{rows.map(s=><article className="schedule-record" key={s.id}>
          <div className="schedule-record-heading"><h3>{time(s.startsAt)} – {time(s.endsAt)}</h3><span className={"live-turn-tag "+(s.availability==="available"?"live-turn-confirmed":"")}>{slotLabels[s.availability]}</span></div>
          <p className="schedule-meta">{s.providerName} · {modes[s.modality]}</p>
          {s.appointment&&<AppointmentCard a={s.appointment} staff busy={m.busy} onAction={onAction} onMeeting={onMeeting} automatic={integration.data?.automatic===true}/>}
          {paymentsEnabled&&s.appointment&&<LivePaymentCard token={token} clinicId={clinicId} appointmentId={s.appointment.id} staff version={m.version}/>}
          {!livePayments&&testPayments&&s.appointment&&<TestPaymentCard token={token} clinicId={clinicId} appointmentId={s.appointment.id} staff version={m.version}/>}
          {["available","unavailable"].includes(s.availability)&&Date.parse(s.startsAt)>Date.now()&&<button className="secondary" type="button" disabled={m.busy} onClick={()=>{if(window.confirm("¿Retirar este horario de la agenda?"))void m.mutate(schedule(clinicId)+"/slots/"+s.id,"DELETE",undefined,"Horario retirado.")}}>Retirar horario</button>}
        </article>)}</div>
      </AppointmentDay>
    </div>
  </div>;
}

export function FamilyAppointments({token,clinics,onPets,virtualOnly=false}:{token:string;clinics:Clinic[];onPets:()=>void;virtualOnly?:boolean}){
  const [booking,setBooking]=useState(false),[date,setDate]=useState(()=>new Date());
  const m=useMutations(token);
  const testPayments=useTestPayments(token,clinics[0]?.clinicId??"");
  const {enabled:livePayments,paymentsEnabled}=useLivePayments(token,clinics[0]?.clinicId??"");
  const mine=useRemote<Appointment[]>(token,"/api/appointments?"+range(date,true),m.version);
  const rows=(mine.data??[]).filter(a=>!virtualOnly||a.modality==="virtual"), selected=rows.filter(a=>dateOf(a.startsAt)===dayKey(date)), other=rows.filter(a=>dateOf(a.startsAt)!==dayKey(date));
  return <>
    <div className="intro"><div><h1>{virtualOnly?"Consultas virtuales":"Mis turnos"}</h1><p>{virtualOnly?"Consultá tus videollamadas y accedé a los enlaces confirmados.":"Elegí un horario para tu mascota y consultá el estado de tus solicitudes."}</p></div>{!virtualOnly&&<button type="button" className="primary short" onClick={()=>setBooking(v=>!v)}><CalendarPlus size={18}/> {booking?"Ver mis turnos":"Solicitar turno"}</button>}</div>
    {booking?<Booking token={token} clinics={clinics} onPets={onPets} onBooked={(a)=>{setDate(new Date(a.startsAt));setBooking(false);m.refresh()}}/>:<>
      <Feedback loading={mine.loading} error={m.error||mine.error} notice={m.notice} refresh={m.refresh}/>
      <div className="appointments-layout">
        <AppointmentCalendar now={Date.now()} selectedDate={date} onSelectDate={setDate} dates={rows.map(a=>Date.parse(a.startsAt))} entryLabel={{singular:"turno",plural:"turnos"}}/>
        <AppointmentDay selectedDate={date}>{!mine.loading&&!selected.length&&<p className="appointment-empty">No hay turnos para este día.</p>}
          <div className="schedule-stack">{selected.map(a=><div key={a.id}><AppointmentCard a={a} staff={false} busy={m.busy} onAction={(a,action)=>void m.mutate(transition(a,action),"POST",undefined,"Turno cancelado.")}/>{paymentsEnabled&&a.clinicId===clinics[0]?.clinicId&&<LivePaymentCard token={token} clinicId={a.clinicId} appointmentId={a.id} staff={false} version={m.version}/>}{!livePayments&&testPayments&&a.clinicId===clinics[0]?.clinicId&&<TestPaymentCard token={token} clinicId={a.clinicId} appointmentId={a.id} staff={false} version={m.version}/>}</div>)}</div>
        </AppointmentDay>
      </div>
      {!!other.length&&<section className="schedule-panel live-other-turns"><h2>Otros turnos del mes</h2><div className="schedule-stack">{other.map(a=><button key={a.id} className="secondary patient-turn-shortcut" onClick={()=>setDate(new Date(a.startsAt))}><CalendarDays size={16}/> {a.petName} · {dateTime(a.startsAt)} · {statuses[a.status]}</button>)}</div></section>}
    </>}
  </>;
}
function Booking({token,clinics,onPets,onBooked}:{token:string;clinics:Clinic[];onPets:()=>void;onBooked:(a:Appointment)=>void}){
  const [cid,setCid]=useState(clinics[0]?.clinicId??""),[date,setDate]=useState(()=>new Date()),[mode,setMode]=useState(""),[petId,setPetId]=useState(""),[choice,setChoice]=useState("");
  const [busy,setBusy]=useState(false),[error,setError]=useState(""),[version,setVersion]=useState(0);
  const clinic=clinics.find(c=>c.clinicId===cid)??clinics[0];
  const pets=useRemote<{items:Pet[]}>(token,"/api/pets?limit=100&offset=0",version);
  const slots=useRemote<Slot[]>(token,clinic?schedule(clinic.clinicId)+"/slots?"+range(date):null,version);
  const eligible=pets.data?.items.filter(p=>p.clinics.some(c=>c.clinicId===clinic?.clinicId&&c.isAvailable))??[];
  const selectedPet=eligible.find(p=>p.id===petId)??(eligible.length===1?eligible[0]:undefined);
  const available=(slots.data??[]).filter(s=>(!mode||s.modality===mode)&&s.availability==="available");
  const selected=available.find(s=>s.id===choice);
  async function book(e:FormEvent<HTMLFormElement>){
    e.preventDefault();if(!clinic||!selected||!selectedPet||busy)return;setBusy(true);setError("");
    try{const a=await request<Appointment>(token,schedule(clinic.clinicId)+"/slots/"+selected.id+"/reserve","POST",{petId:selectedPet.id});onBooked(a)}
    catch(e){setError(errorText(e));setVersion(v=>v+1);setChoice("")}finally{setBusy(false)}
  }
  if(!clinic)return <p className="notice">Ingresá desde el portal de tu veterinaria y registrá una mascota para solicitar un turno.</p>;
  return <form className="live-schedule live-booking" onSubmit={book}>
    <ClinicPicker clinics={clinics} selected={clinic.clinicId} id="booking-clinic" onChange={v=>{setCid(v);setPetId("");setChoice("")}}/>
    <div className="schedule-panel schedule-fields">
      <div><label htmlFor="booking-pet">Mascota</label><select id="booking-pet" value={selectedPet?.id??""} onChange={e=>setPetId(e.target.value)} required><option value="">Elegí una mascota</option>{eligible.map(p=><option key={p.id} value={p.id}>{p.name}</option>)}</select>
        {!pets.loading&&!pets.error&&!eligible.length&&<p className="field-help">Registrá una mascota en esta veterinaria. <button type="button" className="secondary" onClick={onPets}>Ir a mis mascotas</button></p>}</div>
      <div><label htmlFor="booking-mode">Modalidad</label><select id="booking-mode" value={mode} onChange={e=>{setMode(e.target.value);setChoice("")}}><option value="">Todas</option><option value="in-person">Presencial</option><option value="virtual">Virtual</option></select></div>
    </div>
    <Feedback loading={slots.loading||pets.loading} error={error||slots.error||pets.error} refresh={()=>setVersion(v=>v+1)}/>
    <div className="appointments-layout">
      <AppointmentCalendar now={Date.now()} selectedDate={date} onSelectDate={d=>{setDate(d);setChoice("")}} dates={[]} entryLabel={{singular:"horario",plural:"horarios"}}/>
      <AppointmentDay selectedDate={date}>
        {!slots.loading&&!available.length&&<p className="appointment-empty">No hay horarios disponibles para este día.</p>}
        <div className="schedule-stack">{available.map(s=><label key={s.id} className={"schedule-record live-slot-option"+(choice===s.id?" chosen":"")}>
          <input type="radio" name="slot" value={s.id} checked={choice===s.id} onChange={()=>setChoice(s.id)} required/>
          <span><strong>{time(s.startsAt)} – {time(s.endsAt)}</strong><span className="schedule-meta">{s.providerName} · {modes[s.modality]}</span></span></label>)}</div>
      </AppointmentDay>
    </div>
    <div className="schedule-panel"><p>La clínica debe confirmar la solicitud. No se procesa ningún pago desde este módulo. Las horas se muestran en la zona horaria de tu dispositivo.</p><button type="submit" className="primary short" disabled={busy||!selected||!selectedPet}>{busy?"Solicitando…":"Confirmar solicitud"}</button></div>
  </form>;
}
