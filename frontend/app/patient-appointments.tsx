"use client";

import { CalendarPlus, PawPrint } from "lucide-react";
import { useState } from "react";
import {
  acceptsModality, activeReservations, dateKey, dateLabel, demoPatient, depositLabel, modalities, reservationStatus, slotStatus, timeLabel, validHttpsLink, veterinarianName,
  type Modality, type Reservation, type Schedule, type ScheduleDispatch, type Slot,
} from "../lib/demo-appointments";
import { AppointmentCalendar, AppointmentDay } from "./appointment-calendar";
import { AppointmentFacts, ReservationDeadline, ScheduleFeedback, ScheduleLegend, StatusTag } from "./appointment-ui";
import type { Pet } from "./pets-section";

const turnLabel = { singular: "turno", plural: "turnos" };
const slotLabel = { singular: "horario", plural: "horarios" };
const shortDate = new Intl.DateTimeFormat("es-AR", { day: "numeric", month: "short", year: "numeric" });

export function PatientAppointments({ schedule, dispatch, onRequest }: {
  schedule: Schedule;
  dispatch: ScheduleDispatch;
  onRequest: () => void;
}) {
  const rows = schedule.reservations.filter(reservation => reservation.patientId === demoPatient.id).flatMap(reservation => {
    const slot = schedule.slots.find(item => item.id === reservation.slotId);
    return slot ? [{ reservation, slot }] : [];
  });
  const [selectedDate, setSelectedDate] = useState(() => new Date(rows[rows.length - 1]?.slot.startsAt ?? schedule.now));
  const selected = dateKey(selectedDate);
  const selectedRows = rows.filter(({ slot }) => dateKey(slot.startsAt) === selected);
  const otherRows = rows.filter(({ slot }) => dateKey(slot.startsAt) !== selected);

  return (
    <>
      <div className="intro">
        <div><h1>Mis turnos</h1><p>Consultá tus turnos o elegí un horario para solicitar uno nuevo.</p></div>
        <button type="button" className="primary short" onClick={onRequest}><CalendarPlus size={19} aria-hidden="true" /> Solicitar turno</button>
      </div>
      {otherRows.length > 0 && (
        <section className="schedule-panel appointment-shortcuts">
          <h2>Turnos en otras fechas</h2>
          <div className="schedule-stack">
            {otherRows.map(({ reservation, slot }) => (
              <button type="button" key={reservation.id} className="secondary patient-turn-shortcut" onClick={() => setSelectedDate(new Date(slot.startsAt))}>
                <PatientTurnSummary reservation={reservation} slot={slot} veterinarian={reservation.care?.veterinarian ?? veterinarianName(slot, schedule.veterinarians)} />
              </button>
            ))}
          </div>
        </section>
      )}
      <div className="appointments-layout patient-turn-layout">
        <AppointmentCalendar now={schedule.now} selectedDate={selectedDate} onSelectDate={setSelectedDate} dates={rows.map(({ slot }) => slot.startsAt)} entryLabel={turnLabel} />
        <AppointmentDay selectedDate={selectedDate}>
          {selectedRows.length === 0 ? <p className="appointment-empty">No hay turnos para este día</p> : (
            <div className="schedule-stack">
              {selectedRows.map(({ reservation, slot }) => (
                <PatientReservation key={reservation.id} reservation={reservation} slot={slot} schedule={schedule} dispatch={dispatch} />
              ))}
            </div>
          )}
        </AppointmentDay>
      </div>
    </>
  );
}

function PatientTurnSummary({ reservation, slot, veterinarian }: { reservation: Reservation; slot: Slot; veterinarian: string }) {
  return (
    <span className="patient-turn-summary">
      <span className="schedule-record-heading"><strong>{reservation.petName}</strong><StatusTag patient status={reservationStatus(reservation)} /></span>
      <span className="patient-turn-time">{shortDate.format(slot.startsAt)} · {timeLabel.format(slot.startsAt)}</span>
      <span className="schedule-meta">{veterinarian} · {modalities[slot.modality]}</span>
    </span>
  );
}

