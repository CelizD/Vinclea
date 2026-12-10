# FASE 10 — Portales (plan)

Issue de seguimiento: #11. Alcance: RF-07.03 (portal estudiantil de solo lectura, responsive, con exposición pública configurable y minimizada) y la consulta del docente a su propio horario (matriz de acceso: docente «alcance autorizado»); BR-22, BR-14. Estado: **cerrada por instrucción expresa del propietario (2026-12-10)** con alcance diferido (ver `FASE_10_ACCEPTANCE.md`); las decisiones candidatas siguen sin aprobar y las especificaciones F00 son borradores. Depende de F08 (horario publicado).

## Hallazgo que condiciona el diseño
No existe todavía un flujo para dar de alta cuentas de alumnos o docentes: las invitaciones de F02 solo cubren al primer administrador de la institución, y `DATA_PRIVACY.md` pide **no requerir padrón nominal** y consultar por grupo cuando baste. Un portal con cuentas personales exigiría un ADR de identidad (invitaciones masivas, proveedor, recuperación, MFA) que no está aprobado. Por eso F10 **no inventa ese flujo**.

## Reglas que no se negocian
- **Solo lectura**: ninguna ruta del portal muta nada; solo GET.
- Solo se sirve la **versión publicada** (nunca borradores ni versiones reemplazadas) y solo lo que el enlace autoriza: un grupo o un docente de un campus y un periodo.
- **Minimización**: sin datos de alumnos, sin correos, sin identificadores internos; el nombre del docente y el espacio son opcionales por enlace (`showTeacher`, `showSpace`).
- El enlace es un **secreto**: 256 bits aleatorios, solo se guarda su huella SHA-256, se muestra una vez, caduca (máx. 180 días) y se puede revocar. Desconocido, caducado, revocado o de una institución inactiva responden igual (404): no hay oráculo.
- Crear y revocar enlaces exige permiso explícito y campus concedido; todo queda auditado. La lectura pública no registra a quien consulta.
- Aislamiento entre instituciones: un enlace nunca muestra datos de otro grupo, docente, periodo o institución.

## Decisiones candidatas (sin aprobar)
- **Portal por enlace secreto opt-in** en lugar de cuentas personales: un enlace por grupo (alumnos) o por docente; cuentas personales diferidas hasta el ADR de identidad.
- Permiso nuevo `portal:manage` (crear, listar y revocar enlaces), asignado a `institution-admin`; el portal público no usa permisos (lo autoriza el secreto).
- Máx. 10 enlaces vigentes por grupo o docente y 500 por institución; vigencia 1–180 días; el nombre de la institución y del campus se muestran en el portal.
- Sin horario publicado el portal responde que aún no hay horario (200, vacío), no un error.
- Sin límite de tasa en la ruta pública (se pospone a F12); la entropía del secreto evita enumerar.

## Rebanadas
| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Enlaces de portal (tabla, RLS, FK compuestas, permiso, crear/revocar/listar auditados, límites) | Implementada (candidata) |
| 2 | Lectura pública mínima del horario publicado por grupo o docente | Implementada (candidata) |
| 3 | API: administración de enlaces y ruta pública de solo lectura con cabeceras seguras | Implementada (candidata) |
| 4 | Pantalla de administración de enlaces y portal público responsive | Implementada (candidata) |
| 5 | Pruebas, contrato OpenAPI, trazabilidad y CI | Implementada (candidata) |

Cada rebanada incluye pruebas positivas y negativas, trazabilidad y paso en CI.

## Estado de la fase
Las cinco rebanadas están implementadas como **candidatas**; la fase fue cerrada formalmente (2026-12-10) sin aprobar las decisiones candidatas. Verificado: suite SQL `schedule-versions.sql` (incluye enlaces, caducidad y guardas), `institution-admin-permissions.sql` (10 permisos), prueba HTTP, pruebas unitarias, e2e simulados (`/configuracion/portal`, `/portal/<token>`), lint y typecheck.

## Riesgos y límites conocidos
- **Sin límite de tasa** en `GET /public/schedules/:token` (diferido a F12); se apoya en 256 bits de entropía.
- **El secreto viaja en la URL**: puede quedar en historiales o capturas; mitigado con `Referrer-Policy: no-referrer`, `Cache-Control: no-store`, `noindex` y revocación.
- El enlace se muestra **una sola vez**; si se pierde, se revoca y se crea otro.
- **Sin cuentas personales** de alumnos ni docentes (requiere ADR de identidad); quien tenga el enlace ve el horario publicado de ese grupo o docente.
- Las decisiones candidatas no están aprobadas.

## Fuera de F10
Cuentas personales de alumnos y docentes, invitaciones masivas, notificaciones, calendario `.ics`, acceso a historial de periodos (RF-12), límite de tasa, portal por carrera.
