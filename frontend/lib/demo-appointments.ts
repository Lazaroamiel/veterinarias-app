import { demoOperators, validEmail, validateClinic, type ClinicDetails, type DemoOperator } from "./demo-clinics";

export type Modality = "in-person" | "virtual";
export const modalities: Record<Modality, string> = { "in-person": "Presencial", virtual: "Virtual" };
export const appointmentMinutes = 30;
const minute = 60_000;

export const demoPatient = { id: "sofia", name: "Sofía Molina", email: "sofia@ejemplo.invalid" };

type ClinicSettings = { deposit: number; reviewMinutes: number; paymentMinutes: number };
export type Clinic = ClinicSettings & ClinicDetails & { id: string; operatorId: string | null; archived?: true };
export type Attendance = Modality | "both";
export type Veterinarian = { id: string; clinicId: string; name: string; attendance: Attendance; archived?: true };
const initialVeterinarians: Veterinarian[] = [
  { id: "paula", clinicId: "vetra", name: "Dra. Paula Ruiz", attendance: "both" },
  { id: "lucas", clinicId: "vetra", name: "Dr. Lucas Ferreyra", attendance: "in-person" },
  { id: "ines", clinicId: "parque", name: "Dra. Inés Silva", attendance: "both" },
];

export function acceptsModality(person: Veterinarian, modality: Modality) {
  return person.attendance === "both" || person.attendance === modality;
}

export type Slot = {
  id: string;
  clinicId: string;
  veterinarianId: string;
  startsAt: number;
  modality: Modality;
  withdrawn?: true;
};

type Phase = "needs-link" | "awaiting-payment" | "awaiting-confirmation" | "confirmed" | "attended" | "expired" | "cancelled";
type CareDetails = { internalNote: string; familyInstructions: string; followUpDate: string };
export type CompletedCare = CareDetails & { completedAt: number; veterinarian: string };
export type Reservation = {
  id: string;
  slotId: string;
  patientId: string;
  patientName: string;
  patientEmail?: string;
  patientPhone?: string;
  petId: number;
  petName: string;
  deposit: number;
  phase: Phase;
  expiresAt: number | null;
  paymentLink?: string;
  demoPaymentReported?: boolean;
  videoUrl?: string;
  care?: CompletedCare;
};

type ReservationAction = { reservationId: string; clinicId: string };
type Command =
  | { type: "create-clinic"; details: ClinicDetails }
  | { type: "assign-operator"; clinicId: string; operatorId: string | null }
  | { type: "create-operator"; name: string; email: string; clinicId: string }
  | { type: "delete-operator"; operatorId: string }
  | { type: "delete-clinic"; clinicId: string }
  | { type: "delete-veterinarian"; clinicId: string; operatorId: string; veterinarianId: string }
  | { type: "delete-slot"; clinicId: string; operatorId: string; slotId: string }
  | { type: "set-deposit"; clinicId: string; operatorId: string; deposit: number }
  | { type: "save-veterinarian"; clinicId: string; operatorId: string; veterinarianId?: string; name: string; attendance: Attendance }
  | { type: "publish"; clinicId: string; veterinarianId: string; date: string; time: string; modality: Modality }
  | { type: "configure"; clinicId: string; settings: ClinicSettings }
  | { type: "reserve"; slotId: string; petId: number; petName: string }
  | ({ type: "send-link"; link: string } & ReservationAction)
  | { type: "report-payment"; reservationId: string }
  | ({ type: "cancel-reservation"; operatorId: string } & ReservationAction)
  | ({ type: "complete-care"; operatorId: string; details: CareDetails } & ReservationAction)
  | ({ type: "verify-payment" | "confirm" | "simulate-expiry" } & ReservationAction);
export type ScheduleAction = Command & { now: number } | { type: "tick"; now: number } | { type: "clear-feedback" };
export type ScheduleDispatch = (action: ScheduleAction) => void;
type Feedback = { action: Command["type"]; message: string; error: boolean; reservationId?: string };
export type Schedule = {
  operators: DemoOperator[];
  clinics: Clinic[];
  veterinarians: Veterinarian[];
  slots: Slot[];
  reservations: Reservation[];
  now: number;
  feedback?: Feedback;
};

