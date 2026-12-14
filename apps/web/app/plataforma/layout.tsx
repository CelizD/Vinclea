import type { ReactNode } from "react";
import { AppShell } from "@/components/app-shell";
import type { SectionIcon } from "@/components/section-nav";
import type { Metadata } from "next";

export const metadata: Metadata = { title: "Plataforma" };

const sections: Array<{ href: string; label: string; icon: SectionIcon }> = [
  { href: "/plataforma/instituciones", icon: "building", label: "Instituciones" },
  { href: "/plataforma/planes", icon: "layers", label: "Planes" },
  { href: "/plataforma/suscripciones", icon: "card", label: "Suscripciones" },
  { href: "/plataforma/auditoria", icon: "shield", label: "Auditoría" },
];

export default function PlatformLayout({ children }: { children: ReactNode }) {
  return (
    <AppShell brandSubtitle="VORANTHEUS" title="Administración de plataforma" subtitle="Instituciones, planes, suscripciones y auditoría de la plataforma."
      navLabel="Secciones de plataforma" sections={sections}>{children}</AppShell>
  );
}
