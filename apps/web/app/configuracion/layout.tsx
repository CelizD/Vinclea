import type { ReactNode } from "react";
import { AppShell } from "@/components/app-shell";
import type { SectionIcon } from "@/components/section-nav";
import type { Metadata } from "next";

export const metadata: Metadata = { title: "Configuración" };

const sections: Array<{ href: string; label: string; icon: SectionIcon }> = [
  { href: "/configuracion/campus", icon: "building", label: "Estructura del campus" },
  { href: "/configuracion/catalogo", icon: "book", label: "Catálogo académico" },
  { href: "/configuracion/planificacion", icon: "calendar", label: "Planificación académica" },
  { href: "/configuracion/grupos", icon: "users", label: "Grupos" },
  { href: "/configuracion/asignaciones", icon: "user-check", label: "Asignaciones" },
  { href: "/configuracion/disponibilidad", icon: "clock", label: "Disponibilidad docente" },
  { href: "/configuracion/curriculo", icon: "graduation", label: "Currículo" },
  { href: "/configuracion/preparacion", icon: "checklist", label: "Preparación" },
  { href: "/configuracion/espacios", icon: "door", label: "Espacios" },
  { href: "/configuracion/uso-espacios", icon: "grid", label: "Uso de espacios" },
  { href: "/configuracion/horarios", icon: "sparkles", label: "Generación de horarios" },
  { href: "/configuracion/versiones", icon: "branch", label: "Versiones y publicación" },
  { href: "/configuracion/importacion", icon: "upload", label: "Importación" },
  { href: "/configuracion/portal", icon: "globe", label: "Portal" },
  { href: "/configuracion/suscripcion", icon: "card", label: "Suscripción" },
  { href: "/configuracion/exportacion", icon: "download", label: "Exportación de datos" },
  { href: "/configuracion/auditoria", icon: "shield", label: "Auditoría" },
];

export default function ConfigurationLayout({ children }: { children: ReactNode }) {
  return (
    <AppShell brandSubtitle="Panel institucional" title="Configuración institucional" subtitle="Estructura, planificación académica y horarios de tu institución."
      navLabel="Secciones de configuración" sections={sections}>{children}</AppShell>
  );
}
