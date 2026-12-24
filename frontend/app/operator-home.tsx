"use client";

import { clinicAppointmentRows, dateKey, dateLabel, isPending, reservationStatus, timeLabel, veterinarianName, type Clinic, type Reservation, type Schedule } from "../lib/demo-appointments";
import { StatusTag } from "./appointment-ui";
import { OperatorClinicPicker } from "./operator-clinic-setup";

export function OperatorHome({ clinic, schedule, onClinicChange, onOpen, onOpenPet }: {
  clinic?: Clinic;
  schedule: Schedule;
  onClinicChange: (id: string) => void;
  onOpen: (reservation: Reservation) => void;
  onOpenPet: (reservation: Reservation) => void;
}) {
  const rows = clinic ? clinicAppointmentRows(schedule, clinic.id).sort((a, b) => a.slot.startsAt - b.slot.startsAt) : [];
  const today = dateKey(schedule.now);
  const panels = [
    { id: "home-today", title: "Turnos de hoy", empty: "No hay turnos para hoy.", rows: rows.filter(({ slot }) => dateKey(slot.startsAt) === today) },
    { id: "home-pending", title: "Solicitudes pendientes", empty: "No hay solicitudes pendientes.", rows: rows.filter(({ reservation }) => isPending(reservation)) },
  ];

  return (
    <>
      {clinic && schedule.clinics.length > 1 && <OperatorClinicPicker clinics={schedule.clinics} clinic={clinic} onChange={onClinicChange} />}
      <div className="operator-home-blocks">
        {panels.map(panel => (
          <section className="schedule-panel" key={panel.id} aria-labelledby={panel.id}>
            <h2 id={panel.id}>{panel.title}</h2>
            {panel.rows.length === 0 ? <p className="schedule-meta">{panel.empty}</p> : (
              <ul className="schedule-stack schedule-list">
                {panel.rows.map(({ reservation, slot }) => (
                  <li key={reservation.id} className="schedule-record">
                    <div className="schedule-record-heading">
                      <h3>{reservation.petName}</h3>
                      <StatusTag status={reservationStatus(reservation)} />
                    </div>
                    <p className="schedule-meta">{dateLabel.format(slot.startsAt)} · {timeLabel.format(slot.startsAt)}</p>
                    <p className="schedule-meta">{reservation.care?.veterinarian ?? veterinarianName(slot, schedule.veterinarians)}</p>
                    <div className="schedule-actions">
                      <button type="button" className="secondary" onClick={() => onOpen(reservation)}>Abrir detalle</button>
                      <button type="button" className="secondary" onClick={() => onOpenPet(reservation)}>Ver ficha de la mascota</button>
                    </div>
                  </li>
                ))}
              </ul>
            )}
          </section>
        ))}
      </div>
    </>
  );
}
