# FASE 12 — Seguridad y calidad (plan)

Issue de seguimiento: #13. Alcance: `SECURITY_SPECIFICATION.md` (límites de tasa por actor/IP, CSP y cabeceras, auditoría con `request_id` sin secretos, pruebas de autorización, CI de secretos) y `TESTING_SPECIFICATION.md` (autorización negativa, rendimiento medido sin SLA); RF-11.04; deuda de F04, F10 y F11. Estado: **cerrada por instrucción expresa del propietario (2026-12-10)** con alcance diferido (ver `FASE_12_ACCEPTANCE.md`); las decisiones candidatas siguen sin aprobar y las especificaciones F00 son borradores. F12 es previa al piloto (`DEVELOPMENT_ROADMAP.md`).

## Hallazgo que condiciona el diseño
La topología de despliegue (proxy, TLS, almacén compartido, observabilidad) es de F13. F12 entrega controles que funcionan **por instancia** y sin dependencias nuevas, y documenta lo que solo el despliegue puede cerrar (HSTS/TLS, Redis compartido, WAF, retención de logs).

## Reglas que no se negocian
- **Denegar por defecto**: toda ruta registrada sin sesión responde 401/403/404; solo las rutas públicas revisadas responden distinto. Una ruta nueva sin autorización rompe la prueba.
- Los **logs no contienen secretos**: ni cuerpos, ni cookies, ni cabeceras de autorización, ni parámetros de ruta ni query (se registra el patrón de ruta, p. ej. `/api/v1/public/schedules/:token`).
- Los límites **nunca se desactivan**: solo se escalan (`API_RATE_LIMIT_SCALE`) para pruebas de carga; la memoria del limitador está acotada.
- Una cabecera `X-Forwarded-For` del cliente no elige su cubo: solo cuenta la entrada añadida por el salto de proxy de confianza.
- No se exponen datos de menores ni secretos en el portal público (cabeceras `no-referrer`, `no-store`, `noindex`).
- El análisis de secretos nunca imprime el texto encontrado.

## Decisiones candidatas (sin aprobar)
- Límites por ventana deslizante de 60 s: portal público 60 por dirección, inicio de sesión 60 por dirección, escrituras autenticadas 300 y lecturas 1200 por sesión; respuesta 429 con `Retry-After`. Por instancia; un almacén compartido queda para F13.
- `API_TRUSTED_PROXY_HOPS` (por defecto 1: el reenvío de Next.js). **La API no debe quedar expuesta directamente**: con acceso directo un cliente puede falsear su dirección (F13).
- CSP del web: `script-src 'self' 'unsafe-inline'` (necesario para el arranque de Next.js; un nonce queda diferido), `frame-ancestors 'none'`, `object-src 'none'`, `connect-src 'self'`; CSP `default-src 'none'` en la API.
- Eventos de suscripción (ciclo de vida y pagos) en `/plataforma/auditoria`, sin motivos, importes ni datos del proveedor.
- Análisis de secretos por reglas de alta confianza (sin herramienta externa) y línea base de carga informativa (`tests/performance/load-baseline.mjs`: mide, no impone SLA).

## Rebanadas
| # | Rebanada | Estado |
|---|----------|--------|
| 1 | Identificador de solicitud, bitácora de acceso sin secretos y cabeceras seguras en la API | Implementada (candidata) |
| 2 | Límites de tasa por dirección y por sesión (429, `Retry-After`, memoria acotada) | Implementada (candidata) |
| 3 | Cabeceras y CSP del web; portal sin `Referer` | Implementada (candidata) |
| 4 | Pruebas de autorización: barrido deny-by-default de todas las rutas | Implementada (candidata) |
| 5 | Auditoría de suscripciones, análisis de secretos en CI, línea base de carga, revisión OWASP, OpenAPI y trazabilidad | Implementada (candidata) |

Cada rebanada incluye pruebas positivas y negativas, trazabilidad y paso en CI.

## Estado de la fase
Las cinco rebanadas están implementadas como **candidatas**; la fase fue cerrada formalmente (2026-12-10) sin aprobar las decisiones candidatas. Verificado: `tests/unit/security.test.ts` y `secret-scan.test.ts`, el bloque F12 de `browser-session.test.mjs` (cabeceras, bitácora, 429, barrido de 111 rutas), `subscription-billing.sql` (auditoría), e2e de cabeceras, lint, typecheck, análisis de secretos y línea base de carga.

## Riesgos y límites conocidos
- Los límites son **por instancia**: con varias réplicas el total efectivo se multiplica; un almacén compartido es de F13.
- Con la API accesible directamente, un cliente puede falsear `X-Forwarded-For`; la API debe quedar detrás del proxy web.
- `'unsafe-inline'` en `script-src` reduce el valor de la CSP frente a XSS hasta adoptar nonce.
- La bitácora va a la salida estándar; su retención y agregación son de F13.
- La línea base de carga solo mide `/health` en CI: no hay SLA ni carga sobre rutas con base de datos.
- Las decisiones candidatas no están aprobadas.

## Revisión OWASP Top 10 (2021) — evidencia y brechas
| Riesgo | Evidencia | Brecha / pendiente |
|--------|-----------|--------------------|
| A01 Control de acceso roto | autorización y RLS en PostgreSQL; FK compuestas; barrido deny-by-default; pruebas cruzadas entre instituciones (F02–F11) | revisión externa pendiente |
| A02 Fallos criptográficos | secretos de portal de 256 bits con huella SHA-256; sesiones por huella; sin tarjetas | TLS, HSTS y cifrado en reposo dependen de F13 |
| A03 Inyección | consultas parametrizadas, entradas validadas, fórmulas CSV/XLSX neutralizadas | sin fuzzing automatizado |
| A04 Diseño inseguro | reglas duras en el servidor, idempotencia, estados honestos | modelado de amenazas formal pendiente |
| A05 Configuración incorrecta | CSP, X-Frame-Options, Permissions-Policy, `poweredByHeader` apagado, CORS sin habilitar | `unsafe-inline` en scripts; HSTS pendiente (F13) |
| A06 Componentes vulnerables | `pnpm audit --audit-level high` en CI | sin escaneo de imágenes |
| A07 Fallos de identificación | MFA para roles privilegiados, sesiones revocables, OIDC con PKCE | límite 60/min por dirección en inicio de sesión; sin bloqueo por cuenta |
| A08 Integridad de software y datos | lockfile congelado, historiales append-only | sin firma de artefactos |
| A09 Registro y monitoreo | `X-Request-Id`, bitácora JSON sin secretos, auditoría de plataforma y de estructura | sin agregación ni alertas (F13) |
| A10 SSRF | la API solo llama al proveedor OIDC y al motor de horarios configurados por entorno | sin lista de salida a nivel de red |

## Fuera de F12
Redis/almacén compartido de límites, TLS/HSTS, WAF, agregación de logs, alertas, pruebas de penetración externas, fuzzing, escaneo de imágenes, firma de artefactos, SLA de rendimiento, copia y restauración (F13).
