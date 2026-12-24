"use client";

import { Plus } from "lucide-react";
import { useState, type FormEvent } from "react";
import { depositLabel, modalities, type Attendance, type Clinic, type Schedule, type ScheduleDispatch, type Veterinarian } from "../lib/demo-appointments";
import { ScheduleFeedback } from "./appointment-ui";
import { RecordAction } from "./record-action";

export function OperatorClinicPicker({ clinics, clinic, onChange }: { clinics: Clinic[]; clinic: Clinic; onChange: (id: string) => void }) {
  return (
    <div className="schedule-panel clinic-picker schedule-fields">
      <div>
        <label htmlFor="appointment-clinic">Clínica de demostración</label>
        <select id="appointment-clinic" value={clinic.id} onChange={event => onChange(event.target.value)}>
          {clinics.map(item => <option key={item.id} value={item.id}>{item.name}</option>)}
        </select>
      </div>
      <p className="schedule-meta">Seña mínima: <strong>{depositLabel(clinic.deposit)}</strong></p>
    </div>
  );
}

const attendanceLabels: Record<Attendance, string> = { ...modalities, both: "Presencial y virtual" };

export function OperatorClinicSetup({ view, clinic, operatorId, schedule, dispatch, onClinicChange }: {
  view: "my-clinic" | "team";
  clinic?: Clinic;
  operatorId: string;
  schedule: Schedule;
  dispatch: ScheduleDispatch;
  onClinicChange: (id: string) => void;
}) {
  return (
    <>
      <div className="intro"><div><h1>{view === "my-clinic" ? "Mi veterinaria" : "Equipo"}</h1>{clinic && <p>{clinic.name}</p>}</div></div>
      {!clinic ? <p className="notice">Todavía no tenés una veterinaria asignada</p> : <>
        <OperatorClinicPicker clinics={schedule.clinics} clinic={clinic} onChange={onClinicChange} />
        {view === "my-clinic"
          ? <ClinicSettings key={clinic.id} clinic={clinic} operatorId={operatorId} dispatch={dispatch} feedback={schedule.feedback} />
          : <ClinicTeam key={clinic.id} clinic={clinic} operatorId={operatorId} dispatch={dispatch} feedback={schedule.feedback} team={schedule.veterinarians.filter(person => !person.archived && person.clinicId === clinic.id)} />}
      </>}
    </>
  );
}

function ClinicSettings({ clinic, operatorId, dispatch, feedback }: {
  clinic: Clinic; operatorId: string; dispatch: ScheduleDispatch; feedback: Schedule["feedback"];
}) {
  function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    dispatch({ type: "set-deposit", clinicId: clinic.id, operatorId, deposit: Number(data.get("deposit")), now: Date.now() });
  }

  return (
    <>
      <section className="schedule-panel clinic-profile">
        <h2>Datos de la veterinaria</h2>
        <dl className="schedule-facts">
          <div><dt>Nombre</dt><dd>{clinic.name}</dd></div>
          <div><dt>Dirección</dt><dd>{clinic.address}</dd></div>
          <div><dt>Teléfono</dt><dd>{clinic.phone || "Sin teléfono"}</dd></div>
          <div><dt>Correo electrónico</dt><dd>{clinic.email || "Sin correo"}</dd></div>
        </dl>
      </section>
      <form className="schedule-panel schedule-settings" aria-label="Configurar seña mínima" onSubmit={save}>
        <div className="schedule-fields">
          <div>
            <label htmlFor="minimum-deposit">Seña mínima para turnos</label>
            <input id="minimum-deposit" name="deposit" type="number" min={0} step={1} required defaultValue={clinic.deposit} aria-describedby="minimum-deposit-help" />
            <p className="field-help" id="minimum-deposit-help">Importe en pesos. Ingresá 0 para aceptar turnos sin seña.</p>
            <ScheduleFeedback feedback={feedback?.action === "set-deposit" ? feedback : undefined} />
          </div>
        </div>
        <div className="schedule-actions"><button type="submit" className="primary short">Guardar seña</button></div>
      </form>
    </>
  );
}

function ClinicTeam({ clinic, operatorId, dispatch, feedback, team }: {
  clinic: Clinic; operatorId: string; dispatch: ScheduleDispatch; feedback: Schedule["feedback"]; team: Veterinarian[];
}) {
  const [editor, setEditor] = useState<string | null>(null);
  const [nameError, setNameError] = useState("");
  const selected = team.find(person => person.id === editor);
  function openEditor(id: string) {
    setNameError("");
    dispatch({ type: "clear-feedback" });
    setEditor(id);
  }
  function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const name = String(data.get("name") ?? "").trim();
    if (!name) {
      setNameError("Ingresá el nombre del veterinario.");
      return;
    }
    dispatch({ type: "save-veterinarian", clinicId: clinic.id, operatorId, veterinarianId: selected?.id, name, attendance: data.get("attendance") as Attendance, now: Date.now() });
    setEditor(null);
  }

  return (
    <>
      <div className="schedule-actions"><button type="button" className="primary short" onClick={() => openEditor("new")}><Plus size={18} aria-hidden="true" /> Agregar veterinario</button></div>
      <ScheduleFeedback feedback={feedback?.action === "save-veterinarian" || feedback?.action === "delete-veterinarian" ? feedback : undefined} />
      {editor !== null && (
        <form key={editor} aria-label={selected ? "Editar veterinario" : "Agregar veterinario"} className="schedule-panel schedule-settings" onSubmit={save}>
          <h2>{selected ? "Editar veterinario" : "Agregar veterinario"}</h2>
          <div className="schedule-fields clinic-form-fields">
            <div>
              <label htmlFor="vet-name">Nombre</label>
              <input id="vet-name" name="name" required defaultValue={selected?.name} aria-invalid={!!nameError || undefined} aria-describedby={nameError ? "vet-name-error" : undefined} />
              {nameError && <p className="error" id="vet-name-error" role="alert">{nameError}</p>}
            </div>
            <div>
              <label htmlFor="vet-attendance">Modalidad de atención</label>
              <select id="vet-attendance" name="attendance" required defaultValue={selected?.attendance ?? ""}>
                <option value="" disabled>Elegí una modalidad</option>
                {Object.entries(attendanceLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
              </select>
            </div>
          </div>
          {selected && <p className="field-help">Si deshabilitás una modalidad, se retiran sus horarios futuros. Las reservas y los turnos confirmados se conservan.</p>}
          <div className="schedule-actions">
            <button type="submit" className="primary short">Guardar veterinario</button>
            <button type="button" className="secondary" onClick={() => setEditor(null)}>Cancelar</button>
          </div>
        </form>
      )}
      {team.length === 0 ? <p className="notice">Todavía no hay veterinarios en esta clínica.</p> : (
        <ul className="schedule-stack schedule-list">
          {team.map(person => (
            <li className="schedule-panel clinic-entry team-entry" key={person.id}>
              <h2>{person.name}</h2>
              <p className="schedule-meta">{attendanceLabels[person.attendance]}</p>
              <div className="record-actions clinic-open">
                <button type="button" className="secondary" aria-label={`Editar a ${person.name}`} onClick={() => openEditor(person.id)}>Editar</button>
                <RecordAction name={person.name} onConfirm={() => {
                  if (editor === person.id) setEditor(null);
                  dispatch({ type: "delete-veterinarian", clinicId: clinic.id, operatorId, veterinarianId: person.id, now: Date.now() });
                }} />
              </div>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}
