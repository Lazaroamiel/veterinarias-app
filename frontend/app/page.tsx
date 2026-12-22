"use client";

import { useEffect, useState, type FormEvent } from "react";
import { ArrowRight, CalendarDays, ChevronDown, CirclePlus, ClipboardList, Home, LogOut, PawPrint, ShieldCheck, Stethoscope, Users, UserRound, Video, Wallet, type LucideIcon } from "lucide-react";
import { auth, getProfile, type Profile, type Role } from "../lib/session";

type Section = { id: string; label: string; icon: LucideIcon; description: string };
const sections: Record<Role, Section[]> = {
  client: [
    {id:"home", label:"Inicio", icon:Home, description:"Tu espacio para cuidar a tus mascotas."},
    {id:"pets", label:"Mis mascotas", icon:PawPrint, description:"Acá estarán los perfiles, vacunas y antecedentes de tus mascotas."},
    {id:"appointments", label:"Mis turnos", icon:CalendarDays, description:"Acá podrás consultar y reservar tus próximos turnos."},
    {id:"consultations", label:"Consultas", icon:Video, description:"Acá encontrarás el historial de consultas y los accesos a videollamadas."},
  ],
  admin: [
    {id:"home", label:"Inicio", icon:Home, description:"Organizá la atención de tu veterinaria."},
    {id:"patients", label:"Pacientes", icon:PawPrint, description:"Acá estarán las fichas de los pacientes de tu clínica."},
    {id:"agenda", label:"Agenda", icon:CalendarDays, description:"Acá podrás configurar horarios y administrar turnos."},
    {id:"team", label:"Equipo", icon:Users, description:"Acá administrarás los profesionales de la clínica."},
    {id:"payments", label:"Pagos", icon:Wallet, description:"Acá se mostrarán cobros y comisiones cuando se integre Mercado Pago."},
  ],
};

function Brand(){return <div className="brand"><span className="brand-mark"><PawPrint size={24}/></span><span>Veterinarias<span className="brand-dot">.</span></span></div>}