export type SlotStatus = "available" | "reserved" | "confirmed" | "attended";

export const dateLabel = new Intl.DateTimeFormat("es-AR", { dateStyle: "long" });
export const timeLabel = new Intl.DateTimeFormat("es-AR", { hour: "2-digit", minute: "2-digit", hourCycle: "h23" });
export const deadlineLabel = new Intl.DateTimeFormat("es-AR", { dateStyle: "short", timeStyle: "short" });
const currency = new Intl.NumberFormat("es-AR", { style: "currency", currency: "ARS", maximumFractionDigits: 2 });

export function depositLabel(amount: number) {
  return amount === 0 ? "Sin seña" : currency.format(amount);
}

export function dateKey(date: Date | number) {
  const day = typeof date === "number" ? new Date(date) : date;
  const month = String(day.getMonth() + 1).padStart(2, "0");
  return `${day.getFullYear()}-${month}-${String(day.getDate()).padStart(2, "0")}`;
}

export function veterinarianName(slot: Slot, veterinarians: Veterinarian[]) {
  return veterinarians.find(person => person.id === slot.veterinarianId)?.name ?? "Veterinario";
}

export function slotSupportsModality(slot: Slot, veterinarians: Veterinarian[]) {
  return !slot.withdrawn && veterinarians.some(person => !person.archived && person.id === slot.veterinarianId && person.clinicId === slot.clinicId && acceptsModality(person, slot.modality));
}

function makeSlot(clinicId: string, veterinarianId: string, startsAt: number, modality: Modality): Slot {
  return { id: `${veterinarianId}-${startsAt}`, clinicId, veterinarianId, startsAt, modality };
}

export function createDemoSchedule(enabled: boolean, now = Date.now()): Schedule {
  const state: Schedule = { now, operators: [], clinics: [], veterinarians: [], slots: [], reservations: [] };
  if (!enabled) return state;

  const today = new Date(now);
  const tomorrowAt = (hour: number, minutes = 0) => new Date(today.getFullYear(), today.getMonth(), today.getDate() + 1, hour, minutes).getTime();
  return {
    ...state,
    operators: [...demoOperators],
    veterinarians: initialVeterinarians,
    clinics: [
      { id: "vetra", name: "Veterinaria Vetra", address: "Av. de la Demo 120", phone: "", email: "vetra@ejemplo.invalid", operatorId: "demo", deposit: 4500, reviewMinutes: 30, paymentMinutes: 60 },
      { id: "parque", name: "Veterinaria del Parque", address: "Calle del Parque 240", phone: "", email: "parque@ejemplo.invalid", operatorId: "demo", deposit: 0, reviewMinutes: 30, paymentMinutes: 60 },
    ],
    slots: [
      makeSlot("vetra", "paula", tomorrowAt(9), "in-person"),
      makeSlot("vetra", "paula", tomorrowAt(9, 30), "virtual"),
      makeSlot("vetra", "lucas", tomorrowAt(10), "in-person"),
      makeSlot("parque", "ines", tomorrowAt(11), "in-person"),
      makeSlot("parque", "ines", tomorrowAt(11, 30), "virtual"),
    ],
  };
}

export function isPending(reservation: Reservation) {
  return reservation.phase === "needs-link" || reservation.phase === "awaiting-payment" || reservation.phase === "awaiting-confirmation";
}

export function isActiveAppointment(reservation: Reservation, slot: Slot, now: number) {
  return (isPending(reservation) && (reservation.expiresAt === null || reservation.expiresAt > now)) ||
    (reservation.phase === "confirmed" && slot.startsAt + appointmentMinutes * minute > now);
}

export function hasActiveAppointment(schedule: Schedule, matches: (reservation: Reservation, slot: Slot) => boolean, now = schedule.now) {
  return schedule.reservations.some(reservation => {
    const slot = schedule.slots.find(item => item.id === reservation.slotId);
    return slot && matches(reservation, slot) && isActiveAppointment(reservation, slot, now);
  });
}

