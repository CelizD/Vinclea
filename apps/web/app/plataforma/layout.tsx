import Link from "next/link";
import type { ReactNode } from "react";
import { ThemeToggle } from "@/components/theme-toggle";

const sections = [
  { href: "/plataforma/instituciones", label: "Instituciones" },
  { href: "/plataforma/planes", label: "Planes" },
  { href: "/plataforma/suscripciones", label: "Suscripciones" },
  { href: "/plataforma/auditoria", label: "Auditoría" },
];

export default function PlatformLayout({ children }: { children: ReactNode }) {
  return (
    <div className="mx-auto flex min-h-screen max-w-6xl flex-col gap-6 px-4 py-8 sm:px-8">
      <header className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <p className="text-sm font-medium text-primary">VORANTHEUS</p>
          <h1 className="text-2xl font-semibold tracking-tight">Administración de plataforma</h1>
        </div>
        <ThemeToggle />
      </header>
      <nav aria-label="Secciones de plataforma" className="flex flex-wrap gap-2 border-b pb-3">
        {sections.map((section) => (
          <Link key={section.href} href={section.href} className="rounded-md px-3 py-1.5 text-sm font-medium hover:bg-muted focus-visible:outline-2 focus-visible:outline-offset-2">
            {section.label}
          </Link>
        ))}
      </nav>
      <main className="flex flex-col gap-6">{children}</main>
    </div>
  );
}
