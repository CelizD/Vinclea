import { Logo } from "@/components/logo";

export default function Login() {
  return (
    <main className="flex min-h-screen items-center justify-center bg-[radial-gradient(ellipse_at_top_left,#d6e6fb,transparent_55%),radial-gradient(ellipse_at_bottom_right,#cfe8fb,transparent_55%)] px-4 py-10 dark:bg-none">
      <div className="w-full max-w-md space-y-6 rounded-3xl bg-card p-8 text-center shadow-xl ring-1 ring-border sm:p-10">
        <div className="flex justify-center"><div className="rounded-2xl bg-[#142b45] px-4 py-3"><Logo /></div></div>
        <header className="space-y-2">
          <h1 className="text-3xl font-semibold tracking-tight">Iniciar sesión en VINCLEA</h1>
          <p className="text-muted-foreground">Usa la cuenta que te asignó tu institución.</p>
        </header>
        <form method="post" action="/api/v1/auth/session/start">
          <button className="w-full rounded-full bg-primary px-4 py-3.5 text-base font-semibold text-primary-foreground shadow-lg shadow-primary/25 transition hover:brightness-110 focus-visible:outline-2 focus-visible:outline-offset-2">
            Continuar con mi cuenta
          </button>
        </form>
      </div>
    </main>
  );
}
