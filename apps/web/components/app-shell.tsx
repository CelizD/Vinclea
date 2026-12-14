import type { ReactNode } from "react";
import { Logo } from "@/components/logo";
import { SectionNav, SkipLink, type SectionIcon } from "@/components/section-nav";
import { ThemeToggle } from "@/components/theme-toggle";

type Section = { href: string; label: string; icon?: SectionIcon };

/** Application frame shared by the institution and platform consoles: navy sidebar on desktop (a scrolling strip on a phone), page header and content. */
export function AppShell({ brandSubtitle, title, subtitle, navLabel, sections, children }: { brandSubtitle: string; title: string; subtitle: string; navLabel: string; sections: Section[]; children: ReactNode }) {
  return (
    <div className="min-h-screen lg:grid lg:grid-cols-[17rem_minmax(0,1fr)]">
      <SkipLink />
      <aside className="flex flex-col gap-4 bg-sidebar p-4 text-sidebar-foreground lg:sticky lg:top-0 lg:h-screen lg:overflow-y-auto lg:p-5 print:hidden">
        <Logo subtitle={brandSubtitle} />
        <SectionNav label={navLabel} sections={sections} className="flex gap-1 overflow-x-auto pb-1 lg:flex-col lg:overflow-visible lg:pb-0" />
        <div className="text-sidebar-foreground lg:mt-auto lg:border-t lg:border-sidebar-border lg:pt-4">
          <ThemeToggle />
        </div>
      </aside>
      <div className="flex min-w-0 flex-col gap-6 px-4 py-6 sm:px-8 sm:py-8">
        <header>
          <h1 className="text-2xl font-semibold tracking-tight sm:text-3xl">{title}</h1>
          <p className="mt-1 text-sm text-muted-foreground">{subtitle}</p>
        </header>
        <main id="contenido" tabIndex={-1} className="flex flex-col gap-6 outline-none">{children}</main>
      </div>
    </div>
  );
}