function PatientReservation({ reservation, slot, schedule, dispatch }: {
  reservation: Reservation;
  slot: Slot;
  schedule: Schedule;
  dispatch: ScheduleDispatch;
}) {
  const [showPayment, setShowPayment] = useState(false);
  const clinic = schedule.clinics.find(item => item.id === slot.clinicId);
  const veterinarian = reservation.care?.veterinarian ?? veterinarianName(slot, schedule.veterinarians);
  const instructions = reservation.care?.familyInstructions;
  const followUp = reservation.care?.followUpDate;
  const videoUrl = reservation.videoUrl && validHttpsLink(reservation.videoUrl) ? reservation.videoUrl : undefined;
  return (
    <article className="schedule-record">
      <PatientTurnSummary reservation={reservation} slot={slot} veterinarian={veterinarian} />
      <details className="slot-details patient-turn-detail">
        <summary aria-label={`Detalle del turno de ${reservation.petName}`}>Detalle del turno</summary>
        <dl className="schedule-facts">
          {clinic && <div><dt>Veterinaria</dt><dd>{clinic.name}</dd></div>}
          <div><dt>Seña</dt><dd>{depositLabel(reservation.deposit)}</dd></div>
        </dl>
      <ReservationDeadline reservation={reservation} />
      {reservation.phase === "needs-link" && <p className="schedule-meta">Cuando la veterinaria envíe el link de pago de la seña, aparecerá acá.</p>}
      {reservation.phase === "awaiting-confirmation" && <p className="schedule-meta">{reservation.deposit > 0 ? "La veterinaria verificó el pago. Falta confirmar el turno." : "La veterinaria va a revisar tu solicitud. No hay seña que pagar."}</p>}
      {reservation.phase === "expired" && <p className="schedule-meta">La reserva venció. Podés solicitar otro horario.</p>}
      {reservation.phase === "cancelled" && <p className="schedule-meta">La veterinaria canceló el turno. Podés solicitar otro horario.</p>}
      {reservation.phase === "confirmed" && (slot.modality === "in-person" ? (
        <p className="schedule-meta">Presentate en {clinic?.address ?? "la veterinaria"} el día del turno.</p>
      ) : videoUrl ? (
        <p className="schedule-meta"><a href={videoUrl} target="_blank" rel="noreferrer">Ingresar a la consulta virtual</a></p>
      ) : <p className="schedule-meta">El enlace de acceso aparecerá acá cuando la veterinaria lo comparta.</p>)}
      {reservation.phase === "attended" && (
        <dl className="care-notes">
          <div><dt>Indicaciones para la familia</dt><dd>{instructions || "La veterinaria no compartió indicaciones para este turno."}</dd></div>
          {followUp && <div><dt>Fecha del próximo control</dt><dd>{dateLabel.format(new Date(`${followUp}T12:00:00`))}</dd></div>}
        </dl>
      )}
      {reservation.phase === "awaiting-payment" && (reservation.demoPaymentReported ? (
        <p className="schedule-meta">Pago de demostración informado. La veterinaria todavía debe verificarlo.</p>
      ) : <>
        <p className="schedule-meta">La veterinaria envió el link de pago de la seña.</p>
        {!showPayment ? <div className="schedule-actions"><button type="button" className="primary short" onClick={() => setShowPayment(true)}>Pagar seña</button></div> : (
          <div className="schedule-payment">
            <p>Pago de demostración por <strong>{depositLabel(reservation.deposit)}</strong>. No se realizará un cobro.</p>
            <div className="schedule-actions">
              <button type="button" className="primary short" onClick={() => dispatch({ type: "report-payment", reservationId: reservation.id, now: Date.now() })}>Simular pago</button>
              <button type="button" className="secondary" onClick={() => setShowPayment(false)}>Cancelar</button>
            </div>
          </div>
        )}
        <ScheduleFeedback feedback={schedule.feedback?.action === "report-payment" && schedule.feedback.reservationId === reservation.id ? schedule.feedback : undefined} />
      </>)}
      </details>
    </article>
  );
}

