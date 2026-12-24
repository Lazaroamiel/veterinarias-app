"use client";

import { useState, type FormEvent } from "react";
import { dateLabel, type CompletedCare, type Reservation, type Schedule, type ScheduleDispatch, type Slot } from "../lib/demo-appointments";
import { ScheduleFeedback } from "./appointment-ui";

export function CareRecord({ care }: { care: CompletedCare }) {
  return (
    <section className="care-record">
      <h3>Atención registrada</h3>
      <p className="schedule-meta">{dateLabel.format(care.completedAt)} · {care.veterinarian}</p>
      <dl className="care-notes">
        <div><dt>Nota interna de la clínica</dt><dd>{care.internalNote}</dd></div>
        {care.familyInstructions && <div><dt>Indicaciones para la familia</dt><dd>{care.familyInstructions}</dd></div>}
        {care.followUpDate && <div><dt>Fecha del próximo control</dt><dd>{dateLabel.format(new Date(`${care.followUpDate}T12:00:00`))}</dd></div>}
      </dl>
    </section>
  );
}

export function CompleteCare({ reservation, slot, operatorId, dispatch, feedback }: {
  reservation: Reservation;
  slot: Slot;
  operatorId: string;
  dispatch: ScheduleDispatch;
  feedback: Schedule["feedback"];
}) {
  const [editing, setEditing] = useState(false);
  const careFeedback = feedback?.action === "complete-care" && feedback.reservationId === reservation.id ? feedback : undefined;

  function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    dispatch({
      type: "complete-care",
      clinicId: slot.clinicId,
      operatorId,
      reservationId: reservation.id,
      now: Date.now(),
      details: {
        internalNote: String(data.get("internalNote") ?? ""),
        familyInstructions: String(data.get("familyInstructions") ?? ""),
        followUpDate: String(data.get("followUpDate") ?? ""),
      },
    });
  }

  if (reservation.care) return <><ScheduleFeedback feedback={careFeedback} /><CareRecord care={reservation.care} /></>;
  if (reservation.phase !== "confirmed") return null;
  return editing ? (
    <form className="care-form" aria-labelledby="care-form-title" onSubmit={save}>
      <h3 id="care-form-title">Registrar atención</h3>
      <div className="schedule-fields">
        <div>
          <label htmlFor="care-note">Nota interna de la clínica</label>
          <textarea id="care-note" name="internalNote" rows={3} required />
          <p className="field-help">Visible solo para la clínica.</p>
        </div>
        <div>
          <label htmlFor="care-family">Indicaciones para la familia (opcional)</label>
          <textarea id="care-family" name="familyInstructions" rows={3} />
        </div>
        <div>
          <label htmlFor="care-control">Fecha del próximo control (opcional)</label>
          <input id="care-control" name="followUpDate" type="date" />
        </div>
      </div>
      <ScheduleFeedback feedback={careFeedback} />
      <div className="record-buttons care-form-actions">
        <button type="submit" className="primary short">Guardar atención</button>
        <button type="button" className="secondary" onClick={() => { dispatch({ type: "clear-feedback" }); setEditing(false); }}>Cancelar</button>
      </div>
    </form>
  ) : <div className="schedule-actions"><button type="button" className="primary short" onClick={() => setEditing(true)}>Marcar como atendido</button></div>;
}
