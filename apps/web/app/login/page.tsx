export default function Login() {
  return (
    <main className="mx-auto flex min-h-screen w-full max-w-md flex-col justify-center gap-6 px-6">
      <header className="space-y-2">
        <h1 className="text-3xl font-semibold tracking-tight">Iniciar sesión en VINCLEA</h1>
        <p className="text-muted-foreground">Usa la cuenta que te asignó tu institución.</p>
      </header>
      <form method="post" action="/api/v1/auth/session/start">
        <button className="w-full rounded-md bg-primary px-4 py-3 font-medium text-primary-foreground focus-visible:outline-2 focus-visible:outline-offset-2">
          Continuar con mi cuenta
        </button>
      </form>
    </main>
  );
}