export function RequestAppointment({ schedule, dispatch, pets, onPets, onFinish }: {
  schedule: Schedule;
  dispatch: ScheduleDispatch;
  pets: Pet[];
  onPets: () => void;
  onFinish: () => void;
}) {
  const [petId, setPetId] = useState("");
  const [modality, setModality] = useState<Modality | "">("");
  const [veterinarianId, setVeterinarianId] = useState("");
  const [chosenDate, setChosenDate] = useState<Date>();
  const [slotId, setSlotId] = useState("");
  const pet = pets.length === 1 ? pets[0] : pets.find(item => String(item.id) === petId);
  const occupied = activeReservations(schedule.reservations);
  const offered = schedule.slots.filter(slot => !slot.withdrawn && slot.modality === modality && slot.startsAt > schedule.now).sort((first, second) => first.startsAt - second.startsAt);
  const providers = modality ? schedule.veterinarians.filter(person => !person.archived && acceptsModality(person, modality)) : [];
  const provider = providers.length === 1 ? providers[0] : providers.find(person => person.id === veterinarianId);
  const slots = offered.filter(slot => slot.veterinarianId === provider?.id);
  const firstAvailable = slots.find(slot => !occupied.has(slot.id));
  const providerClinic = schedule.clinics.find(item => item.id === provider?.clinicId);
  const selectedDate = chosenDate ?? new Date(firstAvailable?.startsAt ?? slots[0]?.startsAt ?? schedule.now);
  const daySlots = slots.filter(slot => dateKey(slot.startsAt) === dateKey(selectedDate));
  const selectedSlot = daySlots.find(slot => slot.id === slotId && !occupied.has(slot.id));
  const clinic = schedule.clinics.find(item => item.id === selectedSlot?.clinicId);
  const receipt = schedule.feedback?.action === "reserve" ? schedule.feedback : undefined;

  if (receipt && !receipt.error) return (
    <section className="schedule-panel">
      <h1>Solicitud enviada</h1>
      <ScheduleFeedback feedback={receipt} />
      <div className="schedule-actions"><button type="button" className="primary short" onClick={onFinish}>Ver mis turnos</button></div>
    </section>
  );

  if (pets.length === 0) return (
    <>
      <div className="intro"><h1>Solicitar turno</h1></div>
      <section className="empty module">
        <span className="empty-icon"><PawPrint size={28} aria-hidden="true" /></span>
        <h2>Primero agregá una mascota</h2>
        <p>Necesitás tener una mascota cargada para solicitar un turno.</p>
        <button type="button" className="primary short" onClick={onPets}>Ir a Mis mascotas</button>
      </section>
    </>
  );

  return (
    <>
      <div className="intro"><div><h1>Solicitar turno</h1><p>Elegí la mascota, la modalidad y un horario disponible.</p></div></div>
      <div className="schedule-panel schedule-fields booking-preferences">
        <div>
          <label htmlFor="booking-pet">Mascota</label>
          <select id="booking-pet" value={pet?.id ?? ""} onChange={event => setPetId(event.target.value)}>
            <option value="" disabled>Elegí una mascota</option>
            {pets.map(item => <option key={item.id} value={item.id}>{item.name} · {item.species}</option>)}
          </select>
        </div>
        <div>
          <label htmlFor="booking-modality">Modalidad</label>
          <select id="booking-modality" value={modality} disabled={!pet} onChange={event => {
            setModality(event.target.value as Modality);
            setVeterinarianId("");
            setChosenDate(undefined);
            setSlotId("");
          }}>
            <option value="" disabled>Elegí la modalidad</option>
            {Object.entries(modalities).map(([key, name]) => <option key={key} value={key}>{name}</option>)}
          </select>
        </div>
        <div>
          <label htmlFor="booking-veterinarian">Veterinario</label>
          <select id="booking-veterinarian" value={provider?.id ?? ""} disabled={!modality || providers.length === 0} onChange={event => {
            setVeterinarianId(event.target.value);
            setChosenDate(undefined);
            setSlotId("");
          }}>
            <option value="" disabled>Elegí un veterinario</option>
            {schedule.clinics.filter(item => providers.some(person => person.clinicId === item.id)).map(item => (
              <optgroup key={item.id} label={item.name}>
                {providers.filter(person => person.clinicId === item.id).map(person => {
                  const next = offered.find(slot => slot.veterinarianId === person.id && !occupied.has(slot.id));
                  return <option key={person.id} value={person.id}>{person.name}{next ? ` · ${shortDate.format(next.startsAt)}, ${timeLabel.format(next.startsAt)}` : ""}</option>;
                })}
              </optgroup>
            ))}
          </select>
        </div>
        {providerClinic && (
          <p className="booking-availability schedule-meta">
            <strong>{providerClinic.name}</strong>{firstAvailable ? ` · Próximo horario: ${shortDate.format(firstAvailable.startsAt)}, ${timeLabel.format(firstAvailable.startsAt)}` : " · Sin horarios disponibles por ahora"}
          </p>
        )}
      </div>
      {modality && providers.length === 0 && <p className="notice">Todavía no hay profesionales habilitados para esta modalidad.</p>}
      {provider && (
        <>
          <ScheduleLegend />
          <div className="appointments-layout">
            <AppointmentCalendar now={schedule.now} selectedDate={selectedDate} onSelectDate={date => { setChosenDate(date); setSlotId(""); }} dates={slots.map(slot => slot.startsAt)} entryLabel={slotLabel} />
            <AppointmentDay selectedDate={selectedDate}>
              {daySlots.length === 0 ? <p className="appointment-empty">No hay horarios publicados para este día.</p> : (
                <div className="schedule-stack" aria-label="Horarios del día">
                  {daySlots.map(slot => {
                    const status = slotStatus(occupied.get(slot.id));
                    const hour = timeLabel.format(slot.startsAt);
                    return (
                      <button key={slot.id} type="button" className={`booking-slot ${status}`} aria-pressed={selectedSlot?.id === slot.id} disabled={status !== "available"} onClick={() => {
                        setChosenDate(new Date(slot.startsAt));
                        setSlotId(slot.id);
                      }}>
                        <strong>{hour}</strong><StatusTag status={status} />
                      </button>
                    );
                  })}
                </div>
              )}
            </AppointmentDay>
          </div>
        </>
      )}
      {selectedSlot && pet && clinic && (
        <section className="schedule-panel booking-summary">
          <h2>Revisá tu solicitud</h2>
          <AppointmentFacts slot={selectedSlot} veterinarian={veterinarianName(selectedSlot, schedule.veterinarians)} pet={pet.name} deposit={clinic.deposit} clinicName={clinic.name} />
          <div className="schedule-actions">
            <button type="button" className="primary short" onClick={() => dispatch({ type: "reserve", slotId: selectedSlot.id, petId: pet.id, petName: pet.name, now: Date.now() })}>Enviar solicitud</button>
          </div>
        </section>
      )}
      <ScheduleFeedback feedback={receipt} />
    </>
  );
}