export default function Page() {
  const [profile,setProfile] = useState<Profile|null>(null);
  const [section,setSection] = useState("home");
  const [ready,setReady] = useState(false);
  const [busy,setBusy] = useState(false);
  const [email,setEmail] = useState("");
  const [password,setPassword] = useState("");
  const [error,setError] = useState("");
  useEffect(()=>{
    let active = true;
    async function restore(){
      try {
        if (auth) {
          const {data:{session}} = await auth.auth.getSession();
          if(session && active) setProfile(await getProfile(session.access_token));
        } else {
          const raw = sessionStorage.getItem("vet-demo-role");
          if (active && (raw==="admin" || raw==="client")) setProfile({role:raw,email:"demo@ejemplo.invalid"});
        }
      } catch { if(active) setError("No pudimos recuperar la sesión."); }
      finally { if(active) setReady(true); }
    }
    void restore();
    return ()=>{active=false};
  },[]);
  function demo(role:Role){
    sessionStorage.setItem("vet-demo-role",role);
    setProfile({role,email:"demo@ejemplo.invalid"}); setSection("home"); setError("");
  }
  async function login(e:FormEvent<HTMLFormElement>){
    e.preventDefault(); if(!auth)return;
    setBusy(true);setError("");
    try{
      const {data,error:signError}=await auth.auth.signInWithPassword({email,password});
      if(signError||!data.session) throw new Error("Usuario o contraseña incorrectos.");
      const verified=await getProfile(data.session.access_token);
      setProfile(verified);setSection("home");setPassword("");
    } catch(e){await auth.auth.signOut();setError(e instanceof Error?e.message:"No se pudo iniciar sesión.");}
    finally{setBusy(false);}
  }
  async function logout(){
    if(auth)await auth.auth.signOut();
    sessionStorage.removeItem("vet-demo-role");setProfile(null);setSection("home");setError("");
  }
  if(!ready)return <main className="loading" aria-busy="true">Cargando portal…</main>;
  if(!profile)return <main className="login-shell">
    <section className="welcome"><Brand/><div className="welcome-content"><span className="welcome-icon"><Stethoscope size={46} strokeWidth={1.5}/></span><h1>Una atención más cercana.</h1><p>Un espacio para conectar mascotas, familias y profesionales veterinarios.</p><div className="welcome-foot"><ShieldCheck size={17}/> El cuidado empieza con una buena organización.</div></div></section>
    <section className="login-panel"><div className="login-content"><div className="eyebrow">PORTAL DE ATENCIÓN</div><h2>Bienvenido</h2><p className="muted">Ingresá a tu espacio.</p>
    {auth ? <form onSubmit={login}><label htmlFor="email">Correo electrónico</label><input id="email" required type="email" value={email} onChange={e=>setEmail(e.target.value)} autoComplete="email"/><label htmlFor="password">Contraseña</label><input id="password" required type="password" value={password} onChange={e=>setPassword(e.target.value)} autoComplete="current-password"/><button className="primary" disabled={busy}>{busy?"Ingresando…":"Iniciar sesión"}<ArrowRight size={19}/></button></form> : <><div className="demo-note"><ShieldCheck size={18}/><span>Vista de prueba con datos ficticios. El inicio de sesión real se conectará a Supabase y al backend.</span></div><button className="role-option" onClick={()=>demo("client")}><span className="role-icon"><UserRound size={24}/></span><span><strong>Soy cliente</strong><small>Mis mascotas y turnos</small></span><ArrowRight size={19}/></button><button className="role-option" onClick={()=>demo("admin")}><span className="role-icon"><Stethoscope size={24}/></span><span><strong>Soy administrador</strong><small>Gestionar la veterinaria</small></span><ArrowRight size={19}/></button></>}
    {error&&<p className="error" role="alert">{error}</p>}<p className="version">Versión inicial · v0.1</p></div></section>
  </main>;
  const menu=sections[profile.role]; const current=menu.find(s=>s.id===section)??menu[0];const Icon=current.icon;
  const isAdmin=profile.role==="admin";
  return <div className="app-shell">
    <aside className="sidebar"><Brand/><div className="nav-label">ESPACIO {isAdmin?"VETERINARIO":"PERSONAL"}</div><nav aria-label="Navegación">{menu.map(item=>{const NavIcon=item.icon;return <button key={item.id} aria-current={section===item.id?"page":undefined} className={section===item.id?"nav-button active":"nav-button"} onClick={()=>setSection(item.id)}><NavIcon size={20}/>{item.label}</button>})}</nav><button className="logout" onClick={logout}><LogOut size={18}/> Cerrar sesión</button></aside>
    <div className="workspace"><header><button className="mobile logout" onClick={logout} aria-label="Cerrar sesión"><LogOut size={18}/></button><span>{current.label}</span><div className="account"><span className="avatar">{isAdmin?"A":"C"}</span><span><strong>{isAdmin?"Administrador":"Cliente"}</strong><small>{auth?profile.email:"Cuenta de demostración"}</small></span><ChevronDown size={16}/></div></header>
      <main className="dashboard">{!auth&&<div className="preview">Modo demostración · Los módulos todavía no almacenan datos.</div>}
      {section==="home"?<><div className="intro"><div><div className="eyebrow">{isAdmin?"PANEL DE ADMINISTRACIÓN":"MI ESPACIO"}</div><h1>{isAdmin?"Tu veterinaria":"Hola, ¡bienvenido!"}</h1><p>{current.description}</p></div><button className="primary short" onClick={()=>setSection(isAdmin?"agenda":"pets")}><CirclePlus size={18}/>{isAdmin?"Ver agenda":"Mis mascotas"}</button></div>
        <div className="action-grid">{menu.slice(1).map(item=>{const ItemIcon=item.icon;return <button className="action-card" key={item.id} onClick={()=>setSection(item.id)}><span className="action-icon"><ItemIcon size={24}/></span><h2>{item.label}</h2><p>{item.description}</p><span className="card-link">Abrir módulo <ArrowRight size={17}/></span></button>})}</div>
        <section className="empty"><span className="empty-icon"><ClipboardList size={31}/></span><h2>{isAdmin?"Actividad de hoy":"Tus próximos turnos"}</h2><p>{isAdmin?"No hay turnos cargados en esta versión.":"Todavía no hay turnos cargados."}</p></section></>:<><div className="intro"><div><h1>{current.label}</h1><p>{current.description}</p></div></div><section className="empty module"><span className="empty-icon"><Icon size={36}/></span><h2>Próximamente</h2><p>La estructura está preparada para incorporar este módulo.</p><button className="secondary" onClick={()=>setSection("home")}>Volver al inicio</button></section></>}
      </main>
    </div>
  </div>;
}
