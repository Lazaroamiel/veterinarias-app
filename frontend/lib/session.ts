import { createClient } from "@supabase/supabase-js";
export type Role = "admin" | "client";
export type Profile = { email: string; role: Role };
const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
const api = process.env.NEXT_PUBLIC_API_URL;
export const auth = url && key && api ? createClient(url, key) : null;
export async function getProfile(token: string): Promise<Profile> {
  if (!api) throw new Error("Backend no configurado.");
  const res = await fetch(api.replace(/\/$/, "") + "/api/me", {
    headers: { Authorization: `Bearer ${token}` }, cache: "no-store",
  });
  if (!res.ok) throw new Error("No pudimos verificar tu acceso.");
  const result = await res.json();
  if (result.role !== "admin" && result.role !== "client") throw new Error("Rol no válido.");
  return result;
}
