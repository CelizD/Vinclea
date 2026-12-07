"use client";

import { useSyncExternalStore } from "react";
type Theme = "light" | "dark" | "system";
function read(): Theme {
  try { const v = localStorage.getItem("vinclea-theme"); return v === "light" || v === "dark" ? v : "system"; } catch { return "system"; }
}
function apply() {
  const theme = read();
  document.documentElement.classList.toggle("dark", theme === "dark" || (theme === "system" && matchMedia("(prefers-color-scheme: dark)").matches));
}
function subscribe(callback: () => void) {
  const media = matchMedia("(prefers-color-scheme: dark)");
  const update = () => { apply(); callback(); };
  apply();
  window.addEventListener("storage", update);
  window.addEventListener("vinclea-theme", update);
  media.addEventListener("change", update);
  return () => { window.removeEventListener("storage", update); window.removeEventListener("vinclea-theme", update); media.removeEventListener("change", update); };
}
export function ThemeToggle() {
  const theme = useSyncExternalStore(subscribe, read, () => "system" as Theme);
  return <label className="flex items-center gap-2 text-sm">Tema
    <select className="min-h-11 rounded-md border bg-background px-3 text-foreground" value={theme} onChange={(e) => {
      try { localStorage.setItem("vinclea-theme", e.target.value); } catch { return; }
      window.dispatchEvent(new Event("vinclea-theme"));
    }}>
      <option value="system">Sistema</option><option value="light">Claro</option><option value="dark">Oscuro</option>
    </select>
  </label>;
}
