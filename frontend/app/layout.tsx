import type { Metadata } from "next";
import "./globals.css";
export const metadata: Metadata = {
  title: "Veterinarias | Portal de atención",
  description: "Portal para propietarios y clínicas veterinarias.",
};
export default function RootLayout({ children }: Readonly<{children: React.ReactNode}>) {
  return <html lang="es-AR"><body>{children}</body></html>;
}

