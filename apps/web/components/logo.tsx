/** VINCLEA mark: a rounded tile with the initial, followed by the wordmark. Decorative; the name is the visible text. */
export function Logo({ subtitle, tone = "light" }: { subtitle?: string; tone?: "light" | "dark" }) {
  return (
    <div className="flex items-center gap-3">
      <span aria-hidden="true" className="flex size-10 shrink-0 items-center justify-center rounded-xl bg-[#e99a35] text-lg font-bold text-[#142b45]">V</span>
      <span className="min-w-0 leading-tight">
        <span className={"block text-lg font-semibold tracking-wide " + (tone === "light" ? "text-white" : "text-foreground")}>VINCLEA</span>
        {subtitle && <span className={"block text-xs " + (tone === "light" ? "text-[#c9d6e6]" : "text-muted-foreground")}>{subtitle}</span>}
      </span>
    </div>
  );
}
