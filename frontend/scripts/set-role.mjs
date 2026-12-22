// Run from a trusted machine only. Never include a secret in the frontend or GitHub.
import { createClient } from "@supabase/supabase-js";
const [, , id, role] = process.argv;
const url = process.env.SUPABASE_URL;
const secret = process.env.SUPABASE_ADMIN_KEY;
if (!url?.startsWith("https://") || !secret || !/^[\da-f-]{36}$/i.test(id ?? "") ||
    !["client", "admin", "superadmin"].includes(role)) {
  console.error("Set SUPABASE_URL and SUPABASE_ADMIN_KEY privately; pass <user UUID> <client|admin|superadmin>.");
  process.exit(1);
}
const client = createClient(url, secret, {
  auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
});
const { data, error } = await client.auth.admin.getUserById(id);
if (error || !data.user) { console.error("No se encontró la cuenta."); process.exit(1); }
const { data: updated, error: updateError } = await client.auth.admin.updateUserById(id, {
  app_metadata: { ...data.user.app_metadata, role }
});
if (updateError || updated.user?.app_metadata?.role !== role) {
  console.error("No se pudo actualizar el rol."); process.exit(1);
}
console.log("Rol actualizado. Cerrá sesión e ingresá nuevamente.");
