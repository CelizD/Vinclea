# FASE 13 — Producción (plan)

Issue de seguimiento: #14. Fuentes: `DEPLOYMENT_GUIDE.md`, `INFRASTRUCTURE_ARCHITECTURE.md`. Estado: **cerrada por instrucción expresa del propietario (2026-12-10)** con alcance diferido (ver `FASE_13_ACCEPTANCE.md`). Las especificaciones F00 son borradores y las decisiones candidatas siguen sin aprobar.

## Hallazgo que condiciona el diseño
No existe ADR de hosting, proveedor, RPO ni RTO. F13 entrega por tanto artefactos y controles **independientes del proveedor** y runbooks con los pasos de proveedor marcados `[PROVEEDOR]`. No se despliega nada, no se inventan umbrales ni proveedores.

## Reglas que no se negocian
- La configuración insegura de producción impide arrancar la API; los mensajes nombran variables, jamás valores.
- Métricas sin identificadores: etiquetas solo de patrón de ruta, método y clase de estado. `/internal/metrics` no existe sin token y exige bearer comparado en tiempo constante.
- `/ready` expone solo booleanos/estados, sin cadenas de conexión ni errores.
- Respaldos de producción **cifrados** o no se escriben; restauración solo a una base temporal; nunca sobre la real sin autorización.
- Migraciones destructivas bloqueadas en CI salvo marca con motivo revisada por el propietario.
- Imágenes: no root, sin secretos, sin publicar.

## Decisiones candidatas (sin aprobar)
- Empaquetado Docker (una construcción del workspace, tres objetivos) y scheduler Python 3.11 slim.
- Formato Prometheus para métricas; histograma [5, 25, 100, 500, 2000, 10000] ms.
- `pg_dump` personalizado + cifrado por comando externo (`BACKUP_ENCRYPT_CMD`, p. ej. age/gpg).
- Línea base de migraciones (`scripts/migrations-baseline.txt`): las ya fusionadas son inmutables y no se lintean.

## Rebanadas
| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Configuración de producción validada, `/ready`, `/internal/metrics`, límite de tasa exento para sondas | Implementada (candidata) |
| 2 | Dockerfiles, `.dockerignore`, job `images` de CI | Implementada (candidata); verificada solo por CI |
| 3 | Respaldo cifrado y verificación de restauración (+ paso CI) | Implementada (candidata) |
| 4 | Lint de migraciones (+ paso CI y pruebas) | Implementada (candidata) |
| 5 | Runbooks, `.env.example`, trazabilidad | Implementada (candidata) |

## Fuera de alcance / diferido
Elección de proveedor y ADR; TLS/HSTS y WAF; Redis compartido para límites; reglas de alerta y retención de logs; entornos reales de staging/producción; ensayo real de reversión y restauración; escaneo de imágenes; RPO/RTO.

## Riesgos
- Los Dockerfiles no se pudieron construir localmente (sin daemon); su primera validación es CI.
- La imagen copia el workspace completo (incluye devDependencies): simple y reproducible, no mínima.
- Límites de tasa siguen siendo por instancia.
