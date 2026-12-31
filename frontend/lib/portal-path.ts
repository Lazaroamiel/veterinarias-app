// A preview portal lives on the same HTTPS origin at /v/<immutable-slug>.
// The path identifies the clinic; permission is still checked by the API/database.
const apiOrigin = (process.env.NEXT_PUBLIC_API_URL || "").replace(/\/$/, "");
export function portalPrefix(): string {
  if (typeof window === "undefined") return "";
  const match = window.location.pathname.match(/^\/v\/([a-z0-9]+(?:-[a-z0-9]+)*)\/?$/);
  return match && match[1].length <= 64 ? "/v/" + match[1] : "";
}
export function apiUrl(path: string): string {
  return apiOrigin + portalPrefix() + path;
}
export function portalRedirect(mode: "confirm" | "recovery"): string {
  return window.location.origin + portalPrefix() + "/?auth=" + mode;
}
