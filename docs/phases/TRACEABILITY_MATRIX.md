# Matriz de trazabilidad v1.0
Estado: plan de pruebas, no evidencia ejecutada.
| RF | BR | Fase | Prueba de aceptación |
|---|---|---|---|
| RF-01 | 01,02 | 04 | primaria/universidad, campus ajeno rechazado |
| RF-02 | 02,03 | 05 | catálogo válido, baja conserva historial |
| RF-03 | 04,05,06 | 05,07 | disponibilidad, sesión conjunta explícita, bloques |
| RF-04 | 07,08,09,10 | 06,07 | capacidad, reserva, accesibilidad, laboratorio bloqueado |
| RF-05 | 05–11 | 07 | validador independiente, inviabilidad y timeout |
| RF-06 | 12,14 | 08 | conflicto manual y revisión concurrente |
| RF-07 | 13,14 | 08,10 | publicación autorizada y borrador oculto |
| RF-08 | 15 | 09 | errores por fila, lote atómico, reintento |
| RF-09 | 16 | 09 | PDF/Excel coincide con versión |
| RF-10 | 17,18 | 03,11 | renovación idempotente, suspensión sin borrado |
| RF-11 | 01,19 | 02,12 | acceso cruzado y escalamiento rechazados |
| RF-12 | 02,03,20 | 05,08 | copia selectiva, histórico inmutable |
Cada subrequisito RF-xx.yy debe recibir caso individual y evidencia en su fase. Ningún caso se marca aprobado sin ejecución.
## Ampliación v1.1
| Regla | Requisito | Fase | Caso pendiente |
|---|---|---|---|
| BR-21 | RF-03.04 | 05,07 | currículo común sin simultaneidad; sesión conjunta explícita |
| BR-22 | RF-07.01 | 08 | rechazar publicación parcial |
| BR-23 | RF-01.04, RF-05.03 | 04,07 | excepción fechada y conflicto efectivo |
| BR-24 | RF-08.03 | 09 | lote inválido no modifica datos; revisión obsoleta rechazada |
| BR-01 | RF-01.05 | 04 | jerarquía sin ciclos y alcance autorizado |

## Avance F03 (evidencia parcial; la fase no está cerrada)
Estado a 2026-12-08. «Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. La evidencia ejecutada es el CI del PR #32 (commit 25e3188, ejecuciones 48111524394 y 48111537990, en verde). Los bloques de planes, auditoría (denegaciones y consulta), suscripciones, derechos, BR-19 y panel se fusionaron en `main` con el PR #32. La reemisión y revocación de invitaciones (rama `codex/f03-invitation-lifecycle`) se integró sobre ese `main` en un PR posterior, junto con su auditoría; hasta que ese PR se fusione, no está en `main`.

| Requisito | Estado | Evidencia | Pendiente |
|---|---|---|---|
| RF-10.01 alta, edición y estado | Implementado: alta con invitación y aceptación, edición de nombre, suspensión y reactivación, y panel web `/plataforma` (e2e con API simulada); permisos independientes, MFA, origen e idempotencia | `tests/integration/platform-catalogs.sql`, `tests/integration/browser-session.test.mjs` | Envío de correo y aprovisionamiento en Keycloak |
| RF-10.01 acciones privilegiadas auditadas | Implementado: historiales idempotentes, registro de denegaciones 403 y consulta paginada `GET /platform/audit-events` con permiso independiente | ídem | Política de retención; inicio y cierre de sesión e invitaciones no se auditan como denegación |
| RF-10.02 planes y capacidades | Implementado: lectura y publicación de versiones inmutables, asignación manual y verificación de derechos en servidor (`resolve_tenant_entitlement`, política candidata: solo `trial` y `active` otorgan derechos) | ídem, con pruebas de concurrencia e idempotencia | Aprobar la política de estados; aplicar el límite numérico en cada recurso (aún no hay recursos limitados); sin precios |
| RF-10.03 suscripción | Mínimo: solo creación en `pending_activation`, una vigente por institución | ídem | Activación, renovación, cancelación y cambio de plan (F11) |
| RF-10.04, RF-10.05 | No iniciado | — | F11 |
| BR-17 | Parcial: una suscripción vigente, estado inicial `pending_activation`, sin borrar datos | ídem | Impago, gracia y cobro (F11) |
| BR-18 | Implementado como función de servidor con política candidata | `tests/integration/platform-catalogs.sql` | Aprobación de la política; conectar los límites a recursos concretos |
| BR-19 | Parcial: acceso por defecto nulo, verificado para todos los roles de plataforma | `tests/integration/platform-catalogs.sql` | Acceso excepcional, temporal y auditado (falta aprobar quién lo autoriza, duración y alcance) |

Prueba de aceptación de F03 «el administrador institucional recibe denegación en el panel»: cubierta en la interfaz con una API simulada que responde 403 (`tests/e2e/platform.spec.ts`, cuatro secciones) y en la API real por la separación de permisos de plataforma y membresías; falta una prueba e2e de punta a punta contra la API real con una cuenta institucional. Ningún caso de esta tabla equivale a cierre de fase.
