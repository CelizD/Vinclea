# FASE 11 — Suscripciones y facturación: evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-10)**, con alcance diferido y decisiones candidatas sin aprobar.
Issue #12. RF-10.03, RF-10.04, BR-17, BR-18, BR-19. Plan: `FASE_11_PLAN.md`.
«Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. El CI remoto es la referencia.

## Evidencia verificada
- Ciclo de vida de la suscripción con acciones explícitas y auditadas (`transition_subscription`): iniciar prueba, aceptación operativa, activar (exige la aceptación, BR-17), marcar adeudo, gracia con fin explícito de 1 a 60 días, suspender, reactivar, cancelar y cambiar de plan inmediato sin prorrateo. Un movimiento ilegal es 409 y no cambia nada; una suscripción cancelada no admite más.
- Libro de pagos neutral al proveedor (`record_subscription_payment`): idempotente por proveedor + identificador de evento, efecto independiente del orden de llegada (decide la hora del proveedor), importes enteros en unidad menor con moneda explícita, sin datos de tarjeta.
- Evaluación explícita de vencimientos (`apply_subscription_lapse`), sin planificador oculto.
- Historial de eventos y pagos append-only, sin claves de idempotencia ni datos de sesión.
- Suspendida o cancelada: las mutaciones responden 402 (`structure_begin` y las dos funciones F04 previas), la lectura y las reproducciones idempotentes siguen y nada se borra; otra institución no se ve afectada.
- Derechos por estado (`resolve_tenant_entitlement`); la institución ve su propio plan con `subscription:view` (11 permisos para `institution-admin`), nunca pagos ni otras instituciones.
- BR-19: el rol de facturación no tiene privilegios sobre tablas académicas.
- Panel `/plataforma/suscripciones` (gestionar, pagos, vencimientos, historial) y `/configuracion/suscripcion`.

## Pruebas
`subscription-billing.sql` (en el CI), `platform-catalogs.sql` y `institution-admin-permissions.sql` actualizados, bloque F11 de `browser-session.test.mjs`, `platform-input.test.ts`, e2e simulados de ambas pantallas. PR #52 con CI en verde.

## Alcance diferido y decisiones candidatas pendientes de aprobación
- Proveedor de pagos y webhook firmado, precios, impuestos, CFDI, prorrateo, reembolsos con efecto, notificaciones, exportación al terminar el servicio (RF-10.05) y retención: diferidos; los pagos se registran a mano.
- Sin planificador: los vencimientos se evalúan solo cuando un operador lo ejecuta. Zona de facturación pendiente (fechas en la zona del servidor).
- Los movimientos de suscripción no aparecen aún en `/plataforma/auditoria`.
- Sin aprobar: acciones y tope de gracia de 60 días; que `past_due` y `grace` otorguen derechos (cambia la política candidata de F03); bloqueo solo con la última suscripción suspendida o cancelada (instituciones sin suscripción no se bloquean); efecto de `paid`/`failed`/`refunded`; permiso `subscription:view`.

## Límites y condiciones
No es apto para producción. La protección de `main` sigue sin configurarse (excepción administrativa de F01).

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 11 el 2026-12-10, con el CI de `main` en verde (ver «Evidencia de CI»). El cierre **no** aprueba las decisiones candidatas ni resuelve la deuda diferida.

## Evidencia de CI
CI de `main` en verde en `59716da` (ejecución 48454194580), tras el PR #52.
