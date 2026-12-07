# Fase 02 — Sesión y acceso a campus

RF-11. Candidato vinculado al issue #3. La API autentica mediante un proveedor OIDC y emite una sesión local revocable. La selección y validación del proveedor se registran en la decisión ADR 020.

| Método y ruta | Requisitos | Resultado |
|---|---|---|
| POST /api/v1/auth/session/start | Origen HTTPS configurado | 303 al proveedor y cookie de transacción |
| GET /api/v1/auth/session/callback | Transacción vigente, código válido y usuario activo vinculado por emisor y sujeto | 303 al inicio y cookie de sesión con plazo máximo de ocho horas |
| POST /api/v1/auth/session/logout | Origen HTTPS configurado y cookie de sesión si está presente | 204, revoca la sesión y elimina la cookie |
| GET /api/v1/institutions/{tenantId}/campuses/{campusId} | Sesión activa, institución activa, membresía activa, permiso campus:read y concesión sobre el campus | 200 con id, code y name, 401 sin sesión válida o 404 sin acceso al recurso |

Las rutas se habilitan con VINCLEA_AUTH_ENABLED=true. Configurar VINCLEA_BROWSER_ORIGIN con el origen HTTPS público exacto y dirigir /api/v1 al API bajo ese mismo origen. Configurar la introspección RFC 7662 con el proveedor. Usar credenciales de inicio de sesión distintas y limitadas para RUNTIME_DATABASE_URL (vinclea_runtime) y AUTH_DATABASE_URL (vinclea_auth). DATABASE_URL corresponde a las migraciones. Las pruebas de integración usan un proveedor simulado y credenciales PostgreSQL separadas.

Emitir o revocar una sesión registra un evento con actor, acción y hora en la misma sentencia que el cambio de sesión. El rol de autenticación solo puede insertar en la bitácora. Los registros no contienen tokens ni cookies.

El cierre requiere un proveedor configurado y validado, MFA para administradores y verificación del flujo real de autenticación.

## Inicio de sesión del navegador

La pantalla /login envía POST /api/v1/auth/session/start desde el origen de la aplicación. El API consulta descubrimiento OIDC y redirige al proveedor con PKCE S256, state y nonce. El proveedor devuelve el navegador a GET /api/v1/auth/session/callback. Configurar esa URI exacta como redirect registrado, y usar un cliente confidencial con OIDC_BROWSER_CLIENT_ID y OIDC_BROWSER_CLIENT_SECRET. Configurar la audiencia del token para que coincida con OIDC_AUDIENCE y enlazar la cuenta local por emisor y sujeto.

La transacción tiene cinco minutos de vigencia y se consume en PostgreSQL al verificar el estado antes de canjear el código. La cookie de transacción se elimina al completar el flujo. Para mantenimiento, eliminar mediante tareas operativas las filas vencidas de oidc_transactions.

El proveedor simulado cubre callback, verificador PKCE, estado, nonce y un solo uso. La prueba con el proveedor elegido y su MFA sigue siendo una condición de cierre.

## Prueba candidata con Keycloak

CI inicia un realm desechable con Keycloak, una cuenta ficticia y certificados locales. Chromium completa la redirección, introduce las credenciales de prueba y comprueba tanto el acceso al campus como la revocación al cerrar sesión. Este escenario cubre la interoperabilidad OIDC con Keycloak para la Fase 02. La selección del proveedor y la comprobación de MFA privilegiado se registran por separado.
