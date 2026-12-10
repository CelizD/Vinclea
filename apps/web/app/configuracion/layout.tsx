import Link from "next/link";
import type { ReactNode } from "react";
import { ThemeToggle } from "@/components/theme-toggle";

const sections = [
  { href: "/configuracion/campus", label: "Estructura del campus" },
  { href: "/configuracion/catalogo", label: "Catálogo académico" },
  { href: "/configuracion/planificacion", label: "Planificación académica" },
  { href: "/configuracion/grupos", label: "Grupos" },
  { href: "/configuracion/asignaciones", label: "Asignaciones" },
  { href: "/configuracion/disponibilidad", label: "Disponibilidad docente" },
  { href: "/configuracion/curriculo", label: "Currículo" },
  { href: "/configuracion/preparacion", label: "Preparación" },
  { href: "/configuracion/espacios", label: "Espacios" },
  { href: "/configuracion/uso-espacios", label: "Uso de espacios" },
  { href: "/configuracion/horarios", label: "Generación de horarios" },
  { href: "/configuracion/versiones", label: "Versiones y publicación" },
  { href: "/configuracion/importacion", label: "Importación" },
  { href: "/configuracion/portal", label: "Portal" },
  { href: "/configuracion/suscripcion", label: "Suscripción" },
  { href: "/configuracion/exportacion", label: "Exportación de datos" },
  { href: "/configuracion/auditoria", label: "Auditoría" },
];

export default function ConfigurationLayout({ children }: { children: ReactNode }) {
  return (
    <div className="mx-auto flex min-h-screen max-w-6xl flex-col gap-6 px-4 py-8 sm:px-8">
      <header className="flex flex-wrap items-center justify-between gap-4 print:hidden">
        <div>
          <p className="text-sm font-medium text-primary">VINCLEA</p>
          <h1 className="text-2xl font-semibold tracking-tight">Configuración institucional</h1>
        </div>
        <ThemeToggle />
      </header>
      <nav aria-label="Secciones de configuración" className="flex flex-wrap gap-2 border-b pb-3 print:hidden">
        {sections.map((section) => (
          <Link key={section.href} href={section.href} className="rounded-md px-3 py-1.5 text-sm font-medium hover:bg-muted focus-visible:outline-2 focus-visible:outline-offset-2">{section.label}</Link>
        ))}
      </nav>
      <main className="flex flex-col gap-6">{children}</main>
    </div>
  );
}
