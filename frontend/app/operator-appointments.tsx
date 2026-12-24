"use client";

import { CalendarPlus, ClipboardList } from "lucide-react";
import { useState, type FormEvent } from "react";
import {
  acceptsModality, activeReservations, appointmentMinutes, clinicAppointmentRows, dateKey, dateLabel, depositLabel, isActiveAppointment, isPending, modalities, pendingLabel, reservationStatus, slotStatus, slotSupportsModality, timeLabel, veterinarianName,
  type Clinic, type Modality, type Reservation, type Schedule, type ScheduleDispatch, type Slot,
} from "../lib/demo-appointments";
import { AppointmentCalendar, AppointmentDay } from "./appointment-calendar";
import { AppointmentFacts, ReservationDeadline, ScheduleFeedback, ScheduleLegend, StatusTag } from "./appointment-ui";
import { OperatorClinicPicker } from "./operator-clinic-setup";
import { RecordAction } from "./record-action";
import { CompleteCare } from "./operator-care";

export type OperatorAppointmentView = "agenda" | "publish" | "pending";
const viewTitles = { agenda: "Mis turnos", publish: "Publicar horarios", pending: "Solicitudes pendientes" };
const slotLabel = { singular: "horario", plural: "horarios" };

export function OperatorAppointments({ view, schedule, dispatch, clinicId, operatorId, agendaDate, appointmentId, onAgendaDateChange, onClinicChange, onOpen, onOpenPet, onOpenDetail }: {
  view: OperatorAppointmentView;
  schedule: Schedule;
  dispatch: ScheduleDispatch;
  clinicId: string;
  operatorId: string;
  agendaDate: Date;
  appointmentId?: string;
  onAgendaDateChange: (date: Date) => void;
  onClinicChange: (clinicId: string) => void;
  onOpen: (view: "publish" | "pending") => void;
  onOpenPet: (reservation: Reservation) => void;
  onOpenDetail: (reservation: Reservation) => void;
}) {
  const clinic = schedule.clinics.find(item => item.id === clinicId && item.operatorId === operatorId);
  if (!clinic) return null;
  const rows = clinicAppointmentRows(schedule, clinic.id);
  if (appointmentId) {
    const row = rows.find(({ reservation }) => reservation.id === appointmentId);
    if (!row) return <p className="notice" role="status">Este turno no está disponible para la veterinaria seleccionada.</p>;
    return <OperatorAppointmentDetail key={appointmentId} {...row} clinic={clinic} schedule={schedule} operatorId={operatorId} dispatch={dispatch} onOpenPet={() => onOpenPet(row.reservation)} />;
  }
  const slots = schedule.slots.filter(slot => slot.clinicId === clinic.id).sort((first, second) => first.startsAt - second.startsAt);
  const pending = rows.filter(({ reservation }) => isPending(reservation));
  const feedback = schedule.feedback;
  const feedbackInRequest = pending.some(({ reservation }) => reservation.id === feedback?.reservationId);

  return (
    <>
      <div className="intro operator-schedule-intro">
        <div><h1>{viewTitles[view]}</h1><p>{clinic.name}</p></div>
        {view === "agenda" && <div className="schedule-actions">
          <button type="button" className="primary short" onClick={() => onOpen("publish")}><CalendarPlus size={19} aria-hidden="true" /> Publicar horarios</button>
          <button type="button" className="secondary pending-access" onClick={() => onOpen("pending")}>
            <ClipboardList size={18} aria-hidden="true" /> Solicitudes pendientes <span>{pending.length}</span>
          </button>
        </div>}
      </div>

      <OperatorClinicPicker clinics={schedule.clinics} clinic={clinic} onChange={onClinicChange} />

      {view === "agenda" && <OperatorAgenda key={clinic.id} clinic={clinic} operatorId={operatorId} slots={slots} schedule={schedule} dispatch={dispatch}
        selectedDate={agendaDate} onSelectDate={onAgendaDateChange} onOpenPet={onOpenPet} onOpenDetail={onOpenDetail} />}
      {view === "publish" && <PublishHours key={clinic.id} clinic={clinic} schedule={schedule} dispatch={dispatch} />}
      {view === "pending" && (
        <>
          {!feedbackInRequest && <ScheduleFeedback feedback={feedback} />}
          {pending.length === 0 ? <p className="notice">No hay solicitudes pendientes para esta clínica.</p> : (
            <div className="schedule-stack">
              {pending.map(({ reservation, slot }) => (
                <OperatorRequest key={reservation.id} reservation={reservation} slot={slot} veterinarian={veterinarianName(slot, schedule.veterinarians)} operatorId={operatorId} dispatch={dispatch}
                  onOpenPet={() => onOpenPet(reservation)} feedback={feedback?.reservationId === reservation.id ? feedback : undefined} />
              ))}
            </div>
          )}
          {rows.length > pending.length && (
            <details className="schedule-panel schedule-settings">
              <summary>Historial de solicitudes</summary>
              <div className="schedule-stack">
                {rows.filter(({ reservation }) => !isPending(reservation)).map(({ reservation, slot }) => (
                  <article key={reservation.id} className="schedule-record">
                    <div className="schedule-record-heading">
                      <h3>{reservation.patientName} · {reservation.petName}</h3>
                      <StatusTag status={reservationStatus(reservation)} />
                    </div>
                    <AppointmentFacts slot={slot} veterinarian={veterinarianName(slot, schedule.veterinarians)} pet={reservation.petName} deposit={reservation.deposit} />
                    <ReservationDeadline reservation={reservation} />
                    <div className="schedule-actions">
                      <button type="button" className="secondary" onClick={() => onOpenDetail(reservation)}>Abrir detalle</button>
                      <OpenPetButton onOpen={() => onOpenPet(reservation)} />
                    </div>
                  </article>
                ))}
              </div>
            </details>
          )}
        </>
      )}
    </>
  );
}

