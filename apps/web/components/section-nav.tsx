"use client";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { BookOpen, Building2, CalendarRange, ClipboardCheck, Clock, CreditCard, DoorOpen, Download, GitBranch, Globe, GraduationCap, Layers, LayoutGrid, ShieldCheck, Sparkles, Upload, UserCheck, Users, type LucideIcon } from "lucide-react";

const ICONS = {
  building: Building2, book: BookOpen, calendar: CalendarRange, users: Users, "user-check": UserCheck, clock: Clock, graduation: GraduationCap,
  checklist: ClipboardCheck, door: DoorOpen, grid: LayoutGrid, sparkles: Sparkles, branch: GitBranch, upload: Upload, globe: Globe, card: CreditCard,
  download: Download, shield: ShieldCheck, layers: Layers,
} satisfies Record<string, LucideIcon>;
export type SectionIcon = keyof typeof ICONS;

/** Section links with the current page marked for assistive technology and shown with more than color (weight, a filled background and a bar). */
export function SectionNav({ label, sections, className }: { label: string; sections: Array<{ href: string; label: string; icon?: SectionIcon }>; className?: string }) {
  const pathname = usePathname();
  return (
    <nav aria-label={label} className={className}>
      {sections.map((section) => {
        const current = pathname === section.href || pathname.startsWith(section.href + "/");
        const Icon = section.icon ? ICONS[section.icon] : null;
        return (
          <Link key={section.href} href={section.href} aria-current={current ? "page" : undefined}
            className={"relative flex shrink-0 items-center gap-3 whitespace-nowrap rounded-xl px-3 py-2 text-sm transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-sidebar-primary lg:whitespace-normal " +
              (current ? "bg-sidebar-accent font-semibold text-sidebar-accent-foreground before:absolute before:inset-y-2 before:left-0 before:w-1 before:rounded-full before:bg-sidebar-primary" : "font-medium text-sidebar-foreground hover:bg-sidebar-accent/60 hover:text-sidebar-accent-foreground")}>
            {Icon && <Icon aria-hidden="true" className="size-[1.125rem] shrink-0" />}
            <span>{section.label}</span>
          </Link>
        );
      })}
    </nav>
  );
}

/** First tab stop: lets keyboard users bypass the navigation (WCAG 2.4.1). Visible only while focused. */
export function SkipLink() {
  return (
    <a href="#contenido" className="sr-only focus:not-sr-only focus:fixed focus:left-4 focus:top-4 focus:z-50 focus:rounded-md focus:bg-background focus:px-3 focus:py-2 focus:text-sm focus:font-medium focus:shadow focus-visible:outline-2 focus-visible:outline-offset-2">
      Saltar al contenido
    </a>
  );
}
