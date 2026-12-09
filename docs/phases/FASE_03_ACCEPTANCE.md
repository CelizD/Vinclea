# FASE 03 — Evidencias de aceptación
Estado: cerrada por instrucción expresa del propietario (2026-12-09), con alcance diferido y políticas candidatas sin aprobar.
Issue #4. RF-10.01 y RF-10.02, BR-17 a BR-19.

## Evidencia verificada
- Administración de plataforma en la API, con permisos de plataforma separados de las membresías institucionales, sesión con MFA verificado, origen de navegador válido, clave de idempotencia y historial transaccional: consulta de instituciones y planes, alta con invitación y aceptación, edición de nombre, suspensión y reactivación sin borrar datos, reemisión y revocación de invitaciones, publicación de versiones de plan inmutables, asignación manual de plan a una institución y consulta de suscripciones.
- Auditoría: registro de las denegaciones 403 de actores autenticados (permiso, MFA u origen), de las acciones aplicadas y consulta paginada `GET /platform/audit-events` con permiso independiente, sin exponer claves de idempotencia, correos ni cuerpos de solicitud.
- Una sola suscripción vigente por institución (índice único parcial más validación transaccional); el estado inicial es siempre `pending_activation`.
- Verificación de derechos comerciales en servidor (`resolve_tenant_entitlement`) acotada a la institución del contexto de la sesión.
- BR-19: prueba de integración de que ningún rol de base de datos de plataforma, auditoría, alta, suscripción o autenticación tiene privilegios sobre tablas académicas (con control que demuestra que la prueba detecta fugas).
- Panel `/plataforma` (instituciones, planes, suscripciones, auditoría) sobre la API existente.
- Concurrencia e idempotencia verificadas en la suite HTTP: publicaciones simultáneas de planes sin versiones duplicadas ni huecos y una sola suscripción vigente ante solicitudes simultáneas.
- CI de `main` en verde tras la integración (PR #32 y PR #33): https://github.com/CelizD/Vinclea/actions/runs/48192599242, que incluye lint, typecheck, pruebas unitarias, build, migraciones desde cero, las suites SQL de integración, la prueba HTTP con base de datos, Playwright, Keycloak, auditoría pnpm y pytest.
- Contrato `docs/contracts/F03_PLATFORM.openapi.yaml` y `docs/phases/F03_PLATFORM_CATALOGS.md` actualizados; la matriz de trazabilidad registra el estado por requisito.

## Alcance diferido (deuda abierta, no resuelta)
- Envío de la invitación por correo y aprovisionamiento de cuentas en Keycloak: no hay proveedor de correo elegido. El panel muestra el identificador de la invitación para entregarlo por un canal autorizado.
- BR-19, acceso excepcional, temporal y auditado del soporte: no implementado. Falta aprobar quién lo autoriza, su duración máxima, su alcance y su registro. Por defecto el acceso es nulo.
- Panel: no ofrece reemisión ni revocación de invitaciones (la lista de instituciones no incluye la invitación vigente) y no hay prueba e2e contra la API real con una cuenta institucional; las pruebas e2e actuales usan una API simulada. No se probó con lector de pantalla.
- `GET /subscription` para la institución, y aplicar los límites numéricos en recursos concretos (todavía no hay recursos limitados).
- Gestión de permisos de plataforma: se aprovisionan por un administrador de base de datos; no existe endpoint de autoasignación ni de revocación.
- Retención de la auditoría y auditoría de inicio y cierre de sesión y de la aceptación de invitaciones como denegación.
- Activación, renovación, impago, gracia, suspensión por impago, cancelación, prorrateo, cambio de plan, pagos, precios e impuestos: corresponden a la fase 11 y no se modelaron.

## Políticas candidatas pendientes de aprobación expresa
- Solo las suscripciones `trial` y `active` otorgan derechos; pending_activation, past_due, grace, suspended y la ausencia de suscripción no otorgan ninguno. Mientras no exista activación (F11), una suscripción manual no otorga derechos.
- Se permite asignar plan a instituciones `INVITED` o suspendidas.
- Periodos de suscripción como fechas de calendario sin zona horaria (la zona de facturación está pendiente).
- Caducidad de invitaciones de siete días.
- La lista de estados de suscripción es la candidata de `SUBSCRIPTION_ENGINE.md`.

## Límites y condiciones
No es apto para producción. La protección de `main` sigue sin configurarse (excepción administrativa de F01, pendiente de resolver antes de producción). El cierre de F03 no equivale a aprobar las políticas candidatas ni a dar por resuelta la deuda anterior: esos puntos deben aprobarse o planificarse en sus fases. No se inicia ninguna fase posterior a partir de este cierre.

## Cierre autorizado
El propietario instruyó cerrar la fase 3 el 2026-12-09, con el CI de `main` en verde en el commit `0a10d87`. La fase queda cerrada con el alcance diferido y las políticas candidatas indicadas arriba.