function OperatorAppointmentDetail({ reservation, slot, clinic, schedule, operatorId, dispatch, onOpenPet }: {
  reservation: Reservation;
  slot: Slot;
  clinic: Clinic;
  schedule: Schedule;
  operatorId: string;
  dispatch: ScheduleDispatch;
  onOpenPet: () => void;
}) {
  const pending = isPending(reservation);
  const veterinarian = reservation.care?.veterinarian ?? veterinarianName(slot, schedule.veterinarians);
  const feedback = schedule.feedback?.reservationId === reservation.id ? schedule.feedback : undefined;
  return (
    <>
      <div className="intro"><div><h1>{pending ? "Detalle de la solicitud" : "Detalle del turno"}</h1><p>{clinic.name}</p></div></div>
      {pending ? <OperatorRequest reservation={reservation} slot={slot} veterinarian={veterinarian} operatorId={operatorId} dispatch={dispatch} feedback={feedback} onOpenPet={onOpenPet} /> : (
        <article className="schedule-panel">
          <div className="schedule-record-heading"><h2>{reservation.petName}</h2><StatusTag status={reservationStatus(reservation)} /></div>
          <AppointmentFacts slot={slot} veterinarian={veterinarian} pet={reservation.petName} patientName={reservation.patientName} deposit={reservation.deposit} />
          {feedback?.action !== "complete-care" && <ScheduleFeedback feedback={feedback} />}
          <CompleteCare reservation={reservation} slot={slot} operatorId={operatorId} dispatch={dispatch} feedback={feedback} />
          <div className="schedule-actions">
            <OpenPetButton onOpen={onOpenPet} />
            {isActiveAppointment(reservation, slot, schedule.now) && <CancelReservation reservation={reservation} slot={slot} operatorId={operatorId} dispatch={dispatch} />}
          </div>
        </article>
      )}
    </>
  );
}

