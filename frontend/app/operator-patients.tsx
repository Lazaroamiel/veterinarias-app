"use client";

import { ArrowRight, PawPrint } from "lucide-react";
import { useState } from "react";
import {
  dateLabel, demoPatient, modalities, reservationStatus, timeLabel, veterinarianName,
  type Clinic, type Reservation, type Schedule, type Slot,
} from "../lib/demo-appointments";
import { StatusTag } from "./appointment-ui";
import { OperatorClinicPicker } from "./operator-clinic-setup";
import { PetPhoto, petAgeLabel, type Pet } from "./pets-section";

type Visit = { reservation: Reservation; slot: Slot };
type PatientRecord = { key: string; name: string; pet?: Pet; owner: Reservation; visits: Visit[] };

export function patientRecordKey(reservation: Reservation) {
  return `${encodeURIComponent(reservation.patientId)}/${reservation.petId}`;
}

function clinicPatients(schedule: Schedule, clinicId: string, pets: Pet[]) {
  const slots = new Map(schedule.slots.filter(slot => slot.clinicId === clinicId).map(slot => [slot.id, slot]));
  const familyPets = new Map(pets.map(pet => [pet.id, pet]));
  const visits = schedule.reservations.flatMap(reservation => {
    const slot = slots.get(reservation.slotId);
    return slot ? [{ reservation, slot }] : [];
  }).sort((a, b) => b.slot.startsAt - a.slot.startsAt);
  const records = new Map<string, PatientRecord>();
  for (const visit of visits) {
    const { reservation } = visit;
    const key = patientRecordKey(reservation);
    const entry = records.get(key);
    if (entry) {
      entry.visits.push(visit);
      continue;
    }
    const pet = reservation.patientId === demoPatient.id ? familyPets.get(reservation.petId) : undefined;
    records.set(key, { key, pet, name: pet?.name ?? reservation.petName, owner: reservation, visits: [visit] });
  }
  return records;
}

function searchable(value: string) {
  return value.normalize("NFD").replace(/\p{Diacritic}/gu, "").toLocaleLowerCase("es-AR").trim();
}

export function OperatorPatients({ enabled, schedule, clinic, pets, recordKey, onClinicChange, onOpen }: {
  enabled: boolean;
  schedule: Schedule;
  clinic?: Clinic;
  pets: Pet[];
  recordKey?: string;
  onClinicChange: (id: string) => void;
  onOpen: (key: string) => void;
}) {
  const [query, setQuery] = useState("");
  if (!enabled || !clinic) return (
    <>
      <div className="intro"><h1>Pacientes</h1></div>
      <p className="notice">{enabled ? "Todavía no tenés una veterinaria asignada." : "Las fichas de pacientes están disponibles en la demo."}</p>
    </>
  );
  const records = clinicPatients(schedule, clinic.id, pets);
  if (recordKey) {
    const record = records.get(recordKey);
    return record ? <PetRecord record={record} clinic={clinic} veterinarians={schedule.veterinarians} /> :
      <p className="notice" role="status">Esta ficha no está disponible para la veterinaria seleccionada.</p>;
  }

  const term = searchable(query);
  const matches = [...records.values()]
    .filter(record => searchable(record.name).includes(term) || searchable(record.owner.patientName).includes(term))
    .sort((a, b) => a.name.localeCompare(b.name, "es-AR"));

  return (
    <>
      <div className="intro"><div><h1>Pacientes</h1><p>Mascotas con turnos en {clinic.name}.</p></div></div>
      <OperatorClinicPicker clinics={schedule.clinics} clinic={clinic} onChange={onClinicChange} />
      <div className="schedule-panel schedule-fields patient-search">
        <div>
          <label htmlFor="patient-search">Buscar por mascota o dueño</label>
          <input id="patient-search" type="search" value={query} onChange={event => setQuery(event.target.value)} />
        </div>
      </div>
      {!matches.length ? <p className="notice" role="status">{records.size && term ? "No encontramos mascotas para esa búsqueda." : "Todavía no hay mascotas con turnos en esta veterinaria."}</p> : (
        <ul className="schedule-stack schedule-list">
          {matches.map(record => (
            <li key={record.key} className="schedule-panel patient-list-entry">
              <div><h2>{record.name}</h2><p className="schedule-meta">{record.owner.patientName}</p></div>
              <button type="button" className="secondary" aria-label={`Abrir ficha de ${record.name}`} onClick={() => onOpen(record.key)}>
                Abrir ficha <ArrowRight size={16} aria-hidden="true" />
              </button>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

function PetRecord({ record, clinic, veterinarians }: { record: PatientRecord; clinic: Clinic; veterinarians: Schedule["veterinarians"] }) {
  const { pet, owner } = record;
  return (
    <>
      <div className="intro"><div><h1>{record.name}</h1><p>Ficha de la mascota · {clinic.name}</p></div></div>
      <section className="schedule-panel patient-profile" aria-label="Datos de la mascota y del dueño">
        {pet?.photo ? <PetPhoto photo={pet.photo} alt={`Foto de ${record.name}`} /> : (
          <span className="action-icon"><PawPrint size={24} aria-hidden="true" /></span>
        )}
        <div>
          <h2>Datos de la mascota</h2>
          {pet ? (
            <dl className="schedule-facts">
              <div><dt>Especie</dt><dd>{pet.species}</dd></div>
              <div><dt>Raza</dt><dd>{pet.breed}</dd></div>
              <div><dt>Edad</dt><dd>{petAgeLabel(pet)}</dd></div>
              <div><dt>Enfermedades preexistentes</dt><dd>{pet.preexistingConditions ? "Sí" : "No"}</dd></div>
            </dl>
          ) : <p className="schedule-meta">La ficha familiar ya no está disponible. Se conserva el historial de turnos.</p>}
          <h2>Datos del dueño</h2>
          <dl className="schedule-facts">
            <div><dt>Nombre</dt><dd>{owner.patientName}</dd></div>
            {owner.patientPhone && <div><dt>Teléfono</dt><dd>{owner.patientPhone}</dd></div>}
            {owner.patientEmail && <div><dt>Correo electrónico</dt><dd>{owner.patientEmail}</dd></div>}
            {!owner.patientPhone && !owner.patientEmail && <div><dt>Contacto</dt><dd>Sin datos cargados</dd></div>}
          </dl>
        </div>
      </section>
      <section className="schedule-stack patient-history" aria-labelledby="patient-history-title">
        <h2 id="patient-history-title">Turnos con esta veterinaria</h2>
        <ul className="schedule-stack schedule-list">
          {record.visits.map(({ reservation, slot }) => (
            <li key={reservation.id} className="schedule-panel patient-list-entry">
              <div>
                <strong>{dateLabel.format(slot.startsAt)} · {timeLabel.format(slot.startsAt)}</strong>
                <p className="schedule-meta">{veterinarianName(slot, veterinarians)} · {modalities[slot.modality]}</p>
              </div>
              <StatusTag status={reservationStatus(reservation)} />
            </li>
          ))}
        </ul>
      </section>
    </>
  );
}
