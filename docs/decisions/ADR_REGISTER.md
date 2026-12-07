# Registro ADR — candidato FASE 00
Todas las decisiones siguientes están propuestas, pendientes de aprobación.
| ADR | Decisión | Motivo / alternativa |
|---|---|---|
| 001 | Monorepo pnpm, TS estricto | contratos compartidos; alternativa repos separados |
| 002 | Next.js React Tailwind shadcn | UI consistente |
| 003 | NestJS API modular | separar dominio de UI; alternativa API Next |
| 004 | PostgreSQL Prisma + SQL explícito | integridad, RLS y exclusiones no delegadas al ORM |
| 005 | tenant_id, FK compuestas, RLS | aislamiento compartido; alternativa DB por tenant |
| 006 | Python OR-Tools CP-SAT | restricciones combinatorias; benchmark obligatorio |
| 007 | FastAPI interno, Redis/BullMQ | ejecución aislada y asíncrona; evaluar costo |
| 008 | REST/OpenAPI | contratos verificables |
| 009 | Docker Linux, GitHub Actions | reproducibilidad |
| 010 | S3 privado | archivos aislados |
| 011 | Vitest/Pytest/Playwright | pruebas por capa |
| 012 | Bloques configurables y excepciones fechadas | evitar supuestos universitarios |
| 013 | Docente preasignado; sesión conjunta explícita | no confundir tronco común con simultaneidad |
| 014 | No publicar parciales por defecto | evitar horarios incompletos |
| 015 | Importación atómica por lote | integridad |
| 016 | Suscripción mensual, suspensión sin borrado | continuidad y propiedad de datos |
| 017 | Autenticación madura, proveedor pendiente F02 | evitar implementación casera |
| 018 | Hosting, pagos, retención y SLA diferidos con gates | no comprometer costos ni garantías sin datos |
| 019 | main estable, PR y CI; ramas cortas | menor complejidad para desarrollador único |
Revisión obligatoria antes de implementación de cada decisión. Aprobación expresa del propietario registrada con fecha y alcance.
## Registro de avance — 2026-12-06
El propietario autorizó continuar con la preparación del cierre candidato. ADR 001–019 constituyen la base técnica candidata; la ratificación formal del conjunto y las decisiones diferidas se registrarán al cierre. No implica aprobación de proveedores, precios ni SLA.

## Ratificación del propietario
2026-12-06: propietario autorizó las 19 decisiones como base, con proveedores, precios y políticas diferidos según sus gates. Issues sustituyen milestones inicialmente; protección main diferida temporalmente a F01.
