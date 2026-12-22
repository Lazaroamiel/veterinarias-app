"use client";

import { useState, type FormEvent } from "react";
import { ArrowRight, CalendarDays, ChevronDown, CirclePlus, ClipboardList, Home, LogOut, PawPrint, ShieldCheck, Stethoscope, Users, UserRound, Video, Wallet, type LucideIcon } from "lucide-react";
import { demoMode, type Role } from "../lib/session";
import { usePortalAuth } from "../lib/use-portal-auth";

type Section = { id: string; label: string; icon: LucideIcon; description: string };
const sections: Record<Role, Section[]> = {
  client: [
    {id:"home", label:"Inicio", icon:Home, description:"Tu espacio para cuidar a tus mascotas."},
    {id:"pets", label:"Mis mascotas", icon:PawPrint, description:"Acá estarán los perfiles, vacunas y antecedentes de tus mascotas."},
    {id:"appointments", label:"Mis turnos", icon:CalendarDays, description:"Acá podrás consultar y reservar tus próximos turnos."},
    {id:"consultations", label:"Consultas", icon:Video, description:"Acá encontrarás el historial de consultas y los accesos a videollamadas."},
  ],
  superadmin: [
    {id:"home", label:"Inicio", icon:Home, description:"Administrá la plataforma y sus veterinarias."},
    {id:"clinics", label:"Veterinarias", icon:Stethoscope, description:"Acá estarán las clínicas adheridas y su configuración."},
    {id:"users", label:"Usuarios", icon:Users, description:"Acá podrás consultar las cuentas y sus roles."},
    {id:"commissions", label:"Comisiones", icon:Wallet, description:"Acá se mostrarán las comisiones de la plataforma."},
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
  const access = usePortalAuth();
  const { profile, ready, verifying, busy, mode, error, notice } = access;
  const [section,setSection] = useState("home");
  const [email,setEmail] = useState("");
  const [password,setPassword] = useState("");
  const [confirm,setConfirm] = useState("");
  const [formError,setFormError] = useState("");
  function demo(role:Role){ access.chooseDemo(role); setSection("home"); }
  function switchMode(next: "login" | "signup" | "forgot"){
    access.changeMode(next);setPassword("");setConfirm("");setFormError("");
  }
  async function submit(e:FormEvent<HTMLFormElement>){
    e.preventDefault(); setFormError("");
    if ((mode==="signup"||mode==="reset") && password!==confirm) {
      setFormError("Las contraseñas no coinciden.");return;
    }
    await access.submit(email.trim(),password);setPassword("");setConfirm("");
  }
  async function logout(){await access.logout();setSection("home");setPassword("");setConfirm("");}
  const title = { login:"Bienvenido", signup:"Creá tu cuenta", forgot:"Recuperá tu acceso", reset:"Elegí una nueva contraseña" }[mode];
  const primaryText = { login:"Iniciar sesión", signup:"Crear cuenta", forgot:"Enviar enlace", reset:"Actualizar contraseña" }[mode];
  const requiresConfirmation = mode==="signup" || mode==="reset";
  if(!ready||verifying)return <main className="loading" aria-busy="true">Cargando portal…</main>;
  if(!profile)return <main className="login-shell">
    <section className="welcome"><Brand/><div className="welcome-content"><span className="welcome-icon"><Stethoscope size={46} strokeWidth={1.5}/></span><h1>Una atención más cercana.</h1><p>Un espacio para conectar mascotas, familias y profesionales veterinarios.</p><div className="welcome-foot"><ShieldCheck size={17}/> El cuidado empieza con una buena organización.</div></div></section>
    <section className="login-panel"><div className="login-content"><div className="eyebrow">PORTAL DE ATENCIÓN</div><h2>{demoMode?"Bienvenido":title}</h2><p className="muted">{mode==="signup"?"Registrate como propietario de una mascota.":"Ingresá a tu espacio."}</p>
    {demoMode ? <><div className="demo-note"><ShieldCheck size={18}/><span>Demostración pública con datos ficticios. Elegí un perfil para explorar los módulos.</span></div>
      <button className="role-option" onClick={()=>demo("client")}><span className="role-icon"><UserRound size={24}/></span><span><strong>Soy cliente</strong><small>Mis mascotas y turnos</small></span><ArrowRight size={19}/></button>
      <button className="role-option" onClick={()=>demo("admin")}><span className="role-icon"><Stethoscope size={24}/></span><span><strong>Soy administrador</strong><small>Gestionar la veterinaria</small></span><ArrowRight size={19}/></button>
      <button className="role-option" onClick={()=>demo("superadmin")}><span className="role-icon"><ShieldCheck size={24}/></span><span><strong>Soy superadministrador</strong><small>Administrar la plataforma</small></span><ArrowRight size={19}/></button>
    </> : !access.configured || access.sessionPending ? <div className="auth-actions"><div className="demo-note"><ShieldCheck size={18}/><span>{access.sessionPending?"La sesión aún no fue verificada.":"El servicio de acceso no está disponible."}</span></div><button className="primary" onClick={access.retry}>Reintentar <ArrowRight size={19}/></button>{access.sessionPending&&<button className="secondary" onClick={logout}>Cerrar sesión</button>}</div>
    : <><form onSubmit={submit}>
      {mode!=="reset"&&<><label htmlFor="email">Correo electrónico</label><input id="email" required type="email" value={email} onChange={e=>setEmail(e.target.value)} autoComplete="email"/></>}
      {mode!=="forgot"&&<><label htmlFor="password">{mode==="reset"?"Nueva contraseña":"Contraseña"}</label><input id="password" required minLength={requiresConfirmation?8:undefined} type="password" value={password} onChange={e=>setPassword(e.target.value)} autoComplete={mode==="login"?"current-password":"new-password"}/></>}
      {requiresConfirmation&&<><label htmlFor="confirm">Repetir contraseña</label><input id="confirm" required minLength={8} type="password" value={confirm} onChange={e=>setConfirm(e.target.value)} autoComplete="new-password"/><p className="field-help">Usá al menos 8 caracteres.</p></>}
      <button className="primary" disabled={busy}>{busy?"Procesando…":primaryText}<ArrowRight size={19}/></button></form>
      <div className="auth-links">{mode==="login"?<><button onClick={()=>switchMode("forgot")}>Olvidé mi contraseña</button><button onClick={()=>switchMode("signup")}>Crear una cuenta</button></>:mode==="reset"?<button onClick={logout}>Cancelar y cerrar sesión</button>:<button onClick={()=>switchMode("login")}>Volver al inicio de sesión</button>}</div></>}
    {notice&&<p className="notice" role="status">{notice}</p>}{(formError||error)&&<p className="error" role="alert">{formError||error}</p>}<p className="version">Veterinarias · v0.2</p></div></section>
  </main>;
  const menu=sections[profile.role]; const current=menu.find(s=>s.id===section)??menu[0];const Icon=current.icon;
  const isAdmin=profile.role==="admin";
  const isSuperAdmin=profile.role==="superadmin";
  const roleLabel=isSuperAdmin?"Superadministrador":isAdmin?"Administrador":"Cliente";
  const homeTitle=isSuperAdmin?"Tu plataforma":isAdmin?"Tu veterinaria":"Hola, ¡bienvenido!";
  const primarySection=isSuperAdmin?"clinics":isAdmin?"agenda":"pets";
  const primaryLabel=isSuperAdmin?"Ver veterinarias":isAdmin?"Ver agenda":"Mis mascotas";
  return <div className="app-shell">
    <aside className="sidebar"><Brand/><div className="nav-label">ESPACIO {isSuperAdmin?"PLATAFORMA":isAdmin?"VETERINARIO":"PERSONAL"}</div><nav aria-label="Navegación">{menu.map(item=>{const NavIcon=item.icon;return <button key={item.id} aria-current={section===item.id?"page":undefined} className={section===item.id?"nav-button active":"nav-button"} onClick={()=>setSection(item.id)}><NavIcon size={20}/>{item.label}</button>})}</nav><button className="logout" onClick={logout}><LogOut size={18}/> Cerrar sesión</button></aside>
    <div className="workspace"><header><button className="mobile logout" onClick={logout} aria-label="Cerrar sesión"><LogOut size={18}/></button><span>{current.label}</span><div className="account"><span className="avatar">{isSuperAdmin?"S":isAdmin?"A":"C"}</span><span><strong>{roleLabel}</strong><small>{demoMode?"Cuenta de demostración":profile.email}</small></span><ChevronDown size={16}/></div></header>
      <main className="dashboard">{error&&<p className="error" role="alert">{error}</p>}{demoMode&&<div className="preview">Modo demostración · Los módulos todavía no almacenan datos.</div>}
      {section==="home"?<><div className="intro"><div><div className="eyebrow">{isSuperAdmin?"PLATAFORMA":isAdmin?"PANEL DE ADMINISTRACIÓN":"MI ESPACIO"}</div><h1>{homeTitle}</h1><p>{current.description}</p></div><button className="primary short" onClick={()=>setSection(primarySection)}><CirclePlus size={18}/>{primaryLabel}</button></div>
        <div className="action-grid">{menu.slice(1).map(item=>{const ItemIcon=item.icon;return <button className="action-card" key={item.id} onClick={()=>setSection(item.id)}><span className="action-icon"><ItemIcon size={24}/></span><h2>{item.label}</h2><p>{item.description}</p><span className="card-link">Abrir módulo <ArrowRight size={17}/></span></button>})}</div>
        <section className="empty"><span className="empty-icon"><ClipboardList size={31}/></span><h2>{isSuperAdmin?"Actividad de plataforma":isAdmin?"Actividad de hoy":"Tus próximos turnos"}</h2><p>{isSuperAdmin?"Todavía no hay veterinarias registradas.":isAdmin?"No hay turnos cargados en esta versión.":"Todavía no hay turnos cargados."}</p></section></>:<><div className="intro"><div><h1>{current.label}</h1><p>{current.description}</p></div></div><section className="empty module"><span className="empty-icon"><Icon size={36}/></span><h2>Próximamente</h2><p>La estructura está preparada para incorporar este módulo.</p><button className="secondary" onClick={()=>setSection("home")}>Volver al inicio</button></section></>}
      </main>
    </div>
  </div>;
}

