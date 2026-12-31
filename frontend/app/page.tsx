"use client";

import { useEffect, useReducer, useRef, useState, type FormEvent } from "react";
import { ArrowLeft, ArrowRight, CalendarDays, ChevronDown, CirclePlus, ClipboardList, Home, LogOut, PawPrint, ShieldCheck, Stethoscope, Users, UserRound, Video, Wallet, type LucideIcon } from "lucide-react";
import { demoMode, type Role } from "../lib/session";
import { usePortalAuth } from "../lib/use-portal-auth";
import { apiUrl, portalPrefix } from "../lib/portal-path";
import { createDemoSchedule, demoPatient, hasActiveAppointment, scheduleReducer, type Reservation } from "../lib/demo-appointments";
import { ClinicsSection } from "./clinics-section";
import { PlatformPanel } from "./platform-panel";
import { LiveMemberPortal } from "./live-member-portal";
import { OperatorAppointments } from "./operator-appointments";
import { OperatorClinicSetup } from "./operator-clinic-setup";
import { OperatorHome } from "./operator-home";
import { OperatorPatients, patientRecordKey } from "./operator-patients";
import { PatientAppointments, RequestAppointment } from "./patient-appointments";
import { PetsSection, type Pet } from "./pets-section";
import { UsersSection } from "./users-section";

type Section = { id: string; label: string; icon: LucideIcon; description: string };
const addPetStep = "pets/new";
const requestAppointmentStep = "appointments/request";
const roleNames: Record<Role, string> = { client: "Paciente", admin: "Operador", superadmin: "Administrador" };
const sections: Record<Role, Section[]> = {
  client: [
    {id:"home", label:"Inicio", icon:Home, description:"Tu espacio para cuidar a tus mascotas."},
    {id:"pets", label:"Mis mascotas", icon:PawPrint, description:"Consultá y agregá los perfiles de tus mascotas."},
    {id:"appointments", label:"Mis turnos", icon:CalendarDays, description:"Consultá tus turnos en el almanaque."},
    {id:"consultations", label:"Consultas", icon:Video, description:"Acá encontrarás el historial de consultas y los accesos a videollamadas."},
  ],
  superadmin: [
    {id:"home", label:"Inicio", icon:Home, description:"Administrá la plataforma y sus veterinarias."},
    {id:"clinics", label:"Veterinarias", icon:Stethoscope, description:"Consultá las clínicas y asigná sus operadores."},
    {id:"users", label:"Usuarios", icon:Users, description:"Acá podrás consultar las cuentas y sus roles."},
    {id:"commissions", label:"Comisiones", icon:Wallet, description:"Acá se mostrarán las comisiones de la plataforma."},
  ],
  admin: [
    {id:"home", label:"Inicio", icon:Home, description:"Organizá la atención de tu veterinaria."},
    {id:"my-clinic", label:"Mi veterinaria", icon:Stethoscope, description:"Consultá los datos de la veterinaria y configurá la seña de los turnos."},
    {id:"patients", label:"Pacientes", icon:PawPrint, description:"Consulta las fichas de las mascotas atendidas por tu clínica."},
    {id:"agenda", label:"Mis turnos", icon:CalendarDays, description:"Consultá los turnos de tu veterinaria en el almanaque."},
    {id:"team", label:"Equipo", icon:Users, description:"Agregá profesionales y configurá sus modalidades de atención."},
    {id:"payments", label:"Pagos", icon:Wallet, description:"Acá se mostrarán cobros y comisiones cuando se integre Mercado Pago."},
  ],
};

type PortalBrand = {isWhiteLabel:boolean;displayName?:string;logoUrl?:string};
function Brand({branding}:{branding?:PortalBrand|null} = {}){if(branding?.isWhiteLabel)return <div className="brand">{branding.logoUrl?<img src={branding.logoUrl} alt="" width={42} height={42}/>:<span className="brand-mark"><PawPrint size={24}/></span>}<span>{branding.displayName??"Veterinaria"}</span></div>;return <div className="brand"><span className="brand-mark"><PawPrint size={24}/></span><span>Veterinarias<span className="brand-dot">.</span></span></div>}

