"use client";

import { PawPrint, Plus } from "lucide-react";
import { useEffect, useId, useRef, useState, type FormEvent } from "react";
import { RecordAction } from "./record-action";

export type Pet = {
  id: number;
  name: string;
  species: string;
  breed: string;
  age: number;
  ageUnit: "years" | "months";
  preexistingConditions: boolean;
  photo: File | null;
};

export function petAgeLabel(pet: Pet) {
  const unit = pet.ageUnit === "months" ? "mes" : "año";
  return `${pet.age} ${unit}${pet.age === 1 ? "" : unit === "mes" ? "es" : "s"}`;
}

export function PetPhoto({ photo, alt }: { photo: File; alt: string }) {
  const [url, setUrl] = useState<string>();
  const [failedUrl, setFailedUrl] = useState<string>();

  useEffect(() => {
    const objectUrl = URL.createObjectURL(photo);
    setUrl(objectUrl);
    return () => URL.revokeObjectURL(objectUrl);
  }, [photo]);

  if (!url) return null;
  if (url === failedUrl) return <span className="pet-photo-error">No se pudo previsualizar la foto.</span>;
  return <img className="pet-photo" src={url} alt={alt} onError={() => setFailedUrl(url)} />;
}

export function PetsSection({ description, enabled, pets, formOpen, onOpenForm, onCloseForm, onSave, onDelete }: {
  description: string;
  enabled: boolean;
  pets: Pet[];
  formOpen: boolean;
  onOpenForm: () => void;
  onCloseForm: () => void;
  onSave: (pet: Omit<Pet, "id">) => void;
  onDelete: (pet: Pet) => string | void;
}) {
  const [photo, setPhoto] = useState<File | null>(null);
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");
  const addButton = useRef<HTMLButtonElement>(null);
  const nameInput = useRef<HTMLInputElement>(null);
  const wasFormOpen = useRef(false);
  const formId = useId();

  useEffect(() => {
    if (formOpen) nameInput.current?.focus({ preventScroll: true });
    else if (wasFormOpen.current) addButton.current?.focus();
    wasFormOpen.current = formOpen;
  }, [formOpen]);

  function openForm() {
    setMessage("");
    setError("");
    if (formOpen) {
      nameInput.current?.focus();
      return;
    }
    setPhoto(null);
    onOpenForm();
  }

  function savePet(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const values = new FormData(event.currentTarget);
    const name = String(values.get("name")).trim();
    onSave({
      name,
      species: String(values.get("species")).trim(),
      breed: String(values.get("breed")).trim(),
      age: Number(values.get("age")),
      ageUnit: values.get("ageUnit") === "months" ? "months" : "years",
      preexistingConditions: values.get("preexistingConditions") === "yes",
      photo,
    });
    onCloseForm();
    setMessage(`Agregaste a ${name}.`);
  }

  return (
    <>
      <div className="intro pets-heading">
        <div><h1>Mis mascotas</h1><p>{description}</p></div>
        <button
          ref={addButton}
          type="button"
          className="primary short pets-add"
          aria-label="Agregar mascota"
          aria-expanded={formOpen}
          aria-controls={formOpen ? formId : undefined}
          disabled={!enabled}
          onClick={openForm}
        >
          <Plus size={24} aria-hidden="true" />
        </button>
      </div>

      {!enabled && <p className="notice">La carga de mascotas todavía no está conectada. Podés probarla en la demo.</p>}
      {message && <p className="notice" role="status">{message}</p>}
      {error && <p className="error" role="alert">{error}</p>}

      {formOpen && (
        <form id={formId} className="pet-form" aria-labelledby={`${formId}-title`} onSubmit={savePet}>
          <h2 id={`${formId}-title`}>Agregar mascota</h2>
          <div className="pet-form-grid">
            <div>
              <label htmlFor={`${formId}-name`}>Nombre</label>
              <input ref={nameInput} id={`${formId}-name`} name="name" required pattern=".*\S.*" />
            </div>
            <div>
              <label htmlFor={`${formId}-species`}>Especie</label>
              <input id={`${formId}-species`} name="species" required pattern=".*\S.*" placeholder="Ej. perro" />
            </div>
            <div>
              <label htmlFor={`${formId}-breed`}>Raza</label>
              <input id={`${formId}-breed`} name="breed" required pattern=".*\S.*" placeholder="Ej. mestiza" />
            </div>
            <div className="pet-age-fields">
              <div>
                <label htmlFor={`${formId}-age`}>Edad</label>
                <input id={`${formId}-age`} name="age" type="number" min={0} max={Number.MAX_SAFE_INTEGER} step={1} required />
              </div>
              <div>
                <label htmlFor={`${formId}-age-unit`}>Unidad de edad</label>
                <select id={`${formId}-age-unit`} name="ageUnit" defaultValue="years">
                  <option value="years">Años</option>
                  <option value="months">Meses</option>
                </select>
              </div>
            </div>
          </div>

          <fieldset className="pet-conditions">
            <legend>Enfermedades preexistentes</legend>
            <label><input type="radio" name="preexistingConditions" value="yes" required /> Sí</label>
            <label><input type="radio" name="preexistingConditions" value="no" required /> No</label>
          </fieldset>

          <label htmlFor={`${formId}-photo`}>Foto (opcional)</label>
          <input id={`${formId}-photo`} type="file" accept="image/*" onChange={event => setPhoto(event.target.files?.[0] ?? null)} />
          {photo && <PetPhoto photo={photo} alt="Vista previa de la mascota" />}

          <div className="pet-form-actions">
            <button type="submit" className="primary short">Guardar mascota</button>
            <button type="button" className="secondary" onClick={onCloseForm}>Cancelar</button>
          </div>
        </form>
      )}

      {pets.length > 0 ? (
        <ul className="pet-list">
          {pets.map(pet => (
            <li key={pet.id} className="pet-card">
              {pet.photo ? <PetPhoto photo={pet.photo} alt={`Foto de ${pet.name}`} /> : (
                <span className="action-icon"><PawPrint size={24} aria-hidden="true" /></span>
              )}
              <div>
                <h2>{pet.name}</h2>
                <p>{pet.species} · {pet.breed}</p>
                <p>{petAgeLabel(pet)}</p>
                <p>Enfermedades preexistentes: {pet.preexistingConditions ? "Sí" : "No"}</p>
              </div>
              <div className="record-actions">
                <RecordAction name={pet.name} onConfirm={() => {
                  const failure = onDelete(pet);
                  setError(failure ?? "");
                  setMessage(failure ? "" : `${pet.name} se eliminó de Mis mascotas.`);
                  if (!failure) addButton.current?.focus();
                }} />
              </div>
            </li>
          ))}
        </ul>
      ) : enabled && !formOpen && (
        <section className="empty module">
          <span className="empty-icon"><PawPrint size={36} aria-hidden="true" /></span>
          <h2>Todavía no hay mascotas cargadas</h2>
          <p>Tocá el botón + para agregar tu primera mascota.</p>
        </section>
      )}
    </>
  );
}
