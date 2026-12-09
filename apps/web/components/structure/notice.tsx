import Link from "next/link";
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert";
import { structureFailureMessage } from "@/lib/structure-api";

export function StructureFailure({ status }: { status: number | null }) {
  if (status === null) return null;
  return (
    <Alert variant="destructive" role="alert">
      <AlertTitle>{status === 403 ? "Acceso denegado" : status === 401 ? "Inicia sesión" : "No se pudo completar"}</AlertTitle>
      <AlertDescription>
        {structureFailureMessage(status)}{" "}
        {status === 401 && <Link className="underline" href="/login">Ir a iniciar sesión</Link>}
      </AlertDescription>
    </Alert>
  );
}
