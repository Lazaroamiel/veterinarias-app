import { apiUrl } from "./portal-path";
export type ClinicSummary = {
  id: string; portalSlug?: string; name: string; address: string; phone: string | null; email: string | null;
  isActive: boolean; createdAt: string; displayName: string; logoUrl: string | null;
  ownerCount: number; pendingOwnerCount: number; staffCount: number; clientCount: number;
  activeDomainCount: number; pendingDomainCount: number;
  depositAmount: number; reviewMinutes: number; paymentMinutes: number;
};
export type BrandSettings = { displayName: string | null; logoUrl: string | null; faviconUrl: string | null; primaryColor: string | null; secondaryColor: string | null };
export type ClinicDetail = ClinicSummary & {
  branding: BrandSettings;
  owners: {userId: string; email: string; fullName: string | null; isActive: boolean}[];
  ownerInvitations: {id: string; email: string; status: string; expiresAt: string; createdAt: string}[];
  domains: {hostname: string; status: string; verifiedAt: string | null; createdAt: string}[];
  events: {action: string; actorId: string; reason: string | null; createdAt: string}[];
};
export type ClinicDirectory = { items: ClinicSummary[]; total: number; limit: number; offset: number };

export class PlatformRequestError extends Error {
  constructor(message:string, public readonly status:number) { super(message); this.name="PlatformRequestError"; }
}

export async function platformRequest<T>(token: string, path: string, method = "GET", body?: unknown, signal?: AbortSignal): Promise<T> {
  if (!token) throw new Error("Iniciá sesión para continuar.");
  const res = await fetch(apiUrl(path), { method, signal, cache: "no-store",
    headers: { Authorization: "Bearer " + token, ...(body === undefined ? {} : { "Content-Type": "application/json" }) },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
  if (!res.ok) {
    const problem = await res.json().catch(() => null);
    const validation = problem?.errors && Object.values(problem.errors).flat().filter((v): v is string => typeof v === "string").join(" ");
    throw new PlatformRequestError(validation || ({
      400:"Revisá los datos ingresados.", 401:"Tu sesión venció. Volvé a iniciar sesión.",
      403:"No tenés permiso o tu correo todavía no está confirmado.", 404:"No encontramos el recurso solicitado.",
      409:"La operación entra en conflicto con el estado actual. Actualizá e intentá nuevamente.",
      503:"El servicio de datos no está disponible. Intentá nuevamente."
    } as Record<number,string>)[res.status] || "No pudimos completar la operación.", res.status);
  }
  return (res.status === 204 ? undefined : await res.json()) as T;
}

export function directoryPath(status: string, q = "", limit = 10, offset = 0) {
  return "/api/platform/clinics?" + new URLSearchParams({status, q, limit:String(limit), offset:String(offset)}).toString();
}
