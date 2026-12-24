"use client";

import { ArrowRight, Plus, Stethoscope } from "lucide-react";
import { useState, type FormEvent } from "react";
import { validateClinic, type ClinicDetails, type DemoOperator } from "../lib/demo-clinics";
import type { Clinic, Schedule, ScheduleDispatch } from "../lib/demo-appointments";
import { ScheduleFeedback } from "./appointment-ui";
import { RecordAction } from "./record-action";

function operatorName(clinic: Clinic, operators: DemoOperator[]) {
  return operators.find(account => account.id === clinic.operatorId)?.name ?? "Sin operador asignado";
}

export function ClinicsSection({ enabled, clinics, operators, step, feedback, dispatch, onNavigate, onBack }: {
  enabled: boolean;
  clinics: Clinic[];
  operators: DemoOperator[];
  step: string;
  feedback: Schedule["feedback"];
  dispatch: ScheduleDispatch;
  onNavigate: (step: string) => void;
  onBack: () => void;
}) {
  if (!enabled) return <><div className="intro"><h1>Veterinarias</h1></div><p className="notice">La gestión de veterinarias todavía no está conectada. Podés probarla en la demo.</p></>;
  if (step === "clinics/new") return <ClinicForm onBack={onBack} onSave={details => {
    onBack();
    dispatch({ type: "create-clinic", details, now: Date.now() });
  }} />;

  const clinic = clinics.find(item => step === `clinics/${item.id}`);
  if (clinic) return <ClinicProfile key={clinic.id} clinic={clinic} operators={operators} dispatch={dispatch} feedback={feedback} />;

  return (
    <>
      <div className="intro">
        <div><h1>Veterinarias</h1><p>Consultá las clínicas registradas y sus operadores.</p></div>
        <button type="button" className="primary short" onClick={() => onNavigate("clinics/new")}><Plus size={19} aria-hidden="true" /> Agregar veterinaria</button>
      </div>
      <ScheduleFeedback feedback={feedback?.action === "create-clinic" || feedback?.action === "delete-clinic" ? feedback : undefined} />
      {clinics.length === 0 ? (
        <section className="empty module">
          <span className="empty-icon"><Stethoscope size={28} aria-hidden="true" /></span>
          <h2>Todavía no hay veterinarias cargadas</h2>
          <p>Usá el botón «Agregar veterinaria» para cargar la primera.</p>
        </section>
      ) : (
        <ul className="schedule-stack schedule-list">
          {clinics.map(item => (
            <li className="schedule-panel clinic-entry" key={item.id}>
              <div><h2>{item.name}</h2><p className="schedule-meta">{item.address}</p></div>
              <ClinicContacts clinic={item} />
              <p className="schedule-meta">{operatorName(item, operators)}</p>
              <button type="button" className="secondary clinic-open" aria-label={`Abrir ficha de ${item.name}`} onClick={() => onNavigate(`clinics/${item.id}`)}>
                Abrir ficha <ArrowRight size={16} aria-hidden="true" />
              </button>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

function ClinicContacts({ clinic }: { clinic: Clinic }) {
  return <div className="clinic-contact">
    {clinic.phone && <p>Tel. {clinic.phone}</p>}
    {clinic.email && <p>{clinic.email}</p>}
  </div>;
}

const clinicFields = [
  { name: "name", label: "Nombre de la clínica", type: "text" },
  { name: "address", label: "Dirección", type: "text" },
  { name: "phone", label: "Teléfono", type: "tel" },
  { name: "email", label: "Correo electrónico", type: "email" },
] as const;

function ClinicForm({ onSave, onBack }: { onSave: (details: ClinicDetails) => void; onBack: () => void }) {
  const [errors, setErrors] = useState<ReturnType<typeof validateClinic>>({});
  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    const details = {
      name: String(data.get("name") ?? "").trim(), address: String(data.get("address") ?? "").trim(),
      phone: String(data.get("phone") ?? "").trim(), email: String(data.get("email") ?? "").trim(),
    };
    const validation = validateClinic(details);
    setErrors(validation);
    const first = clinicFields.find(field => validation[field.name]);
    if (first) {
      form.querySelector<HTMLInputElement>(`[name="${first.name}"]`)?.focus();
      return;
    }
    onSave(details);
  }

  return (
    <>
      <div className="intro"><div><h1>Agregar veterinaria</h1><p>Completá el nombre, la dirección y al menos un medio de contacto.</p></div></div>
      <form className="schedule-panel" aria-label="Agregar veterinaria" onSubmit={submit} noValidate>
        <div className="schedule-fields clinic-form-fields">
          {clinicFields.map(({ name, label, type }) => (
            <div key={name}>
              <label htmlFor={`clinic-field-${name}`}>{label}</label>
              <input id={`clinic-field-${name}`} name={name} type={type} required={name === "name" || name === "address"} aria-invalid={!!errors[name] || undefined} aria-describedby={errors[name] ? `clinic-error-${name}` : undefined} />
              {errors[name] && <p className="error" id={`clinic-error-${name}`} role="alert">{errors[name]}</p>}
            </div>
          ))}
        </div>
        <div className="record-buttons clinic-form-actions">
          <button type="submit" className="primary short">Guardar</button>
          <button type="button" className="secondary" onClick={onBack}>Cancelar</button>
        </div>
      </form>
    </>
  );
}

function ClinicProfile({ clinic, operators, dispatch, feedback }: { clinic: Clinic; operators: DemoOperator[]; dispatch: ScheduleDispatch; feedback: Schedule["feedback"] }) {
  const [editing, setEditing] = useState(false);
  const [operatorId, setOperatorId] = useState(clinic.operatorId ?? "");
  return (
    <>
      <div className="intro"><div><h1>{clinic.name}</h1><p>{clinic.address}</p></div></div>
      <section className="schedule-panel clinic-profile">
        <h2>Contacto</h2>
        <ClinicContacts clinic={clinic} />
        <h2>Operador asignado</h2>
        <p className="schedule-meta">{operatorName(clinic, operators)}</p>
        {editing ? (
          <form onSubmit={event => {
            event.preventDefault();
            dispatch({ type: "assign-operator", clinicId: clinic.id, operatorId: operatorId || null, now: Date.now() });
            setEditing(false);
          }}>
            <div className="schedule-fields">
              <div>
                <label htmlFor="assign-clinic-operator">Cuenta de operador</label>
                <select id="assign-clinic-operator" value={operatorId} onChange={event => setOperatorId(event.target.value)}>
                  <option value="">Sin operador asignado</option>
                  {operators.map(account => <option key={account.id} value={account.id}>{account.name} · {account.email}</option>)}
                </select>
              </div>
            </div>
            <div className="schedule-actions">
              <button type="submit" className="primary short">Guardar asignación</button>
              <button type="button" className="secondary" onClick={() => setEditing(false)}>Cancelar</button>
            </div>
          </form>
        ) : <div className="schedule-actions"><button type="button" className="primary short" onClick={() => { setOperatorId(clinic.operatorId ?? ""); setEditing(true); }}>Asignar operador</button></div>}
        <div className="schedule-actions record-actions">
          <RecordAction name={clinic.name} onConfirm={() => dispatch({ type: "delete-clinic", clinicId: clinic.id, now: Date.now() })} />
        </div>
        <ScheduleFeedback feedback={feedback?.action === "assign-operator" || feedback?.action === "delete-clinic" ? feedback : undefined} />
      </section>
    </>
  );
}