export default function Page() {
  const access = usePortalAuth();
  const [portalBrand,setPortalBrand]=useState<PortalBrand|null>(null);
  const [brandReady,setBrandReady]=useState(demoMode);
  const [portalFailed,setPortalFailed]=useState(false);
  useEffect(()=>{
    if(demoMode)return;
    const abort=new AbortController();
    fetch(apiUrl("/api/branding"),{cache:"no-store",signal:abort.signal})
      .then(r=>{if(!r.ok)throw Error("Marca no disponible");return r.json()})
      .then(x=>{if(!abort.signal.aborted){setPortalBrand(x);setPortalFailed(!!portalPrefix()&&!x.isWhiteLabel);setBrandReady(true)}})
      .catch(()=>{if(!abort.signal.aborted){setPortalFailed(!!portalPrefix());setBrandReady(true)}});
    return()=>abort.abort();
  },[]);
  const { profile, ready, verifying, busy, mode, error, notice } = access;
  const [steps, setSteps] = useState(["home"]);
  const [pets,setPets] = useState<Pet[]>([]);
  const nextPetId = useRef(1);
  const [schedule, dispatchSchedule] = useReducer(scheduleReducer, demoMode, createDemoSchedule);
  const [operatorClinic, setOperatorClinic] = useState("vetra");
  const [agendaDate, setAgendaDate] = useState<Date>();
  const [email,setEmail] = useState("");
  const [password,setPassword] = useState("");
  const [confirm,setConfirm] = useState("");
  const [formError,setFormError] = useState("");
  const currentStep = steps[steps.length - 1];
  const petFormOpen = currentStep === addPetStep;
  const section = currentStep.split("/")[0];
  const clinics = schedule.clinics.filter(clinic => !clinic.archived);
  const operators = schedule.operators.filter(account => !account.archived);

  useEffect(() => {
    if (!demoMode) return;
    const refresh = () => dispatchSchedule({ type: "tick", now: Date.now() });
    const timer = window.setInterval(refresh, 1000);
    window.addEventListener("focus", refresh);
    return () => { window.clearInterval(timer); window.removeEventListener("focus", refresh); };
  }, []);

  function openSection(next: string, keepCurrentStep = false) {
    dispatchSchedule({ type: "clear-feedback" });
    setSteps(history => {
      const previous = !keepCurrentStep && history[history.length - 1].includes("/") ? history.slice(0, -1) : history;
      return previous[previous.length - 1] === next ? previous : [...previous, next];
    });
  }

  function goBack() {
    dispatchSchedule({ type: "clear-feedback" });
    setSteps(history => history.length > 1 ? history.slice(0, -1) : history);
  }

  function openOperatorAppointment(reservation: Reservation) {
    openSection(`agenda/turno/${reservation.id}`, true);
  }

  function openPatientRecord(reservation: Reservation) {
    openSection(`patients/${patientRecordKey(reservation)}`, true);
  }

  function changeOperatorClinic(clinicId: string) {
    dispatchSchedule({ type: "clear-feedback" });
    setOperatorClinic(clinicId);
    setAgendaDate(undefined);
  }

  function demo(role: Role) {
    const assigned = operators.filter(account => clinics.some(clinic => clinic.operatorId === account.id));
    access.chooseDemo(role, assigned.find(account => account.id === "demo") ?? assigned[0] ?? operators.find(account => account.id === "demo") ?? null);
    setSteps(["home"]);
    dispatchSchedule({ type: "clear-feedback" });
  }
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
  async function logout(){await access.logout();setSteps(["home"]);setPassword("");setConfirm("");}
  const title = { login:"Bienvenido", signup:"Creá tu cuenta", forgot:"Recuperá tu acceso", reset:"Elegí una nueva contraseña" }[mode];
  const primaryText = { login:"Iniciar sesión", signup:"Crear cuenta", forgot:"Enviar enlace", reset:"Actualizar contraseña" }[mode];
  const requiresConfirmation = mode==="signup" || mode==="reset";
  if(brandReady&&portalFailed)return <main className="loading"><div><h1>Portal no disponible</h1><p>Revisá el enlace de tu veterinaria o intentá nuevamente más tarde.</p><button className="secondary" onClick={()=>window.location.reload()}>Reintentar</button></div></main>;
  if(!ready||verifying||!brandReady)return <main className="loading" aria-busy="true">Cargando portal…</main>;
  if(!profile)return <main className="login-shell">
    <section className="welcome"><Brand branding={portalBrand}/><div className="welcome-content"><span className="welcome-icon"><Stethoscope size={46} strokeWidth={1.5}/></span><h1>Una atención más cercana.</h1><p>Un espacio para conectar mascotas, familias y profesionales veterinarios.</p><div className="welcome-foot"><ShieldCheck size={17}/> El cuidado empieza con una buena organización.</div></div></section>
    <section className="login-panel"><div className="login-content"><div className="eyebrow">PORTAL DE ATENCIÓN</div><h2>{demoMode?"Bienvenido":title}</h2><p className="muted">{mode==="signup"?"Registrate como propietario de una mascota.":"Ingresá a tu espacio."}</p>
    {demoMode ? <><div className="demo-note"><ShieldCheck size={18}/><span>Demostración pública con datos ficticios. Elegí un perfil para explorar los módulos.</span></div>
      <button className="role-option" aria-labelledby="demo-patient" aria-describedby="demo-patient-description" onClick={()=>demo("client")}><span className="role-icon"><UserRound size={24}/></span><span><strong id="demo-patient">Soy paciente</strong><small id="demo-patient-description">Mis mascotas y turnos</small></span><ArrowRight size={19}/></button>
      <button className="role-option" aria-labelledby="demo-operator" aria-describedby="demo-operator-description" onClick={()=>demo("admin")}><span className="role-icon"><Stethoscope size={24}/></span><span><strong id="demo-operator">Soy operador</strong><small id="demo-operator-description">Gestionar la veterinaria</small></span><ArrowRight size={19}/></button>
      <button className="role-option" aria-labelledby="demo-administrator" aria-describedby="demo-administrator-description" onClick={()=>demo("superadmin")}><span className="role-icon"><ShieldCheck size={24}/></span><span><strong id="demo-administrator">Soy administrador</strong><small id="demo-administrator-description">Administrar la plataforma</small></span><ArrowRight size={19}/></button>
    </> : !access.configured || access.sessionPending ? <div className="auth-actions"><div className="demo-note"><ShieldCheck size={18}/><span>{access.sessionPending?"La sesión aún no fue verificada.":"El servicio de acceso no está disponible."}</span></div><button className="primary" onClick={access.retry}>Reintentar <ArrowRight size={19}/></button>{access.sessionPending&&<button className="secondary" onClick={logout}>Cerrar sesión</button>}</div>
    : <><form onSubmit={submit}>
      {mode!=="reset"&&<><label htmlFor="email">Correo electrónico</label><input id="email" required type="email" value={email} onChange={e=>setEmail(e.target.value)} autoComplete="email"/></>}
      {mode!=="forgot"&&<><label htmlFor="password">{mode==="reset"?"Nueva contraseña":"Contraseña"}</label><input id="password" required minLength={requiresConfirmation?8:undefined} type="password" value={password} onChange={e=>setPassword(e.target.value)} autoComplete={mode==="login"?"current-password":"new-password"}/></>}
      {requiresConfirmation&&<><label htmlFor="confirm">Repetir contraseña</label><input id="confirm" required minLength={8} type="password" value={confirm} onChange={e=>setConfirm(e.target.value)} autoComplete="new-password"/><p className="field-help">Usá al menos 8 caracteres.</p></>}
      <button className="primary" disabled={busy}>{busy?"Procesando…":primaryText}<ArrowRight size={19}/></button></form>
      <div className="auth-links">{mode==="login"?<><button onClick={()=>switchMode("forgot")}>Olvidé mi contraseña</button><button onClick={()=>switchMode("signup")}>Crear una cuenta</button></>:mode==="reset"?<button onClick={logout}>Cancelar y cerrar sesión</button>:<button onClick={()=>switchMode("login")}>Volver al inicio de sesión</button>}</div></>}
    {notice&&<p className="notice" role="status">{notice}</p>}{(formError||error)&&<p className="error" role="alert">{formError||error}</p>}<p className="version">Veterinarias · v0.2</p></div></section>
  </main>;
  if (!demoMode && (profile.role !== "superadmin" || portalBrand?.isWhiteLabel)) return <LiveMemberPortal key={profile.id} profile={profile} token={access.accessToken ?? ""} brand={<Brand branding={portalBrand}/>} onLogout={logout}/>;
  const menu=profile.role==="superadmin" && !demoMode ? sections.superadmin.filter(item=>item.id==="home" || item.id==="clinics") : sections[profile.role]; const current=menu.find(s=>s.id===section)??menu[0];const Icon=current.icon;
  const isOperator=profile.role==="admin";
  const isPlatformAdmin=profile.role==="superadmin";
  const operatorAccount = isOperator && demoMode ? operators.find(account => account.id === profile.id) : undefined;
  const operatorClinics = operatorAccount ? clinics.filter(clinic => clinic.operatorId === operatorAccount.id) : [];
  const currentClinic = operatorClinics.find(clinic => clinic.id === operatorClinic) ?? operatorClinics[0];
  const roleLabel=roleNames[profile.role];
  const sessionActionLabel=demoMode?"Cambiar perfil":"Cerrar sesión";
  const homeTitle=isPlatformAdmin?"Tu plataforma":isOperator?"Tu veterinaria":"Hola, ¡bienvenido!";
  const primarySection=isPlatformAdmin?"clinics":isOperator?"agenda":"pets";
  const primaryLabel=isPlatformAdmin?"Ver veterinarias":isOperator?"Mis turnos":"Mis mascotas";
  const showPets=profile.role==="client" && current.id==="pets";
  const showAppointments=current.id==="appointments" || current.id==="agenda";
  const previousStep = steps[steps.length - 2];
  const previousLabel = previousStep === "agenda/pending" ? "Solicitudes pendientes" :
    previousStep?.startsWith("agenda/turno/") ? "Detalle del turno" : menu.find(item => item.id === previousStep?.split("/")[0])?.label;
  const operatorView = currentStep === "agenda/publish" ? "publish" : currentStep === "agenda/pending" ? "pending" : "agenda";
  const appointmentId = currentStep.startsWith("agenda/turno/") ? currentStep.slice("agenda/turno/".length) : undefined;
  const headerTitle = isPlatformAdmin && !demoMode && currentStep === "clinics/new" ? "Nueva veterinaria" : isPlatformAdmin && !demoMode && currentStep.startsWith("clinics/") ? "Ficha de veterinaria" : petFormOpen ? "Agregar mascota" : currentStep === requestAppointmentStep ? "Solicitar turno" :
    appointmentId ? "Detalle del turno" : operatorView === "publish" ? "Publicar horarios" : operatorView === "pending" ? "Solicitudes pendientes" : current.label;
  const operatorSchedule = { ...schedule, clinics: operatorClinics };
  return <div className="app-shell">
    <aside className="sidebar"><Brand branding={portalBrand}/><div className="nav-label">ESPACIO {isPlatformAdmin?"PLATAFORMA":isOperator?"VETERINARIO":"PERSONAL"}</div><nav aria-label="Navegación">{menu.map(item=>{const NavIcon=item.icon;return <button key={item.id} aria-current={current.id===item.id?"page":undefined} className={current.id===item.id?"nav-button active":"nav-button"} onClick={()=>openSection(item.id)}><NavIcon size={20}/>{item.label}</button>})}</nav><button className="logout" onClick={logout}><LogOut size={18} aria-hidden="true"/> {sessionActionLabel}</button></aside>
    <div className="workspace">
      <header className="workspace-header">
        <div className="workspace-heading">
          {previousLabel && (
            <button type="button" className="secondary workspace-back" aria-label={`Volver a ${previousLabel}`} title={`Volver a ${previousLabel}`} onClick={goBack}>
              <ArrowLeft size={20} aria-hidden="true" />
            </button>
          )}
          <span>{headerTitle}</span>
        </div>
        <div className="workspace-account">
          <div className="account"><span className="avatar" aria-hidden="true">{roleLabel[0]}</span><span><strong>{roleLabel}</strong><small>{operatorAccount?.name ?? (demoMode?"Cuenta de demostración":profile.email)}</small></span><ChevronDown size={16}/></div>
          <button type="button" className="mobile logout" onClick={logout} aria-label={sessionActionLabel} title={sessionActionLabel}><LogOut size={18} aria-hidden="true" /></button>
        </div>
      </header>
      <main className="dashboard">{error&&<p className="error" role="alert">{error}</p>}
      {isPlatformAdmin && !demoMode ? <PlatformPanel key={profile.id} token={access.accessToken ?? ""} step={currentStep} onNavigate={openSection} onBack={goBack}/> : current.id==="home"?<><div className="intro"><div><div className="eyebrow">{isPlatformAdmin?"PLATAFORMA":isOperator?"PANEL DEL OPERADOR":"MI ESPACIO"}</div><h1>{homeTitle}</h1><p>{operatorAccount ? (operatorClinics.map(clinic => clinic.name).join(" · ") || "Todavía no tenés veterinarias asignadas.") : current.description}</p></div><button className="primary short" onClick={()=>openSection(primarySection)}><CirclePlus size={18}/>{primaryLabel}</button></div>
        {isOperator && <OperatorHome clinic={currentClinic} schedule={operatorSchedule} onClinicChange={changeOperatorClinic}
          onOpen={openOperatorAppointment} onOpenPet={openPatientRecord} />}
        <div className="action-grid">{menu.slice(1).map(item=>{const ItemIcon=item.icon;return <button className="action-card" key={item.id} onClick={()=>openSection(item.id)}><span className="action-icon"><ItemIcon size={24}/></span><h2>{item.label}</h2><p>{item.description}</p><span className="card-link">Abrir módulo <ArrowRight size={17}/></span></button>})}</div>
        {!isOperator && <section className="empty"><span className="empty-icon"><ClipboardList size={31}/></span><h2>{isPlatformAdmin?"Actividad de plataforma":"Tus próximos turnos"}</h2><p>{isPlatformAdmin?(demoMode?`Veterinarias cargadas: ${clinics.length}`:"Consultá el estado de Veterinarias."):"Consultá el almanaque en Mis turnos."}</p></section>}
      </> : isPlatformAdmin && current.id === "clinics" ? (
        <ClinicsSection enabled={demoMode} clinics={clinics} operators={operators} step={currentStep} feedback={schedule.feedback} dispatch={dispatchSchedule} onNavigate={openSection} onBack={goBack} />
      ) : isPlatformAdmin && current.id === "users" ? (
        <UsersSection enabled={demoMode} creating={currentStep === "users/new"} operators={operators} clinics={clinics} feedback={schedule.feedback} dispatch={dispatchSchedule} onCreate={() => openSection("users/new")} onBack={goBack} />
      ) : isOperator && current.id === "patients" ? (
        <OperatorPatients enabled={demoMode} clinic={currentClinic} schedule={operatorSchedule} pets={pets}
          recordKey={currentStep.startsWith("patients/") ? currentStep.slice("patients/".length) : undefined}
          onClinicChange={changeOperatorClinic} onOpen={key => openSection(`patients/${key}`)} />
      ) : isOperator && (current.id === "my-clinic" || current.id === "team") ? (
        demoMode ? <OperatorClinicSetup view={current.id} clinic={currentClinic} operatorId={profile.id} schedule={operatorSchedule} dispatch={dispatchSchedule} onClinicChange={changeOperatorClinic} />
        : <><div className="intro"><h1>{current.label}</h1></div><p className="notice">La configuración de la veterinaria todavía no está conectada. Podés probarla en la demo.</p></>
      ) : showPets ? (
        <PetsSection
          description={current.description}
          enabled={demoMode}
          pets={pets}
          formOpen={petFormOpen}
          onOpenForm={() => openSection(addPetStep)}
          onCloseForm={goBack}
          onSave={pet => {
            const id = nextPetId.current++;
            setPets(items => [...items, { ...pet, id }]);
          }}
          onDelete={pet => {
            if (hasActiveAppointment(schedule, reservation => reservation.patientId === demoPatient.id && reservation.petId === pet.id, Date.now())) {
              return "Pedile a la veterinaria que cancele los turnos activos de esta mascota o esperá a que se completen.";
            }
            setPets(items => items.filter(item => item.id !== pet.id));
          }}
        />
      ) : showAppointments ? (
        !demoMode ? <>
          <div className="intro"><div><h1>{current.label}</h1><p>{current.description}</p></div></div>
          <p className="notice">La agenda y las solicitudes todavía no están conectadas. Podés probar el flujo en la demo.</p>
        </> : isOperator ? currentClinic ? (
          <OperatorAppointments
            view={operatorView}
            schedule={operatorSchedule}
            dispatch={dispatchSchedule}
            clinicId={currentClinic.id}
            operatorId={profile.id}
            agendaDate={agendaDate ?? new Date(schedule.now)}
            appointmentId={appointmentId}
            onAgendaDateChange={setAgendaDate}
            onClinicChange={changeOperatorClinic}
            onOpen={view => openSection(`agenda/${view}`)}
            onOpenPet={openPatientRecord}
            onOpenDetail={openOperatorAppointment}
          />
        ) : <><div className="intro"><h1>Mis turnos</h1></div><p className="notice">Todavía no tenés veterinarias asignadas.</p></> : currentStep === requestAppointmentStep ? (
          <RequestAppointment schedule={schedule} dispatch={dispatchSchedule} pets={pets} onPets={() => openSection("pets")} onFinish={goBack} />
        ) : <PatientAppointments schedule={schedule} dispatch={dispatchSchedule} onRequest={() => openSection(requestAppointmentStep)} />
      ) : <>
        <div className="intro"><div><h1>{current.label}</h1><p>{current.description}</p></div></div>
        <section className="empty module"><span className="empty-icon"><Icon size={36}/></span><h2>Próximamente</h2><p>La estructura está preparada para incorporar este módulo.</p><button className="secondary" onClick={()=>openSection("home")}>Volver al inicio</button></section>
      </>}
      </main>
    </div>
  </div>;
}

