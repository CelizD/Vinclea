# FASE 02 — Multiinstitución, autenticación y seguridad: evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-14)**, con alcance diferido y decisiones candidatas sin aprobar.
Issue #3. RF-11 (y RF-01 en lo de alcance por institución y campus). Plan: `FASE_02_PLAN.md`. Detalle técnico: `F02_SESSION_CAMPUS.md`. Decisión: `docs/decisions/ADR_020_AUTHENTICATION.md` (sigue «proposed»).
«Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. El CI remoto es la referencia.

Esta fase se integró junto con F03 en adelante y su cierre no se había documentado (el README lo decía). Este documento regulariza ese cierre: **no** estaba cerrada formalmente antes de esta fecha.

## Criterios del plan y evidencia
| Criterio de `FASE_02_PLAN.md` | Evidencia | Estado |
|---|---|---|
| Migraciones reproducibles | Migraciones desde cero en CI (`scripts/check-migrations.mjs`, base de datos nueva en cada ejecución) | Cumplido (candidato) |
| Cero acceso cruzado entre instituciones | `tests/integration/tenant-isolation.sql` y las suites SQL por módulo con dos instituciones; claves foráneas compuestas; RLS `FORCE`; rol runtime sin `BYPASSRLS` | Cumplido (candidato) |
| Rechazo de sesión inválida, membresía suspendida y permisos insuficientes | `campus-structure-operations.sql` (sesión revocada y membresía suspendida pierden acceso), `institution-admin-permissions.sql`, bloques de `browser-session.test.mjs` (401 sin sesión, 404 sin acceso al recurso, niveles MFA insuficientes) | Cumplido (candidato) |
| Auditoría sin secretos | La emisión y revocación de sesión se registra en la misma sentencia, el rol de autenticación solo inserta en la bitácora, sin tokens ni cookies; `scripts/scan-secrets.mjs` en CI | Cumplido (candidato) |
| Decisión de proveedor, sesiones revocables, recuperación y MFA privilegiado | Sesión local opaca (solo digest), validez máxima de 8 h, revocación; MFA TOTP exigido por rol/cuenta (F02.01); herramienta de recuperación y revocación coordinada (F02.02) | **Parcial**: ver alcance diferido |
| Guards deny-by-default, tenant por membresía, alcance campus | Autorización en servidor (`authorize_tenant_actor`), selección de institución validada, concesión por campus; pruebas negativas en las suites SQL y HTTP | Cumplido (candidato) |
| Integración web y E2E | `/login`, flujo OIDC con PKCE S256, `state` y `nonce`; Playwright con API simulada y `tests/integration/keycloak/browser.test.mjs` (inicio ordinario, inscripción TOTP, código incorrecto, inicio privilegiado, revocación) contra un Keycloak desechable | Cumplido (candidato), con proveedor de prueba |
| CI aprobado | CI de `main` en verde en `e6fac5e` (ejecución 49120937481): validate, infrastructure (incluye suites SQL y pruebas con Keycloak desechable), images y python | Cumplido |

## Alcance diferido (deuda abierta, no resuelta)
- **Selección formal y verificación operativa del proveedor**: ADR 020 sigue «proposed». Keycloak es el candidato probado solo en un realm desechable de CI con datos ficticios; no hay proveedor real configurado.
- **Recuperación de contraseña y revocación en el proveedor**: la herramienta `scripts/keycloak-operations.mjs` se probó con respuestas simuladas. No se probó el envío real de correo (SMTP), el uso único ni la expiración del enlace.
- **Revocación iniciada desde la consola de Keycloak**: no se propaga a VINCLEA hasta que la sesión caduca; falta back-channel logout validado y correlación de sesiones.
- **Pérdida de MFA**: sin flujo aprobado (se exige revisión de identidad y dos operadores); no hay bypass.
- **Rotación de llaves del proveedor, respaldo y recuperación del proveedor**: sin verificar.
- **Protección de `main`**: sigue sin configurarse (excepción administrativa de F01); resolver antes de producción.
- Pruebas de recuperación y revocación en un entorno desechable con buzón SMTP de prueba: pendientes.

## Decisiones candidatas pendientes de aprobación expresa
- Proveedor de identidad (Keycloak u otro) y su hosting; política de recuperación y de revocación.
- Vigencia máxima de sesión de 8 h y nivel MFA «contraseña + TOTP» para roles privilegiados.
- Qué roles se consideran privilegiados (`roles.requires_mfa`).

## Límites y condiciones
No es apto para producción. El cierre de F02 **no** aprueba el ADR 020 ni resuelve la deuda anterior: esos puntos deben aprobarse o planificarse. No se afirma que la recuperación real por correo, la rotación de llaves ni la operación con un proveedor real hayan sido probadas.

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 2 el 2026-12-14, con el CI de `main` en verde en `e6fac5e` (ejecución 49120937481).
