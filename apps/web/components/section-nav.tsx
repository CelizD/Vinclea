"use client";
import Link from "next/link";
import { usePathname } from "next/navigation";

/** Section links with the current page marked for assistive technology and shown with more than color (weight and underline). */
export function SectionNav({ label, sections, className }: { label: string; sections: Array<{ href: string; label: string }>; className?: string }) {
  const pathname = usePathname();
  return (
    <nav aria-label={label} className={className}>
      {sections.map((section) => {
        const current = pathname === section.href || pathname.startsWith(section.href + "/");
        return (
          <Link key={section.href} href={section.href} aria-current={current ? "page" : undefined}
            className={"rounded-md px-3 py-1.5 text-sm font-medium hover:bg-muted focus-visible:outline-2 focus-visible:outline-offset-2" + (current ? " bg-muted underline underline-offset-4" : "")}>
            {section.label}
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
