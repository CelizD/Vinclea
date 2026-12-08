import Link from "next/link";
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert";
import { failureMessage } from "@/lib/platform-api";

/** Announces a failed request; a lost session links back to sign-in. */
export function FailureNotice({ status }: { status: number | null }) {
  if (status === null) return null;
  return (
    <Alert variant="destructive" role="alert">
      <AlertTitle>{status === 403 ? "Acceso denegado" : status === 401 ? "Inicia sesión" : "No se pudo completar"}</AlertTitle>
      <AlertDescription>
        {failureMessage(status)}{" "}
        {status === 401 && <Link className="underline" href="/login">Ir a iniciar sesión</Link>}
      </AlertDescription>
    </Alert>
  );
}

export function SuccessNotice({ children }: { children: React.ReactNode }) {
  return (
    <Alert role="status">
      <AlertDescription>{children}</AlertDescription>
    </Alert>
  );
}
