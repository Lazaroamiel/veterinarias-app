import { createClient, type SupabaseClient } from "@supabase/supabase-js";

export type Role = "superadmin" | "admin" | "client";
export type Profile = { id: string; email: string; role: Role };
export const demoMode = process.env.NEXT_PUBLIC_DEMO_ONLY === "true";
const api = (process.env.NEXT_PUBLIC_API_URL || "").replace(/\/$/, "");
let clientPromise: Promise<SupabaseClient> | undefined;

export function isRole(value: unknown): value is Role {
  return value === "superadmin" || value === "admin" || value === "client";
}

export function getAuthClient(): Promise<SupabaseClient> {
  if (demoMode) return Promise.reject(new Error("La demo no utiliza cuentas reales."));
  if (!clientPromise) {
    clientPromise = (async () => {
      const response = await fetch(api + "/api/config", { cache: "no-store" });
      if (!response.ok) throw new Error("La conexión de autenticación está pendiente.");
      const config: unknown = await response.json();
      if (!config || typeof config !== "object" || !("url" in config) || !("publishableKey" in config) ||
          typeof config.url !== "string" || typeof config.publishableKey !== "string" ||
          !config.publishableKey.startsWith("sb_publishable_")) {
        throw new Error("Configuración de autenticación inválida.");
      }
      return createClient(config.url, config.publishableKey, {
        auth: { flowType: "pkce", persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
      });
    })().catch(error => { clientPromise = undefined; throw error; });
  }
  return clientPromise;
}

export async function getProfile(token: string): Promise<Profile> {
  const response = await fetch(api + "/api/me", {
    headers: { Authorization: `Bearer ${token}` },
    cache: "no-store",
  });
  if (!response.ok) throw new Error("No pudimos verificar tu acceso.");
  const result = await response.json();
  if (typeof result.id !== "string" || typeof result.email !== "string" || !isRole(result.role)) {
    throw new Error("Perfil no válido.");
  }
  return result;
}
