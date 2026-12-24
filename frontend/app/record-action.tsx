"use client";

import { useState } from "react";

export function RecordAction({ name, onConfirm, action = "Eliminar" }: {
  name: string;
  onConfirm: () => void;
  action?: "Eliminar" | "Cancelar turno";
}) {
  const [confirming, setConfirming] = useState(false);
  if (!confirming) return <button type="button" className="secondary record-danger" aria-label={`${action}: ${name}`} onClick={() => setConfirming(true)}>{action}</button>;
  return (
    <div className="record-confirmation" role="group" aria-label="Confirmación">
      <p>¿Querés {action === "Eliminar" ? "eliminar" : "cancelar el turno de"} «{name}»?</p>
      <div className="record-buttons">
        <button type="button" className="secondary record-danger" onClick={() => { setConfirming(false); onConfirm(); }}>Confirmar</button>
        <button type="button" className="secondary" onClick={() => setConfirming(false)}>Volver</button>
      </div>
    </div>
  );
}
