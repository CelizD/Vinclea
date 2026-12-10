# FASE 11 — Suscripciones y facturación (plan)

Issue de seguimiento: #12. Alcance: RF-10.03 (suscripción mensual, activación, renovación y cancelación) y RF-10.04 (registro de pagos, gracia, suspensión; las notificaciones quedan fuera), BR-17 y BR-18; `SUBSCRIPTION_ENGINE.md` v1.1 candidata. Estado: **cerrada por instrucción expresa del propietario (2026-12-10)** con alcance diferido (ver `FASE_11_ACCEPTANCE.md`); las decisiones candidatas siguen sin aprobar y las especificaciones F00 son borradores. Depende de F03 (planes versionados, asignación manual, `resolve_tenant_entitlement`).

## Hallazgo que condiciona el diseño
No hay proveedor de pagos, precios, impuestos, zona de facturación ni política de gracia aprobados (`SUBSCRIPTION_ENGINE.md` los lista como pendientes). Por eso F11 **no inventa** un proveedor, un webhook firmado, importes ni facturación fiscal: modela el ciclo de vida, un libro de eventos de pago neutral al proveedor y la aplicación de la suspensión, todo operado por la plataforma. Un webhook firmado queda para cuando exista el ADR del proveedor.

## Reglas que no se negocian
- Transiciones **explícitas, auditadas y válidas** (tabla de movimientos permitida en la base); un movimiento ilegal es 409 y no cambia nada.
- **El piloto cobra tras la aceptación operativa** (BR-17): `activate` exige la aceptación registrada.
- **Idempotencia por proveedor + identificador de evento**; un evento repetido no duplica pagos ni efectos; el efecto de eventos desordenados depende de la hora del proveedor, no del orden de llegada.
- Importes **enteros en unidad menor** con moneda explícita; no se almacena ni acepta ningún dato de tarjeta.
- **Impago no borra datos**: suspender o cancelar bloquea las mutaciones ordinarias del tenant (402) y conserva lectura, exportación y reproducciones idempotentes.
- Derechos verificados **en el servidor**; solo la plataforma (con MFA y permiso independiente) cambia estados; la institución solo lee lo suyo.
- Historial **append-only** (eventos y pagos no se actualizan ni borran) y sin claves de idempotencia ni datos de sesión.
- BR-19: el rol de facturación no tiene privilegios sobre tablas académicas (probado).

## Decisiones candidatas (sin aprobar)
- Acciones: `start_trial`, `accept`, `activate`, `mark_past_due`, `start_grace` (fin explícito, 1–60 días), `suspend`, `reactivate`, `cancel`, `change_plan` (inmediato, **sin prorrateo**).
- Los estados `trial`, `active`, `past_due` y `grace` otorgan derechos del plan; `pending_activation`, `suspended` y `cancelled` no (cambia la política candidata de F03, que excluía `past_due` y `grace`).
- Solo la última suscripción vigente `suspended`/`cancelled` bloquea mutaciones (vía `structure_begin` y las dos funciones F04 previas); las instituciones sin suscripción no se bloquean (piloto previo).
- Un pago `paid` extiende el periodo hasta `coversTo` (nunca lo acorta) y reactiva `past_due`/`grace`/`suspended` salvo que exista un fallo posterior; `failed` pasa `active` a `past_due` salvo que exista un pago posterior; `refunded` solo se registra.
- Evaluación de vencimientos **explícita** (`subscriptions/lapse`), sin planificador oculto: `active` con periodo vencido → `past_due`; `grace` con fin vencido → `suspended`.
- Permiso `subscription:view` para `institution-admin` (11 permisos): la institución ve plan, estado, periodo, gracia y derechos, nunca pagos.
- Fechas de calendario en la zona del servidor; la zona de facturación sigue pendiente.

## Rebanadas
| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Ciclo de vida: transiciones, aceptación operativa, gracia, cambio de plan, historial append-only | Implementada (candidata) |
| 2 | Libro de pagos neutral al proveedor, idempotente y tolerante a desorden; evaluación de vencimientos | Implementada (candidata) |
| 3 | Aplicación de la suspensión/cancelación (402 en mutaciones, lectura intacta) y derechos por estado | Implementada (candidata) |
| 4 | API de plataforma y vista de la institución (`GET institutions/:id/subscription`) | Implementada (candidata) |
| 5 | Panel de plataforma (gestionar, pagos, vencimientos, historial), pantalla de institución, pruebas, OpenAPI, trazabilidad y CI | Implementada (candidata) |

Cada rebanada incluye pruebas positivas y negativas, trazabilidad y paso en CI.

## Estado de la fase
Las cinco rebanadas están implementadas como **candidatas**; la fase fue cerrada formalmente (2026-12-10) sin aprobar las decisiones candidatas. Verificado: suite SQL `subscription-billing.sql`, `platform-catalogs.sql` (política de derechos actualizada), `institution-admin-permissions.sql` (11 permisos), prueba HTTP, pruebas unitarias, e2e simulados (panel de plataforma y `/configuracion/suscripcion`), lint y typecheck.

## Riesgos y límites conocidos
- Sin proveedor: los eventos de pago los registra manualmente un operador de plataforma; no hay webhook autenticado ni conciliación contra un proveedor.
- Sin planificador: los vencimientos se evalúan solo cuando un operador lo ejecuta.
- Las fechas usan la zona del servidor; el borde de un día puede variar hasta definir la zona de facturación.
- Los eventos de suscripción no aparecen aún en `/plataforma/auditoria`.
- Las instituciones sin suscripción conservan el comportamiento previo (no se bloquean).
- Las decisiones candidatas no están aprobadas.

## Fuera de F11
Proveedor de pagos y webhook firmado, precios, impuestos, prorrateo, reembolsos con efecto, facturación fiscal (CFDI), notificaciones, exportación de datos al terminar el servicio (RF-10.05), retención, renovación automática por planificador, zona de facturación, integración con la auditoría de plataforma (`/plataforma/auditoria` no lista todavía los movimientos de suscripción; el historial propio los conserva).
