# RF-10.05 — Exportación de datos de la institución (plan, candidato)

Origen: deuda diferida de F11, F14 y F15 (`FUNCTIONAL_REQUIREMENTS.md`: «Exportación de datos al terminar servicio (propuesta). Aceptación: entrega autorizada y aislada; retención y facturación fiscal pendientes de política»). No es una fase del plan maestro: es una pieza de software independiente de que exista una escuela piloto. Todo es candidato hasta aprobación expresa del propietario.

## Alcance mínimo implementado
- Permiso nuevo `institution:export`, asignado por defecto a `institution-admin` (el MFA se aplica por la regla común de autorización).
- Función `export_institution_data` (SECURITY DEFINER, solo ejecutable por `vinclea_auth`): un único documento JSON `vinclea.institution-export` versión 1 con **estructura** (campus, edificios, plantas, turnos, bloques, excepciones, unidades, espacios, equipamiento, ventanas, reservas), **académico** (niveles, programas, grados, periodos, materias, docentes, grupos, currículo, reglas y necesidades de espacio, asignaciones, sesiones conjuntas, disponibilidad docente) y **horarios** (versiones, asignaciones, publicaciones).
- `POST /api/v1/institutions/:tenantId/export` (Idempotency-Key, origen verificado, `Content-Disposition: attachment`).
- Pantalla `/configuracion/exportacion` y entrada en la auditoría (`institution.export`, solo conteos).
- `canExport` en el alcance del usuario.

## Reglas
- **Aislado**: solo filas del tenant del llamante (RLS + parámetro verificado en servidor); jamás identificadores de tenant en el documento.
- **No bloqueado por suscripción suspendida o cancelada** (ese es su propósito): por eso no pasa por `structure_begin`.
- **Excluido a propósito**: identidades y correos, sesiones, invitaciones, resúmenes de enlaces del portal, suscripción y pagos, lotes de importación, instantáneas y trabajos del solver (derivados) y la bitácora de auditoría.
- Cada exportación se audita; la auditoría no contiene los datos exportados. Repetir la misma clave de idempotencia relee los datos sin duplicar la auditoría.
- El documento contiene nombres de docentes (datos personales): la pantalla lo advierte.

## Pruebas
`tests/integration/institution-export.sql` (positivas y negativas: tenant ajeno, sin permiso, sin MFA, externo, sesión desconocida, entrada inválida, suscripción cancelada, exclusiones, auditoría, replay, runtime sin acceso), bloque RF-10.05 de `browser-session.test.mjs` (HTTP), dos pruebas e2e simuladas.

## Decisiones candidatas pendientes
Formato (JSON único; CSV/ZIP no implementados), conjunto exacto de datos, si debe incluir auditoría o instantáneas, límite de frecuencia/tamaño, cifrado del archivo, política de retención y de entrega tras la baja, exportación asistida por la plataforma cuando el tenant esté inactivo (hoy `authorize_tenant_actor` exige tenant `ACTIVE`).

## Límites conocidos
Documento único en memoria (adecuado para una escuela; sin paginación ni transmisión); sin importación inversa; sin firma ni cifrado del archivo.
