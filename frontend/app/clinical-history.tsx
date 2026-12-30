"use client";

import { useEffect, useState, type FormEvent } from "react";
import { ClipboardList, CirclePlus } from "lucide-react";
import { platformRequest as request } from "../lib/platform-api";

const types={consultation:"Consulta",vaccination:"Vacuna",treatment:"Tratamiento",correction:"Aclaración / corrección"} as const;
type Kind=keyof typeof types;
type Entry={id:string;clinicName:string;authorName:string;kind:Kind;occurredOn:string;title:string;familySummary:string;internalNote?:string|null;followUpOn:string|null;createdAt:string};
type Page={items:Entry[];total:number;limit:number;offset:number};
const PAGE=20;
const day=(value:string)=>new Date(value+"T12:00:00").toLocaleDateString("es-AR",{day:"numeric",month:"short",year:"numeric"});
const today=()=>{const d=new Date();return [d.getFullYear(),String(d.getMonth()+1).padStart(2,"0"),String(d.getDate()).padStart(2,"0")].join("-")};
const errorMessage=(e:unknown)=>e instanceof Error?e.message:"No pudimos completar la operación.";

export function ClinicalHistory({token,petId,clinicId,petName,onClose}:{token:string;petId:string;clinicId?:string;petName:string;onClose:()=>void}){
  const path=clinicId?"/api/clinics/"+clinicId+"/patients/"+petId+"/history":"/api/pets/"+petId+"/history";
  const [data,setData]=useState<Page|null>(null),[offset,setOffset]=useState(0),[version,setVersion]=useState(0);
  const [loading,setLoading]=useState(true),[busy,setBusy]=useState(false),[editing,setEditing]=useState(false);
  const [kind,setKind]=useState<Kind>("consultation"),[error,setError]=useState(""),[notice,setNotice]=useState("");
  useEffect(()=>{
    const abort=new AbortController();setData(null);setLoading(true);setError("");
    request<Page>(token,path+"?limit="+PAGE+"&offset="+offset,"GET",undefined,abort.signal)
      .then(x=>{if(!abort.signal.aborted)setData(x)})
      .catch(e=>{if(!abort.signal.aborted)setError(errorMessage(e))})
      .finally(()=>{if(!abort.signal.aborted)setLoading(false)});
    return()=>abort.abort();
  },[token,path,offset,version]);
  async function save(e:FormEvent<HTMLFormElement>){
    e.preventDefault();if(busy||!clinicId)return;
    const f=new FormData(e.currentTarget);
    setBusy(true);setError("");setNotice("");
    try{
      await request<Entry>(token,path,"POST",{kind,occurredOn:String(f.get("occurredOn")),title:String(f.get("title")).trim(),
        familySummary:String(f.get("familySummary")).trim(),internalNote:String(f.get("internalNote")).trim()||null,
        followUpOn:String(f.get("followUpOn"))||null});
      setEditing(false);setOffset(0);setVersion(v=>v+1);setNotice("Registro clínico guardado.");
    }catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  return <section className="clinical-history" aria-label={"Historia clínica de "+petName}>
    <div className="clinical-header"><div><h2><ClipboardList size={19}/> Historia clínica de {petName}</h2><p>{clinicId?"Registros de esta veterinaria.":"Indicaciones y registros compartidos por tus veterinarias."}</p></div>
      <button className="secondary" disabled={busy} onClick={onClose}>Cerrar historia</button></div>
    {clinicId&&data&&!editing&&<button className="primary short" onClick={()=>{setKind("consultation");setEditing(true);setNotice("");setError("")}}><CirclePlus size={17}/> Registrar atención</button>}
    {error&&<p className="error" role="alert">{error} {!editing&&<button className="secondary" onClick={()=>setVersion(v=>v+1)}>Reintentar</button>}</p>}
    {notice&&<p className="notice" role="status">{notice}</p>}
    {editing&&<form className="care-form" onSubmit={save}>
      <h3>Nuevo registro clínico</h3><p className="field-help">El registro queda firmado por tu cuenta. Para corregirlo, agregá una aclaración; no se sobrescribe el original.</p>
      <fieldset disabled={busy} className="schedule-fields clinical-fields">
        <div><label htmlFor="clinical-type">Tipo de registro</label><select id="clinical-type" value={kind} onChange={e=>setKind(e.target.value as Kind)}>{Object.entries(types).map(([id,label])=><option value={id} key={id}>{label}</option>)}</select></div>
        <div><label htmlFor="clinical-date">Fecha de atención</label><input name="occurredOn" id="clinical-date" type="date" min="1900-01-01" max={today()} defaultValue={today()} required/></div>
        <div><label htmlFor="clinical-title">{kind==="vaccination"?"Nombre de la vacuna":"Título del registro"}</label><input name="title" id="clinical-title" required maxLength={120} placeholder={kind==="vaccination"?"Vacuna aplicada":"Motivo de atención"}/></div>
        <div><label htmlFor="clinical-summary">Resumen e indicaciones para la familia</label><textarea name="familySummary" id="clinical-summary" required maxLength={4000} rows={4}/><p className="field-help">Visible para el dueño de la mascota.</p></div>
        <div><label htmlFor="clinical-note">Diagnóstico, tratamiento y notas internas (opcional)</label><textarea name="internalNote" id="clinical-note" maxLength={8000} rows={4}/><p className="field-help">Solo propietaria/o de clínica y personal veterinario autorizado de esta clínica.</p></div>
        <div><label htmlFor="clinical-followup">{kind==="vaccination"?"Próxima dosis (opcional)":"Próximo control (opcional)"}</label><input name="followUpOn" id="clinical-followup" type="date" max="2100-12-31"/></div>
      </fieldset>
      <div className="pet-form-actions"><button type="submit" className="primary short" disabled={busy}>{busy?"Guardando…":"Guardar registro"}</button><button type="button" className="secondary" disabled={busy} onClick={()=>{setEditing(false);setError("")}}>Cancelar</button></div>
    </form>}
    {loading?<p role="status">Cargando historia clínica…</p>:data?.items.length?<ul className="clinical-list">{data.items.map(r=><li key={r.id} className="clinical-entry">
      <div className="clinical-entry-header"><div><span className="clinical-kind">{types[r.kind]}</span><h3>{r.title}</h3><p className="schedule-meta">{day(r.occurredOn)} · {r.clinicName} · {r.authorName}</p></div></div>
      <h4>Indicaciones para la familia</h4><p className="clinical-content">{r.familySummary}</p>
      {clinicId&&r.internalNote&&<><h4>Nota interna</h4><p className="clinical-content clinical-private">{r.internalNote}</p></>}
      {r.followUpOn&&<p className="clinical-followup"><strong>{r.kind==="vaccination"?"Próxima dosis":"Próximo control"}:</strong> {day(r.followUpOn)}</p>}
    </li>)}</ul>:data&&!editing?<p className="notice">Todavía no hay registros clínicos.</p>:null}
    {data&&(data.total>PAGE||offset>0)&&<div className="platform-actions"><span className="schedule-meta">{offset+1} – {Math.min(offset+data.items.length,data.total)} de {data.total}</span><button className="secondary" disabled={loading||busy||offset===0} onClick={()=>setOffset(Math.max(0,offset-PAGE))}>Anterior</button><button className="secondary" disabled={loading||busy||offset+PAGE>=data.total} onClick={()=>setOffset(offset+PAGE)}>Siguiente</button></div>}
  </section>
}
