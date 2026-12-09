import Link from "next/link";
import { ThemeToggle } from "@/components/theme-toggle";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";

export default function Home() {
  return (
    <main className="mx-auto flex min-h-screen max-w-5xl flex-col gap-8 px-4 py-12 sm:px-8">
      <div className="flex justify-end"><ThemeToggle /></div>
      <header className="space-y-2">
        <p className="text-sm font-medium text-primary">VORANTHEUS</p>
        <h1 className="text-4xl font-semibold tracking-tight">VINCLEA</h1>
        <p className="text-muted-foreground">Planificación académica — entorno de desarrollo.</p>
      </header>
      <section aria-label="Fundamentos de la plataforma" className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        {["Gestión institucional", "Programación académica", "Espacios y recursos"].map((title) => (
          <Card key={title}>
            <CardHeader><CardTitle>{title}</CardTitle></CardHeader>
            <CardContent><p className="text-sm text-muted-foreground">Módulo previsto para fases posteriores.</p></CardContent>
          </Card>
        ))}
      </section>
      <p className="flex flex-wrap gap-x-6 gap-y-2 text-sm">
        <Link className="font-medium text-primary underline underline-offset-4" href="/plataforma">Administración de plataforma (VORANTHEUS)</Link>
        <Link className="font-medium text-primary underline underline-offset-4" href="/configuracion">Configuración institucional</Link>
      </p>
    </main>
  );
}