function OperatorAgenda({ clinic, operatorId, slots, schedule, dispatch, selectedDate, onSelectDate, onOpenPet, onOpenDetail }: {
  clinic: Clinic;
  operatorId: string;
  slots: Slot[];
  schedule: Schedule;
  dispatch: ScheduleDispatch;
  selectedDate: Date;
  onSelectDate: (date: Date) => void;
  onOpenPet: (reservation: Reservation) => void;
  onOpenDetail: (reservation: Reservation) => void;
}) {
  const active = activeReservations(schedule.reservations);
  const visibleSlots = slots.filter(slot => active.has(slot.id) || (slot.startsAt > schedule.now && slotSupportsModality(slot, schedule.veterinarians)));
  const daySlots = visibleSlots.filter(slot => dateKey(slot.startsAt) === dateKey(selectedDate));

  function saveSettings(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    dispatch({ type: "configure", clinicId: clinic.id, now: Date.now(), settings: {
      deposit: clinic.deposit, reviewMinutes: Number(form.get("reviewMinutes")), paymentMinutes: Number(form.get("paymentMinutes")),
    } });
  }

  return (
    <>
      <details className="schedule-panel schedule-settings">
        <summary>Configurar plazos (demo)</summary>
        <form onSubmit={saveSettings}>
          <div className="schedule-fields">
            <div><label htmlFor="clinic-review">Plazo para atender (minutos)</label><input id="clinic-review" name="reviewMinutes" type="number" required min={1} step={1} defaultValue={clinic.reviewMinutes} /></div>
            <div><label htmlFor="clinic-payment">Plazo para pagar (minutos)</label><input id="clinic-payment" name="paymentMinutes" type="number" required min={1} step={1} defaultValue={clinic.paymentMinutes} /></div>
          </div>
          <div className="schedule-actions"><button className="primary short" type="submit">Guardar configuración</button></div>
          <ScheduleFeedback feedback={schedule.feedback?.action === "configure" ? schedule.feedback : undefined} />
        </form>
      </details>
      <ScheduleFeedback feedback={schedule.feedback?.action === "delete-slot" || schedule.feedback?.action === "cancel-reservation" ? schedule.feedback : undefined} />
      <ScheduleLegend />
      <div className="appointments-layout">
        <AppointmentCalendar now={schedule.now} selectedDate={selectedDate} onSelectDate={onSelectDate} dates={visibleSlots.map(slot => slot.startsAt)} entryLabel={slotLabel} />
        <AppointmentDay selectedDate={selectedDate}>
          {daySlots.length === 0 ? <p className="appointment-empty">No hay horarios para este día.</p> : (
            <ul className="schedule-stack schedule-list">
              {daySlots.map(slot => {
                const reservation = active.get(slot.id);
                const status = slotStatus(reservation);
                return (
                  <li key={slot.id} className={`booking-slot ${status}`}>
                    <div>
                      <strong>{timeLabel.format(slot.startsAt)} · {veterinarianName(slot, schedule.veterinarians)}</strong>
                      <p>{modalities[slot.modality]}{reservation ? ` · ${reservation.petName}` : ""}</p>
                      {reservation && isPending(reservation) && <p>{pendingLabel(reservation)}</p>}
                    </div>
                    <StatusTag status={status} />
                    {reservation && <details className="slot-details">
                      <summary>Detalle del turno</summary>
                      <AppointmentFacts slot={slot} veterinarian={veterinarianName(slot, schedule.veterinarians)} pet={reservation.petName}
                        patientName={reservation.patientName} deposit={reservation.deposit} />
                      <div className="schedule-actions">
                        <button type="button" className="secondary" onClick={() => onOpenDetail(reservation)}>{reservation.phase === "confirmed" ? "Registrar atención" : "Abrir detalle"}</button>
                        <OpenPetButton onOpen={() => onOpenPet(reservation)} />
                      </div>
                    </details>}
                    {(!reservation || isActiveAppointment(reservation, slot, schedule.now)) && <div className="record-actions">
                      {!reservation && <RecordAction name={`Horario de ${veterinarianName(slot, schedule.veterinarians)} del ${dateLabel.format(slot.startsAt)} a las ${timeLabel.format(slot.startsAt)}`}
                        onConfirm={() => dispatch({ type: "delete-slot", clinicId: clinic.id, operatorId, slotId: slot.id, now: Date.now() })} />}
                      {reservation &&
                        <CancelReservation reservation={reservation} slot={slot} operatorId={operatorId} dispatch={dispatch} />}
                    </div>}
                  </li>
                );
              })}
            </ul>
          )}
        </AppointmentDay>
      </div>
    </>
  );
}

function PublishHours({ clinic, schedule, dispatch }: { clinic: Clinic; schedule: Schedule; dispatch: ScheduleDispatch }) {
  const providers = schedule.veterinarians.filter(person => !person.archived && person.clinicId === clinic.id);
  const [veterinarianId, setVeterinarianId] = useState("");
  const [modality, setModality] = useState("");
  const provider = providers.length === 1 ? providers[0] : providers.find(person => person.id === veterinarianId);
  const enabledModalities = provider ? (Object.keys(modalities) as Modality[]).filter(mode => acceptsModality(provider, mode)) : [];
  if (providers.length === 0) return <p className="notice">Agregá un veterinario en Equipo para publicar horarios.</p>;

  function publish(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    dispatch({
      type: "publish", clinicId: clinic.id, veterinarianId: String(form.get("veterinarian")),
      date: String(form.get("date")), time: String(form.get("time")), modality: form.get("modality") as Modality, now: Date.now(),
    });
  }

  return (
    <form className="schedule-panel" onSubmit={publish} aria-label="Publicar horarios">
      <p className="schedule-meta">Cada horario dura {appointmentMinutes} minutos. El mismo veterinario no puede atender dos turnos superpuestos, aunque sean de distintas modalidades.</p>
      <div className="schedule-fields">
        <div>
          <label htmlFor="publish-veterinarian">Veterinario</label>
          <select id="publish-veterinarian" name="veterinarian" required value={provider?.id ?? ""} onChange={event => { setVeterinarianId(event.target.value); setModality(""); }}>
            <option value="" disabled>Elegí un veterinario</option>
            {providers.map(person => <option key={person.id} value={person.id}>{person.name}</option>)}
          </select>
        </div>
        <div>
          <label htmlFor="publish-modality">Modalidad</label>
          <select id="publish-modality" name="modality" required disabled={!provider} value={modality} onChange={event => setModality(event.target.value)}>
            <option value="" disabled>Elegí la modalidad</option>
            {enabledModalities.map(mode => <option key={mode} value={mode}>{modalities[mode]}</option>)}
          </select>
        </div>
        <div><label htmlFor="publish-date">Fecha</label><input id="publish-date" name="date" type="date" required min={dateKey(schedule.now)} /></div>
        <div><label htmlFor="publish-time">Hora</label><input id="publish-time" name="time" type="time" required /></div>
      </div>
      <div className="schedule-actions"><button type="submit" className="primary short" disabled={!provider}>Publicar horario</button></div>
      <ScheduleFeedback feedback={schedule.feedback?.action === "publish" ? schedule.feedback : undefined} />
    </form>
  );
}

