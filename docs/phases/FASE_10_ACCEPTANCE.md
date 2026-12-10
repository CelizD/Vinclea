# FASE 10 — Portales: evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-10)**, con alcance diferido y decisiones candidatas sin aprobar.
Issue #11. RF-07.03, consulta del docente a su horario, RF-11.03 (aislamiento). Plan: `FASE_10_PLAN.md`.
«Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. El CI remoto es la referencia.

## Evidencia verificada
- Enlaces secretos de solo lectura por grupo o docente (`portal_shares`): 256 bits aleatorios, solo se guarda la huella SHA-256, se muestran una vez, vigencia 1–180 días, máx. 10 vivos por objetivo y 500 por institución, revocables; crear y revocar auditados; permiso `portal:manage` para `institution-admin`.
- Lectura pública `GET /public/schedules/:token` sin sesión: solo la versión publicada, minimizada (docente y espacio opcionales por enlace, sin datos de alumnos ni ids internos); desconocido, vencido, revocado e institución inactiva responden el mismo 404; cabeceras `no-store`, `no-referrer`, `noindex`.
- RLS FORCE y FK compuestas: un enlace nunca muestra otro grupo, docente, periodo o institución.
- Pantallas `/configuracion/portal` (administración) y `/portal/<token>` (público, responsive).

## Pruebas
`schedule-versions.sql` (enlaces, caducidad, guardas), `institution-admin-permissions.sql` (10 permisos), bloque F10 de `browser-session.test.mjs`, `structure-input.test.ts`, e2e simulados de ambas pantallas. PR #50 con CI en verde.

## Alcance diferido y decisiones candidatas pendientes de aprobación
- Portal por enlace secreto en lugar de cuentas personales de alumnos y docentes (requiere ADR de identidad, invitaciones y recuperación): sin aprobar y diferido.
- Permiso `portal:manage`, límites (10/500), vigencia máxima de 180 días y 200 vacío sin horario publicado: sin aprobar.
- Sin límite de tasa en la ruta pública (F12); el secreto viaja en la URL; el enlace no se puede recuperar.
- Notificaciones, calendario `.ics`, historial de periodos (RF-12) y portal por carrera: diferidos. Sin e2e real de los portales.

## Límites y condiciones
No es apto para producción. La protección de `main` sigue sin configurarse (excepción administrativa de F01).

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 10 el 2026-12-10, con el CI de `main` en verde (ver «Evidencia de CI»). El cierre **no** aprueba las decisiones candidatas ni resuelve la deuda diferida. No es apto para producción.

## Evidencia de CI
CI de `main` en verde en `83890cc` (ejecución 48436406682), tras el PR #50.
