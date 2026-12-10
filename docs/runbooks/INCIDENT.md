# Incidentes (candidato)

## Detección
`GET /ready` (503 si la base no responde), `GET /internal/metrics` (`vinclea_http_requests_total{status="5xx"}`, `vinclea_rate_limited_total`, histograma de latencia). Las reglas de alerta y umbrales no están definidos (pendiente). `[PROVEEDOR]`

## Primera respuesta
1. Acotar: ¿un tenant, todos, solo el portal público, solo el inicio de sesión?
2. Correlacionar con `X-Request-Id` en la bitácora de acceso (solo patrón de ruta, sin secretos).
3. Mitigar con la medida reversible más pequeña (revertir despliegue, suspender un enlace del portal con `portal:manage`, suspender una suscripción).
4. Credencial o token expuesto: rotarlo y revocar sesiones/enlaces; no pegar su valor en tickets ni registros.
5. Datos personales o de menores posiblemente expuestos: avisar de inmediato al propietario (obligaciones legales: pendiente de decisión).

## Cierre
Cronología, causa, impacto, acciones; actualizar estos runbooks y abrir issues para deuda.
