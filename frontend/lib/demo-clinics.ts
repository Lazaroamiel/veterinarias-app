export const demoOperators = [
  { id: "demo", name: "Operador de la demo", email: "operador@ejemplo.invalid" },
  { id: "demo-operator-test", name: "Operador de prueba", email: "operador.prueba@ejemplo.invalid" },
] as const;

export type DemoOperatorId = (typeof demoOperators)[number]["id"];
export type DemoOperator = { id: string; name: string; email: string; archived?: true };
export type ClinicDetails = { name: string; address: string; phone: string; email: string };

export function validEmail(email: string) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email);
}

export function validateClinic(clinic: ClinicDetails) {
  const errors: Partial<Record<keyof ClinicDetails, string>> = {};
  if (!clinic.name) errors.name = "Ingresá el nombre de la veterinaria.";
  if (!clinic.address) errors.address = "Ingresá la dirección.";
  if (!clinic.phone && !clinic.email) errors.phone = "Ingresá un teléfono o un correo electrónico.";
  if (clinic.phone && (!/^[\d\s()+.-]+$/.test(clinic.phone) || !/\d/.test(clinic.phone))) {
    errors.phone = "Ingresá un teléfono válido.";
  }
  if (clinic.email && !validEmail(clinic.email)) errors.email = "Ingresá un correo electrónico válido.";
  return errors;
}