export function activeReservations(reservations: Reservation[]) {
  return new Map(reservations.filter(reservation => isPending(reservation) || reservation.phase === "confirmed" || reservation.phase === "attended").map(reservation => [reservation.slotId, reservation]));
}

export function slotStatus(reservation?: Reservation): SlotStatus {
  if (reservation?.phase === "confirmed" || reservation?.phase === "attended") return reservation.phase;
  return reservation && isPending(reservation) ? "reserved" : "available";
}

export function reservationStatus(reservation: Reservation) {
  return reservation.phase === "cancelled" || reservation.phase === "expired" ? reservation.phase : slotStatus(reservation);
}

export function clinicAppointmentRows(schedule: Schedule, clinicId: string) {
  const slots = new Map(schedule.slots.filter(slot => slot.clinicId === clinicId).map(slot => [slot.id, slot]));
  return schedule.reservations.flatMap(reservation => {
    const slot = slots.get(reservation.slotId);
    return slot ? [{ reservation, slot }] : [];
  });
}

export function pendingLabel(reservation: Reservation) {
  if (reservation.phase === "needs-link") return "Seña por enviar";
  if (reservation.phase === "awaiting-payment") return "Esperando pago";
  return "Falta confirmar";
}

export function validHttpsLink(link: string) {
  try {
    const url = new URL(link);
    return url.protocol === "https:" && !url.username && !url.password;
  } catch {
    return false;
  }
}

function expireReservations(state: Schedule, now: number): Schedule {
  return {
    ...state, now,
    reservations: state.reservations.map(reservation =>
      isPending(reservation) && reservation.expiresAt !== null && reservation.expiresAt <= now
        ? { ...reservation, phase: "expired" }
        : reservation,
    ),
  };
}

