# FASE 14 — Piloto (plan)

Issue de seguimiento: #15. Fuentes: `DEVELOPMENT_ROADMAP.md` (F14 piloto con datos autorizados, capacitación y aceptación), `MASTER_SPECIFICATION.md`, `SUBSCRIPTION_ENGINE.md`, `DATA_PRIVACY.md`. Estado: **preparación candidata; la fase no puede cerrarse sin un piloto real**.

## Hallazgo que condiciona el diseño
F14 depende de hechos externos al repositorio: institución piloto confirmada, entorno desplegado (ADR 018 de hosting), RPO/RTO, base legal y política de retención. Ninguno existe hoy. Por eso esta fase entrega únicamente lo que se puede preparar sin inventar requisitos: el paquete `docs/pilot/`. No se ejecuta ningún piloto, no se usan datos reales y no se fijan precios ni umbrales.

## Reglas
- Datos reales solo autorizados por la institución, fuera de Git/logs/tickets; ensayos con datos sintéticos.
- Horarios nunca se publican automáticamente; el cobro empieza tras la aceptación operativa (ya soportada: acción `accept`, BR-17).
- El cierre de F14 exige evidencia de un piloto real y aprobación expresa; **no puede declararse con solo documentación**.

## Rebanadas
| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Protocolo, puertas previas y reglas de datos | Borrador (candidato) |
| 2 | Lista de alta de la institución | Borrador (candidato) |
| 3 | Guía de capacitación según pantallas existentes | Borrador (candidato) |
| 4 | Plantilla de aceptación operativa y de retroalimentación | Borrador (candidato) |
| 5 | Fin del piloto y devolución de datos | Borrador; exportación completa **no implementada** |
| 6 | Ejecución del piloto real, capacitación impartida, aceptación firmada | **Bloqueada** (puertas sin cumplir) |

## Decisiones pendientes del propietario
Institución piloto; hosting/proveedor; RPO/RTO; base legal y aviso de privacidad; retención y exportación; criterios de éxito numéricos; precios y pasarela (para F15).
