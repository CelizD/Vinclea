# Modelo de soporte (candidato)

Horarios de atención, canales, tiempos de respuesta y SLA: `[PENDIENTE]` (decisión del propietario).

## Severidades propuestas
| Nivel | Ejemplo | Acción |
|---|---|---|
| Crítica | caída general, fuga entre tenants, secreto expuesto | `INCIDENT.md`; aviso inmediato al propietario |
| Alta | una institución sin poder generar/publicar | mitigar o revertir; seguimiento diario |
| Media | función degradada con alternativa | issue priorizado |
| Baja | consulta o mejora | issue |

## Reglas de acceso del personal de soporte
- El soporte de plataforma **no tiene acceso a datos académicos** (BR-19); las intervenciones usan los roles de plataforma con MFA y quedan auditadas.
- Datos de clientes nunca en tickets, chats ni capturas; se pide el `X-Request-Id` en lugar de datos.
- Acciones sobre una suscripción (suspender, cancelar, aceptar) solo con el rol de gestión de suscripciones y auditoría.
- Credencial expuesta: rotar y revocar; nunca reenviar el valor.

## Base de conocimiento
Reutilizar `docs/pilot/TRAINING_GUIDE.md` y `docs/runbooks/`. Preguntas frecuentes: se redactan con las incidencias reales del piloto (aún no existen).
