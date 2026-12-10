# Lista de liberación (candidato)

- [ ] CI en verde (lint, typecheck, pruebas, build, SQL, HTTP, e2e, Keycloak, imágenes, respaldo/restauración, lint de migraciones, escaneo de secretos).
- [ ] `pnpm audit --audit-level high` sin hallazgos.
- [ ] Migraciones nuevas revisadas: compatibles hacia atrás; marca `destructive-approved` solo con autorización del propietario.
- [ ] Respaldo cifrado reciente y restauración verificada.
- [ ] Variables de producción completas (`APP_ENV=production` valida al arrancar); `METRICS_TOKEN` y `SCHEDULER_TOKEN` ≥ 32 caracteres; roles de BD distintos.
- [ ] API solo accesible por el proxy; TLS/HSTS activo. `[PROVEEDOR]`
- [ ] Plan de reversión identificado (imagen anterior).
- [ ] Aprobación expresa del propietario para producción.
