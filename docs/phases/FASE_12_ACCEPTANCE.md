# FASE 12 — Seguridad y calidad: evidencias de aceptación
Estado: **cerrada por instrucción expresa del propietario (2026-12-10)**, con alcance diferido y decisiones candidatas sin aprobar.
Issue #13. `SECURITY_SPECIFICATION.md`, `TESTING_SPECIFICATION.md`, RF-11.04. Plan: `FASE_12_PLAN.md`.
«Implementado» significa código y pruebas automáticas en el repositorio, no aprobación del propietario. El CI remoto es la referencia.

## Evidencia verificada
- API: `X-Request-Id` (se acepta un valor bien formado, si no se genera), bitácora JSON que registra solo el patrón de ruta (nunca cookies, autorización, parámetros ni el secreto del portal) y cabeceras seguras (`nosniff`, CSP `default-src 'none'`, `Cross-Origin-Resource-Policy`).
- Límites de tasa de ventana deslizante con memoria acotada: portal público e inicio de sesión 60/min por dirección, escrituras 300/min y lecturas 1200/min por sesión; 429 con `Retry-After`; nunca se desactivan (solo se escalan para pruebas de carga); un `X-Forwarded-For` del cliente no elige su cubo.
- Web: CSP, `X-Frame-Options`, `Permissions-Policy`, `Cross-Origin-Opener-Policy`, `poweredByHeader` apagado; el portal sale con `no-referrer`, `no-store` y `noindex`.
- Barrido deny-by-default: las 111 rutas registradas, sin sesión, responden 401/403/404 salvo cuatro rutas públicas revisadas.
- Los eventos de suscripción (ciclo de vida y pagos) aparecen en `/plataforma/auditoria` sin motivos, importes ni datos del proveedor.
- CI: análisis de secretos (`scripts/scan-secrets.mjs`, no imprime el texto hallado), `pnpm audit` y línea base de carga sobre `/health` (mide, sin SLA).
- Revisión OWASP Top 10 como autoevaluación, con evidencias y brechas, en `FASE_12_PLAN.md`.

## Pruebas
`security.test.ts`, `secret-scan.test.ts`, bloque F12 de `browser-session.test.mjs` (cabeceras, bitácora, 429, barrido de rutas), `subscription-billing.sql` (auditoría), e2e de cabeceras. PR #54 con CI en verde.

## Alcance diferido y decisiones candidatas pendientes de aprobación
- Límites de tasa por instancia (almacén compartido en F13); la API no debe exponerse directamente porque con acceso directo un cliente puede falsear su dirección.
- CSP con `unsafe-inline` en `script-src` (nonce diferido); sin HSTS/TLS, WAF, agregación ni retención de logs, alertas, escaneo de imágenes, firma de artefactos, fuzzing ni pruebas de penetración externas; la revisión OWASP es autoevaluación.
- Línea base de carga solo sobre `/health`: sin SLA ni carga sobre rutas con base de datos.
- Sin aprobar: valores de los límites, `API_TRUSTED_PROXY_HOPS` por defecto 1, CSP, reglas del análisis de secretos y la exposición de eventos de suscripción en la auditoría.

## Límites y condiciones
No es apto para producción. La protección de `main` sigue sin configurarse (excepción administrativa de F01).

## Cierre autorizado
El propietario instruyó el cierre formal de la fase 12 el 2026-12-10, con el CI de `main` en verde (ver «Evidencia de CI»). El cierre **no** aprueba las decisiones candidatas ni resuelve la deuda diferida.

## Evidencia de CI
CI de `main` en verde en `44df198` (ejecución 48475533639), tras el PR #54.
