import type { ReactNode } from "react";
import { SectionNav, SkipLink } from "@/components/section-nav";
import { ThemeToggle } from "@/components/theme-toggle";
import type { Metadata } from "next";

export const metadata: Metadata = { title: "Plataforma" };

const sections = [
  { href: "/plataforma/instituciones", label: "Instituciones" },
  { href: "/plataforma/planes", label: "Planes" },
  { href: "/plataforma/suscripciones", label: "Suscripciones" },
  { href: "/plataforma/auditoria", label: "Auditoría" },
];

export default function PlatformLayout({ children }: { children: ReactNode }) {
  return (
    <div className="mx-auto flex min-h-screen max-w-6xl flex-col gap-6 px-4 py-8 sm:px-8">
      <SkipLink />
      <header className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <p className="text-sm font-medium text-primary">VORANTHEUS</p>
          <h1 className="text-2xl font-semibold tracking-tight">Administración de plataforma</h1>
        </div>
        <ThemeToggle />
      </header>
      <SectionNav label="Secciones de plataforma" sections={sections} className="flex flex-wrap gap-2 border-b pb-3" />
      <main id="contenido" tabIndex={-1} className="flex flex-col gap-6 outline-none">{children}</main>
    </div>
  );
}
