# Protocolo del piloto (candidato)

## Puertas previas (ninguna está cumplida hoy)
1. Institución piloto confirmada por escrito por el propietario. `[PENDIENTE]`
2. Decisión de hosting/proveedor (ADR 018) y entorno desplegado según `docs/runbooks/`. `[PENDIENTE]`
3. RPO/RTO acordados. `[PENDIENTE]`
4. Base legal y aviso de privacidad aprobados para el tratamiento de datos de la institución (normativa mexicana aplicable; `DATA_PRIVACY.md` es borrador, no dictamen legal). `[PENDIENTE]`
5. Política de retención y exportación acordada (`MASTER_SPECIFICATION.md`: por definir antes de producción). `[PENDIENTE]`
6. Aprobación expresa del propietario para iniciar. `[PENDIENTE]`

## Datos
- Solo datos **autorizados por la institución** y mínimos necesarios: estructura, grupos, materias, docentes (nombre y disponibilidad), espacios. Sin datos de menores más allá de lo imprescindible para horarios, sin diagnósticos ni datos sensibles.
- Nunca en Git, tickets, capturas ni logs. Las importaciones se hacen desde la aplicación; los archivos de origen se guardan fuera del repositorio.
- Los ensayos previos usan datos **sintéticos**.

## Reglas operativas
- El piloto corre sobre el entorno de producción candidato con respaldo cifrado reciente (`RESTORE.md`) y lista de liberación cerrada.
- **No se publican horarios automáticamente**: toda publicación la confirma una persona de la institución.
- El solver informa estados honestos; un resultado sin solución completa no se presenta como completo.
- Cobro: solo tras la aceptación operativa registrada (`OPERATIONAL_ACCEPTANCE.md`). Precios y pasarela: pendientes.
- Incidencias según `docs/runbooks/INCIDENT.md`; todo se anota en `FEEDBACK_LOG.md` sin datos personales.

## Criterios de éxito (propuestos, a aprobar con la institución)
Los umbrales numéricos **no están definidos**; se acuerdan antes de iniciar. Dimensiones propuestas: horario generado y validado por la institución sin violaciones de reglas duras; tiempo de generación aceptable para la institución; incidencias críticas abiertas = 0; usuarios clave capaces de operar sin asistencia tras la capacitación.
