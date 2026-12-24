"use client";

import { Plus } from "lucide-react";
import { useState, type FormEvent } from "react";
import { validEmail, type DemoOperator } from "../lib/demo-clinics";
import type { Clinic, Schedule, ScheduleDispatch } from "../lib/demo-appointments";
import { ScheduleFeedback } from "./appointment-ui";
import { RecordAction } from "./record-action";

export function UsersSection({ enabled, creating, operators, clinics, feedback, dispatch, onCreate, onBack }: {
  enabled: boolean;
  creating: boolean;
  operators: DemoOperator[];
  clinics: Clinic[];
  feedback: Schedule["feedback"];
  dispatch: ScheduleDispatch;
  onCreate: () => void;
  onBack: () => void;
}) {
  if (!enabled) return <><div className="intro"><h1>Usuarios</h1></div><p className="notice">La gestión de operadores está disponible en la demo.</p></>;
  const creation = feedback?.action === "create-operator" ? feedback : undefined;
  if (creating) {
    return <OperatorForm operators={operators} clinics={clinics} onBack={onBack} onSave={(name, email, clinicId) => {
      onBack();
      dispatch({ type: "create-operator", name, email, clinicId, now: Date.now() });
    }} />;
  }
  return (
    <>
      <div className="intro">
        <div><h1>Usuarios</h1><p>Administrá las cuentas de operador y consultá sus asignaciones.</p></div>
        <button type="button" className="primary short" onClick={onCreate}><Plus size={19} aria-hidden="true" /> Crear operador</button>
      </div>
      <ScheduleFeedback feedback={creation || (feedback?.action === "delete-operator" ? feedback : undefined)} />
      {!operators.length && <p className="notice">Todavía no hay operadores cargados.</p>}
      <ul className="schedule-stack schedule-list">
        {operators.map(operator => {
          const assigned = clinics.filter(clinic => clinic.operatorId === operator.id);
          return (
            <li className="schedule-panel operator-entry" key={operator.id}>
              <div><h2>{operator.name}</h2><p className="schedule-meta">{operator.email}</p></div>
              <p className="schedule-meta">{assigned.map(clinic => clinic.name).join(" · ") || "Sin veterinaria asignada"}</p>
              <div className="record-actions">
                <RecordAction name={operator.name} onConfirm={() => dispatch({ type: "delete-operator", operatorId: operator.id, now: Date.now() })} />
              </div>
            </li>
          );
        })}
      </ul>
    </>
  );
}

function OperatorForm({ operators, clinics, onSave, onBack }: {
  operators: DemoOperator[];
  clinics: Clinic[];
  onSave: (name: string, email: string, clinicId: string) => void;
  onBack: () => void;
}) {
  const [errors, setErrors] = useState<{ name?: string; email?: string }>({});

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    const name = String(data.get("name")).trim();
    const email = String(data.get("email")).trim().toLowerCase();
    const validation: typeof errors = {};
    if (!name) validation.name = "Ingresá el nombre del operador.";
    if (!validEmail(email)) validation.email = "Ingresá un correo electrónico válido.";
    else if (operators.some(account => account.email.toLowerCase() === email)) validation.email = "Ya existe un operador con ese correo.";
    setErrors(validation);
    const first = validation.name ? "name" : validation.email ? "email" : undefined;
    if (first) {
      form.querySelector<HTMLInputElement>(`[name="${first}"]`)?.focus();
      return;
    }
    onSave(name, email, String(data.get("clinic")));
  }

  return (
    <>
      <div className="intro"><div><h1>Crear operador</h1><p>Ingresá el nombre y el correo de la cuenta de demostración.</p></div></div>
      <form className="schedule-panel" aria-label="Crear operador" onSubmit={submit} noValidate>
        <div className="schedule-fields clinic-form-fields">
          <div>
            <label htmlFor="operator-name">Nombre</label>
            <input id="operator-name" name="name" required aria-invalid={!!errors.name || undefined} aria-describedby={errors.name ? "operator-name-error" : undefined} />
            {errors.name && <p id="operator-name-error" className="error" role="alert">{errors.name}</p>}
          </div>
          <div>
            <label htmlFor="operator-email">Correo electrónico</label>
            <input id="operator-email" name="email" type="email" required aria-invalid={!!errors.email || undefined} aria-describedby={errors.email ? "operator-email-error" : undefined} />
            {errors.email && <p id="operator-email-error" className="error" role="alert">{errors.email}</p>}
          </div>
          <div>
            <label htmlFor="operator-clinic">Veterinaria (opcional)</label>
            <select id="operator-clinic" name="clinic" defaultValue="">
              <option value="">Sin veterinaria asignada</option>
              {clinics.filter(clinic => !clinic.operatorId).map(clinic => <option key={clinic.id} value={clinic.id}>{clinic.name}</option>)}
            </select>
          </div>
        </div>
        <div className="record-buttons clinic-form-actions">
          <button type="submit" className="primary short">Guardar</button>
          <button type="button" className="secondary" onClick={onBack}>Cancelar</button>
        </div>
      </form>
    </>
  );
}
