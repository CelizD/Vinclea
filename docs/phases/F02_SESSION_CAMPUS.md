# Fase 02 — Sesión y acceso a campus

RF-11. Candidato vinculado al issue #3. La API de desarrollo permite intercambiar un token de acceso del proveedor por una sesión local revocable. El flujo externo de autorización con PKCE y la validación con el proveedor elegido siguen pendientes de la decisión ADR 020.

| Método y ruta | Requisitos | Resultado |
|---|---|---|
| POST /api/v1/auth/session | Token Bearer, origen HTTPS configurado y usuario activo vinculado por emisor y sujeto | 204, cookie de sesión con plazo máximo de ocho horas |
| POST /api/v1/auth/session/logout | Origen HTTPS configurado y cookie de sesión si está presente | 204, revoca la sesión y elimina la cookie |
| GET /api/v1/institutions/{tenantId}/campuses/{campusId} | Sesión activa, institución activa, membresía activa, permiso campus:read y concesión sobre el campus | 200 con id, code y name, 401 sin sesión válida o 404 sin acceso al recurso |

Las rutas se habilitan con VINCLEA_AUTH_ENABLED=true. Configurar VINCLEA_BROWSER_ORIGIN con el origen HTTPS público exacto y dirigir /api/v1 al API bajo ese mismo origen. Configurar la introspección RFC 7662 con el proveedor. Usar credenciales de inicio de sesión distintas y limitadas para RUNTIME_DATABASE_URL (vinclea_runtime) y AUTH_DATABASE_URL (vinclea_auth). DATABASE_URL corresponde a las migraciones. Las pruebas de integración usan un proveedor simulado y credenciales PostgreSQL separadas.

Emitir o revocar una sesión registra un evento con actor, acción y hora en la misma sentencia que el cambio de sesión. El rol de autenticación solo puede insertar en la bitácora. Los registros no contienen tokens ni cookies.

El cierre requiere un proveedor configurado y validado, PKCE, MFA para administradores y verificación del flujo real de autenticación.