export function scheduleReducer(previous: Schedule, action: ScheduleAction): Schedule {
  if (action.type === "clear-feedback") return previous.feedback ? { ...previous, feedback: undefined } : previous;
  const state = expireReservations(previous, action.now);
  if (action.type === "tick") return state;
  const actionType = action.type;

  function reject(message: string): Schedule {
    return {
      ...state,
      feedback: { action: actionType, message, error: true, reservationId: "reservationId" in action ? action.reservationId : undefined },
    };
  }

  function accept(update: Partial<Schedule>, message: string, reservationId?: string): Schedule {
    return { ...state, ...update, feedback: { action: actionType, message, error: false, reservationId } };
  }

  if (action.type === "create-clinic") {
    if (Object.keys(validateClinic(action.details)).length) return reject("Revisá los datos de la veterinaria.");
    const clinic: Clinic = {
      ...action.details, id: `clinic-${state.clinics.length + 1}`, operatorId: null,
      deposit: 0, reviewMinutes: 30, paymentMinutes: 60,
    };
    return accept({ clinics: [...state.clinics, clinic] }, "Veterinaria guardada.");
  }

  if (action.type === "assign-operator") {
    if (!state.clinics.some(clinic => clinic.id === action.clinicId && !clinic.archived) ||
        (action.operatorId !== null && !state.operators.some(operator => operator.id === action.operatorId && !operator.archived))) {
      return reject("Elegí una cuenta de operador disponible.");
    }
    return accept({ clinics: state.clinics.map(clinic =>
      clinic.id === action.clinicId ? { ...clinic, operatorId: action.operatorId } : clinic,
    ) }, action.operatorId ? "Operador asignado." : "Asignación quitada.");
  }

  if (action.type === "create-operator") {
    const name = action.name.trim();
    const email = action.email.trim().toLowerCase();
    if (!name || !validEmail(email)) return reject("Ingresá un nombre y un correo electrónico válidos.");
    if (state.operators.some(account => !account.archived && account.email.toLowerCase() === email)) return reject("Ya existe un operador con ese correo.");
    if (action.clinicId && !state.clinics.some(clinic => clinic.id === action.clinicId && !clinic.archived && !clinic.operatorId)) {
      return reject("Elegí una veterinaria sin operador asignado.");
    }
    const operator = { id: `operator-${state.operators.length + 1}`, name, email };
    return accept({
      operators: [...state.operators, operator],
      clinics: state.clinics.map(clinic => clinic.id === action.clinicId ? { ...clinic, operatorId: operator.id } : clinic),
    }, "Operador creado.");
  }

  if (action.type === "delete-operator") {
    const operator = state.operators.find(item => item.id === action.operatorId && !item.archived);
    if (!operator) return reject("El operador ya no está disponible.");
    const assigned = state.clinics.filter(clinic => !clinic.archived && clinic.operatorId === operator.id);
    if (assigned.length) return reject(`Quitá o cambiá su asignación en Veterinarias primero: ${assigned.map(clinic => clinic.name).join(", ")}.`);
    return accept({ operators: state.operators.map(item => item.id === operator.id ? { ...item, archived: true } : item) }, "Operador eliminado.");
  }

  if (action.type === "delete-clinic") {
    const clinic = state.clinics.find(item => item.id === action.clinicId && !item.archived);
    if (!clinic) return reject("La veterinaria ya no está disponible.");
    if (hasActiveAppointment(state, (_, slot) => slot.clinicId === clinic.id)) return reject("Cancelá o completá los turnos activos de esta veterinaria antes de eliminarla.");
    if (clinic.operatorId) return reject("Quitá la asignación del operador antes de eliminar la veterinaria.");
    return accept({
      clinics: state.clinics.map(item => item.id === clinic.id ? { ...item, archived: true } : item),
      veterinarians: state.veterinarians.map(person => person.clinicId === clinic.id ? { ...person, archived: true } : person),
      slots: state.slots.map(slot => slot.clinicId === clinic.id ? { ...slot, withdrawn: true } : slot),
    }, "Veterinaria eliminada.");
  }

  if (action.type === "set-deposit" || action.type === "save-veterinarian" || action.type === "delete-veterinarian" || action.type === "delete-slot") {
    if (!state.clinics.some(clinic => !clinic.archived && clinic.id === action.clinicId && clinic.operatorId === action.operatorId)) {
      return reject("Esta veterinaria no está asignada a tu cuenta.");
    }
    if (action.type === "delete-slot") {
      const slot = state.slots.find(item => item.id === action.slotId && item.clinicId === action.clinicId && !item.withdrawn && item.startsAt > state.now);
      if (!slot) return reject("El horario ya no está disponible.");
      if (activeReservations(state.reservations).has(slot.id)) return reject("Cancelá el turno asociado antes de eliminar el horario.");
      return accept({ slots: state.slots.map(item => item.id === slot.id ? { ...item, withdrawn: true } : item) }, "Horario eliminado.");
    }
    if (action.type === "delete-veterinarian") {
      const person = state.veterinarians.find(item => item.id === action.veterinarianId && item.clinicId === action.clinicId && !item.archived);
      if (!person) return reject("El profesional no pertenece a esta veterinaria.");
      if (hasActiveAppointment(state, (_, slot) => slot.veterinarianId === person.id)) return reject("Cancelá o completá los turnos activos de este profesional antes de eliminarlo.");
      return accept({
        veterinarians: state.veterinarians.map(item => item.id === person.id ? { ...item, archived: true } : item),
        slots: state.slots.map(slot => slot.veterinarianId === person.id ? { ...slot, withdrawn: true } : slot),
      }, "Veterinario eliminado.");
    }
    if (action.type === "set-deposit") {
      if (!Number.isSafeInteger(action.deposit) || action.deposit < 0) return reject("Ingresá un importe válido de $0 o más.");
      return accept({ clinics: state.clinics.map(clinic => clinic.id === action.clinicId ? { ...clinic, deposit: action.deposit } : clinic) }, "Seña mínima actualizada.");
    }
    const name = action.name.trim();
    if (!name || !["in-person", "virtual", "both"].includes(action.attendance)) return reject("Ingresá el nombre y la modalidad de atención.");
    const existing = state.veterinarians.find(person => !person.archived && person.id === action.veterinarianId && person.clinicId === action.clinicId);
    if (action.veterinarianId && !existing) return reject("El profesional no pertenece a esta veterinaria.");
    const person: Veterinarian = {
      id: existing?.id ?? `veterinarian-${state.veterinarians.length + 1}`,
      clinicId: action.clinicId, name, attendance: action.attendance,
    };
    return accept({
      veterinarians: existing ? state.veterinarians.map(item => item.id === person.id ? person : item) : [...state.veterinarians, person],
      slots: existing && existing.attendance !== person.attendance ? state.slots.map(slot =>
        slot.veterinarianId === person.id && slot.startsAt > state.now && !acceptsModality(person, slot.modality)
          ? { ...slot, withdrawn: true as const } : slot,
      ) : state.slots,
    }, existing ? "Veterinario actualizado." : "Veterinario agregado.");
  }

  if (action.type === "configure") {
    const { deposit, reviewMinutes, paymentMinutes } = action.settings;
    if (!state.clinics.some(clinic => clinic.id === action.clinicId) || !Number.isSafeInteger(deposit) || deposit < 0 ||
        !Number.isSafeInteger(reviewMinutes) || reviewMinutes < 1 || !Number.isSafeInteger(paymentMinutes) || paymentMinutes < 1) {
      return reject("Ingresá una seña válida y plazos de al menos un minuto.");
    }
    return accept({ clinics: state.clinics.map(clinic => clinic.id === action.clinicId ? { ...clinic, ...action.settings } : clinic) }, "Configuración de la demo guardada.");
  }

  if (action.type === "publish") {
    const startsAt = new Date(`${action.date}T${action.time}`).getTime();
    const provider = state.veterinarians.find(person => !person.archived && person.id === action.veterinarianId && person.clinicId === action.clinicId);
    const belongsToClinic = Boolean(provider);
    if (!belongsToClinic || !state.clinics.some(clinic => clinic.id === action.clinicId && !clinic.archived) || !Number.isFinite(startsAt) || startsAt <= state.now) {
      return reject("Elegí un veterinario de la clínica y una fecha y hora futuras.");
    }
    if (!provider || !acceptsModality(provider, action.modality)) return reject("El veterinario no atiende en esa modalidad.");
    const active = activeReservations(state.reservations);
    if (state.slots.some(slot => slot.veterinarianId === action.veterinarianId &&
        (!slot.withdrawn || active.has(slot.id)) && Math.abs(slot.startsAt - startsAt) < appointmentMinutes * minute)) {
      return reject(`Ese horario se superpone con otro del mismo veterinario. Cada turno dura ${appointmentMinutes} minutos.`);
    }
    const original = makeSlot(action.clinicId, action.veterinarianId, startsAt, action.modality);
    const slot = { ...original, id: `${original.id}-${state.slots.length + 1}` };
    return accept({ slots: [...state.slots, slot] }, "Horario publicado. Ya aparece en el calendario del paciente.");
  }

  if (action.type === "reserve") {
    const slot = state.slots.find(item => item.id === action.slotId);
    const clinic = state.clinics.find(item => item.id === slot?.clinicId);
    const existing = activeReservations(state.reservations).get(action.slotId);
    if (!slot || !clinic || clinic.archived || slot.startsAt <= state.now || existing || !slotSupportsModality(slot, state.veterinarians)) {
      return reject("El horario ya no está disponible. Elegí otro para enviar la solicitud.");
    }
    if (!Number.isSafeInteger(action.petId) || action.petId < 1 || !action.petName.trim()) return reject("Elegí una mascota para el turno.");
    const reservation: Reservation = {
      id: `solicitud-${state.reservations.length + 1}`,
      slotId: slot.id,
      patientId: demoPatient.id,
      patientName: demoPatient.name,
      patientEmail: demoPatient.email,
      petId: action.petId,
      petName: action.petName,
      deposit: clinic.deposit,
      phase: clinic.deposit === 0 ? "awaiting-confirmation" : "needs-link",
      expiresAt: Math.min(slot.startsAt, state.now + clinic.reviewMinutes * minute),
    };
    return accept({ reservations: [...state.reservations, reservation] }, "Solicitud enviada. El horario quedó reservado temporalmente.", reservation.id);
  }

  const reservation = state.reservations.find(item => item.id === action.reservationId);
  const slot = state.slots.find(item => item.id === reservation?.slotId);
  const clinic = state.clinics.find(item => item.id === slot?.clinicId);
  if (!reservation || !slot || !clinic || ("clinicId" in action && action.clinicId !== clinic.id)) {
    return reject("La solicitud no está disponible para esta cuenta.");
  }
  const reservationId = reservation.id;

  function updateReservation(update: Partial<Reservation>, message: string) {
    return accept({ reservations: state.reservations.map(item => item.id === reservationId ? { ...item, ...update } : item) }, message, reservationId);
  }

  if (action.type === "complete-care" || action.type === "cancel-reservation") {
    if (clinic.archived || clinic.operatorId !== action.operatorId) return reject("Esta veterinaria no está asignada a tu cuenta.");
    if (action.type === "complete-care") {
      if (reservation.phase !== "confirmed" || reservation.care) return reject("Solo podés registrar una atención para un turno confirmado.");
      const internalNote = action.details.internalNote.trim();
      const familyInstructions = action.details.familyInstructions.trim();
      const followUpDate = action.details.followUpDate.trim();
      if (!internalNote) return reject("Ingresá una nota interna para guardar la atención.");
      if (followUpDate) {
        const selected = new Date(`${followUpDate}T12:00:00`);
        if (!Number.isFinite(selected.getTime()) || dateKey(selected) !== followUpDate) return reject("Ingresá una fecha de control válida.");
      }
      return updateReservation({
        phase: "attended",
        expiresAt: null,
        care: { internalNote, familyInstructions, followUpDate, completedAt: state.now, veterinarian: veterinarianName(slot, state.veterinarians) },
      }, "Atención guardada en la ficha de la mascota.");
    }
    if (!isActiveAppointment(reservation, slot, state.now)) return reject("El turno ya no está activo.");
    return updateReservation({ phase: "cancelled", expiresAt: null }, "Turno cancelado. Quedó registrado en el historial.");
  }
  if (!isPending(reservation)) return reject("La solicitud ya no está pendiente.");

  switch (action.type) {
    case "send-link":
      if (reservation.phase !== "needs-link" || !validHttpsLink(action.link.trim())) return reject("Ingresá un link HTTPS válido para la seña.");
      return updateReservation({
        phase: "awaiting-payment", paymentLink: action.link.trim(),
        expiresAt: Math.min(slot.startsAt, state.now + clinic.paymentMinutes * minute),
      }, "Link de demostración enviado. Empezó el plazo de pago.");
    case "report-payment":
      if (reservation.patientId !== demoPatient.id || reservation.phase !== "awaiting-payment" || !reservation.paymentLink) return reject("El pago de demostración no está disponible.");
      return updateReservation({ demoPaymentReported: true }, "Pago de demostración informado. El operador debe verificarlo.");
    case "verify-payment":
      if (reservation.phase !== "awaiting-payment" || !reservation.demoPaymentReported) return reject("Todavía no se informó un pago de demostración.");
      return updateReservation({ phase: "awaiting-confirmation", expiresAt: null }, "Pago de demostración verificado. Ya podés confirmar el turno.");
    case "confirm":
      if (reservation.phase !== "awaiting-confirmation") return reject("Primero hay que verificar la seña.");
      return updateReservation({ phase: "confirmed", expiresAt: null }, "Turno confirmado. El paciente ya puede verlo en Mis turnos.");
    case "simulate-expiry":
      if (reservation.expiresAt === null) return reject("Esta solicitud ya no está sujeta a vencimiento.");
      return accept(expireReservations({
        ...state, reservations: state.reservations.map(item => item.id === reservation.id ? { ...item, expiresAt: state.now } : item),
      }, state.now), "Se simuló el vencimiento. El horario volvió a estar disponible si todavía es futuro.", reservation.id);
  }
}
