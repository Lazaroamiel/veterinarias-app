import { Check } from "lucide-react";
import { dateLabel, deadlineLabel, depositLabel, modalities, timeLabel, type Reservation, type Schedule, type Slot, type SlotStatus } from "../lib/demo-appointments";

const statusLabels = { available: "Disponible", reserved: "Reservado", confirmed: "Confirmado", attended: "Atendido", expired: "Vencido", cancelled: "Cancelado" };

export function StatusTag({ status, patient = false }: { status: SlotStatus | "expired" | "cancelled"; patient?: boolean }) {
  return (
    <span className={`schedule-badge ${status}`}>
      {patient && status === "confirmed" && <Check size={14} aria-hidden="true" />}
      {patient && status === "reserved" ? "Pendiente de confirmación" : statusLabels[status]}
    </span>
  );
}

export function ScheduleLegend() {
  return (
    <div className="schedule-legend" aria-label="Estados de los horarios">
      <StatusTag status="available" />
      <StatusTag status="reserved" />
      <StatusTag status="confirmed" />
      <StatusTag status="attended" />
    </div>
  );
}

export function ScheduleFeedback({ feedback, id }: { feedback: Schedule["feedback"]; id?: string }) {
  if (!feedback) return null;
  return <p id={id} className={feedback.error ? "error" : "notice"} role={feedback.error ? "alert" : "status"}>{feedback.message}</p>;
}

export function ReservationDeadline({ reservation }: { reservation: Reservation }) {
  if (reservation.expiresAt === null) return null;
  const label = reservation.phase === "expired" ? "Venció" : "Vence";
  return <p className="schedule-meta">{label} el {deadlineLabel.format(reservation.expiresAt)}</p>;
}

export function AppointmentFacts({ slot, veterinarian, pet, deposit, clinicName, patientName }: {
  slot: Slot;
  veterinarian: string;
  pet: string;
  deposit: number;
  clinicName?: string;
  patientName?: string;
}) {
  return (
    <dl className="schedule-facts">
      {patientName && <div><dt>Cliente</dt><dd>{patientName}</dd></div>}
      <div><dt>Mascota</dt><dd>{pet}</dd></div>
      <div><dt>Modalidad</dt><dd>{modalities[slot.modality]}</dd></div>
      <div><dt>Veterinario</dt><dd>{veterinarian}</dd></div>
      {clinicName && <div><dt>Veterinaria</dt><dd>{clinicName}</dd></div>}
      <div><dt>Fecha</dt><dd>{dateLabel.format(slot.startsAt)}</dd></div>
      <div><dt>Hora</dt><dd>{timeLabel.format(slot.startsAt)}</dd></div>
      <div><dt>Seña</dt><dd>{depositLabel(deposit)}</dd></div>
    </dl>
  );
}