function CancelReservation({ reservation, slot, operatorId, dispatch }: {
  reservation: Reservation;
  slot: Slot;
  operatorId: string;
  dispatch: ScheduleDispatch;
}) {
  return <RecordAction action="Cancelar turno" name={`${reservation.petName} · ${dateLabel.format(slot.startsAt)} · ${timeLabel.format(slot.startsAt)}`}
    onConfirm={() => dispatch({ type: "cancel-reservation", clinicId: slot.clinicId, operatorId, reservationId: reservation.id, now: Date.now() })} />;
}

function OpenPetButton({ onOpen }: { onOpen: () => void }) {
  return <button type="button" className="secondary" onClick={onOpen}>Ver ficha de la mascota</button>;
}

function OperatorRequest({ reservation, slot, veterinarian, operatorId, dispatch, feedback, onOpenPet }: {
  reservation: Reservation;
  slot: Slot;
  veterinarian: string;
  operatorId: string;
  dispatch: ScheduleDispatch;
  feedback: Schedule["feedback"];
  onOpenPet: () => void;
}) {
  const linkId = `payment-${reservation.id}`;
  const linkError = feedback?.action === "send-link" && feedback.error;
  const context = { clinicId: slot.clinicId, reservationId: reservation.id };
  function sendLink(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    dispatch({ ...context, type: "send-link", link: String(form.get("link")), now: Date.now() });
  }

  return (
    <article className="schedule-panel operator-request">
      <div className="schedule-record-heading"><h2>{reservation.patientName} · {reservation.petName}</h2><StatusTag status="reserved" /></div>
      <p className="schedule-meta"><strong>{pendingLabel(reservation)}</strong></p>
      <AppointmentFacts slot={slot} veterinarian={veterinarian} pet={reservation.petName} patientName={reservation.patientName} deposit={reservation.deposit} />
      <ReservationDeadline reservation={reservation} />

      {reservation.phase === "needs-link" && (
        <form className="schedule-payment schedule-fields" onSubmit={sendLink}>
          <div>
            <label htmlFor={linkId}>Link de pago de demostración</label>
            <input
              id={linkId}
              name="link"
              type="url"
              required
              placeholder="https://example.com/pago-demo"
              aria-invalid={linkError || undefined}
              aria-describedby={linkError ? `${linkId}-error ${linkId}-help` : `${linkId}-help`}
            />
            {linkError && <ScheduleFeedback id={`${linkId}-error`} feedback={feedback} />}
            <p id={`${linkId}-help`} className="field-help">Importe de la seña: {depositLabel(reservation.deposit)}. No se genera ningún cobro real.</p>
          </div>
          <div className="schedule-actions"><button type="submit" className="primary short">Enviar link de demo</button></div>
        </form>
      )}

      {reservation.phase === "awaiting-payment" && (
        <p className="schedule-meta">{reservation.demoPaymentReported ? "El paciente informó el pago de prueba." : "El paciente todavía no simuló el pago de la seña."}</p>
      )}
      <div className="schedule-actions">
        {reservation.phase === "awaiting-payment" && (
          <button type="button" className="primary short" disabled={!reservation.demoPaymentReported} onClick={() => dispatch({ ...context, type: "verify-payment", now: Date.now() })}>Verificar pago de demo</button>
        )}
        {reservation.phase === "awaiting-confirmation" && (
          <button type="button" className="primary short" onClick={() => dispatch({ ...context, type: "confirm", now: Date.now() })}>Confirmar turno</button>
        )}
        {reservation.expiresAt !== null && (
          <button type="button" className="secondary" onClick={() => dispatch({ ...context, type: "simulate-expiry", now: Date.now() })}>Simular vencimiento</button>
        )}
      </div>
      <div className="schedule-actions">
        <OpenPetButton onOpen={onOpenPet} />
        <CancelReservation reservation={reservation} slot={slot} operatorId={operatorId} dispatch={dispatch} />
      </div>
      {!linkError && <ScheduleFeedback feedback={feedback} />}
    </article>
  );
}
