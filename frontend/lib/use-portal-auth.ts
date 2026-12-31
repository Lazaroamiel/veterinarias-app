"use client";

import { useEffect, useState } from "react";
import { portalRedirect } from "./portal-path";
import type { SupabaseClient } from "@supabase/supabase-js";
import { demoMode, getAuthClient, getProfile, isRole, type Profile, type Role } from "./session";
import { demoOperators, type DemoOperator, type DemoOperatorId } from "./demo-clinics";

export type FormMode = "login" | "signup" | "forgot" | "reset";

function demoProfile(role: Role, operatorId: string | null): Profile {
  const operator = role === "admin" ? demoOperators.find(account => account.id === operatorId) ?? demoOperators[0] : undefined;
  return { id: operator?.id ?? "demo", role, email: operator?.email ?? "demo@ejemplo.invalid" };
}

export function usePortalAuth() {
  const [client, setClient] = useState<SupabaseClient | null>(null);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [token, setToken] = useState<string | null>(null);
  const [ready, setReady] = useState(false);
  const [verifying, setVerifying] = useState(false);
  const [busy, setBusy] = useState(false);
  const [mode, setMode] = useState<FormMode>("login");
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let active = true;
    let unsubscribe: (() => void) | undefined;
    async function initialize() {
      try {
        if (demoMode) {
          const role = sessionStorage.getItem("vet-demo-role");
          if (isRole(role) && active) setProfile(demoProfile(role, sessionStorage.getItem("vet-demo-operator")));
          return;
        }
        const isRecovery = new URLSearchParams(window.location.search).get("auth") === "recovery";
        const authClient = await getAuthClient();
        if (!active) return;
        setClient(authClient);
        // The listener updates React state only; Supabase calls happen outside its callback.
        const { data: { subscription } } = authClient.auth.onAuthStateChange((event, session) => {
          if (!active) return;
          const recovery = event === "PASSWORD_RECOVERY";
          if (recovery) setMode("reset");
          if (!session) {
            setProfile(null);
            setToken(null);
          } else {
            setToken(session.access_token);
          }
        });
        unsubscribe = () => subscription.unsubscribe();
        const { data: { session }, error: sessionError } = await authClient.auth.getSession();
        if (!active) return;
        if (sessionError) throw sessionError;
        if (isRecovery) {
          if (session) setMode("reset");
          else {
            setMode("forgot");
            setError("El enlace no es válido o venció. Pedí uno nuevo desde este dispositivo.");
          }
        }
        if (session) setToken(session.access_token);
      } catch {
        if (active) setError("No pudimos conectar con el servicio de acceso. Intentá nuevamente.");
      } finally {
        if (active) setReady(true);
      }
    }
    void initialize();
    return () => { active = false; unsubscribe?.(); };
  }, [attempt]);

  useEffect(() => {
    if (demoMode || !token || mode === "reset") {
      if (!demoMode) setProfile(null);
      setVerifying(false);
      return;
    }
    let active = true;
    setProfile(null);
    setVerifying(true);
    setError("");
    getProfile(token).then(result => {
      if (active) setProfile(result);
    }).catch(() => {
      if (active) setError("No pudimos verificar tu sesión. Intentá nuevamente o cerrá sesión.");
    }).finally(() => {
      if (active) setVerifying(false);
    });
    return () => { active = false; };
  }, [token, mode, attempt]);

  function chooseDemo(role: Role, operator?: DemoOperator | DemoOperatorId | null) {
    if (!demoMode) return;
    sessionStorage.setItem("vet-demo-role", role);
    const selected = role === "admin" && typeof operator === "object"
      ? { id: operator?.id ?? "unassigned", role, email: operator?.email ?? "demo@ejemplo.invalid" }
      : demoProfile(role, typeof operator === "string" ? operator : null);
    if (role === "admin") sessionStorage.setItem("vet-demo-operator", selected.id);
    else sessionStorage.removeItem("vet-demo-operator");
    setProfile(selected);
  }

  function changeMode(next: FormMode) {
    setMode(next);
    setError("");
    setNotice("");
  }

  function retry() {
    setReady(false);
    setError("");
    setAttempt(n => n + 1);
  }

  async function submit(email: string, password: string) {
    if (!client || busy || demoMode) return;
    setBusy(true);
    setError("");
    setNotice("");
    try {
      if (mode === "login") {
        const { data, error: signError } = await client.auth.signInWithPassword({ email, password });
        if (signError || !data.session) throw new Error("Usuario o contraseña incorrectos.");
        setToken(data.session.access_token);
      } else if (mode === "signup") {
        const { data, error: signupError } = await client.auth.signUp({
          email,
          password,
          options: { emailRedirectTo: portalRedirect("confirm") },
        });
        if (signupError) throw new Error("No pudimos crear la cuenta. Revisá los datos e intentá nuevamente.");
        setMode("login");
        if (data.session) setToken(data.session.access_token);
        else setNotice("Si el correo es válido, recibirás un enlace para confirmar tu cuenta.");
      } else if (mode === "forgot") {
        const { error: recoveryError } = await client.auth.resetPasswordForEmail(email, { redirectTo: portalRedirect("recovery") });
        if (recoveryError) throw new Error("No pudimos procesar la solicitud. Intentá nuevamente más tarde.");
        setNotice("Si existe una cuenta para ese correo, recibirás un enlace para recuperar el acceso.");
      } else {
        const { error: updateError } = await client.auth.updateUser({ password });
        if (updateError) throw new Error("No pudimos actualizar la contraseña. Pedí un nuevo enlace si venció.");
        await client.auth.signOut({ scope: "local" });
        setToken(null);
        setProfile(null);
        window.history.replaceState({}, "", window.location.pathname);
        setMode("login");
        setNotice("Contraseña actualizada. Ingresá con la nueva contraseña.");
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : "Ocurrió un error. Intentá nuevamente.");
    } finally { setBusy(false); }
  }

  async function logout() {
    if (busy) return;
    setBusy(true);
    try {
      if (client && !demoMode) {
        const { error: logoutError } = await client.auth.signOut({ scope: "local" });
        if (logoutError) throw logoutError;
      }
      sessionStorage.removeItem("vet-demo-role");
      sessionStorage.removeItem("vet-demo-operator");
      setToken(null);
      setProfile(null);
      setMode("login");
      setError("");
      setNotice("");
      if (!demoMode) window.history.replaceState({}, "", window.location.pathname);
    } catch { setError("No pudimos cerrar la sesión. Intentá nuevamente."); }
    finally { setBusy(false); }
  }

  return { profile, accessToken: token, ready, verifying, busy, mode, error, notice, configured: !!client,
    sessionPending: !!token && !profile && mode !== "reset", chooseDemo, changeMode, retry, submit, logout };
}
