# Fase 02 — Sesión y acceso a campus

RF-11. Candidato vinculado al issue #3. La API autentica mediante un proveedor OIDC y emite una sesión local revocable. La selección y validación del proveedor se registran en la decisión ADR 020.

| Método y ruta | Requisitos | Resultado |
|---|---|---|
| POST /api/v1/auth/session/start | Origen HTTPS configurado | 303 al proveedor y cookie de transacción |
| GET /api/v1/auth/session/callback | Transacción vigente, código válido, identidad activa y MFA acreditado para cuentas privilegiadas | 303 al inicio y cookie de sesión con plazo máximo de ocho horas, o 401 si falla la autenticación |
| POST /api/v1/auth/session/logout | Origen HTTPS configurado y cookie de sesión si está presente | 204, revoca la sesión y elimina la cookie |
| GET /api/v1/institutions/{tenantId}/campuses/{campusId} | Sesión activa con nivel suficiente, institución activa, membresía activa, permiso campus:read y concesión sobre el campus | 200 con id, code y name, 401 sin sesión válida o 404 sin acceso al recurso |

Las rutas se habilitan con VINCLEA_AUTH_ENABLED=true. Configurar VINCLEA_BROWSER_ORIGIN con el origen HTTPS público exacto y dirigir /api/v1 al API bajo ese mismo origen. Configurar la introspección RFC 7662 con el proveedor. Usar credenciales de inicio de sesión distintas y limitadas para RUNTIME_DATABASE_URL (vinclea_runtime) y AUTH_DATABASE_URL (vinclea_auth). DATABASE_URL corresponde a las migraciones. Las pruebas de integración usan un proveedor simulado y credenciales PostgreSQL separadas.

Emitir o revocar una sesión registra un evento con actor, acción y hora en la misma sentencia que el cambio de sesión. El rol de autenticación solo puede insertar en la bitácora. Los registros no contienen tokens ni cookies.

El cierre requiere un proveedor configurado y validado, MFA para administradores y verificación del flujo real de autenticación.

## Inicio de sesión del navegador

La pantalla /login envía POST /api/v1/auth/session/start desde el origen de la aplicación. El API consulta descubrimiento OIDC y redirige al proveedor con PKCE S256, state y nonce. El proveedor devuelve el navegador a GET /api/v1/auth/session/callback. Configurar esa URI exacta como redirect registrado, y usar un cliente confidencial con OIDC_BROWSER_CLIENT_ID y OIDC_BROWSER_CLIENT_SECRET. Configurar la audiencia del token para que coincida con OIDC_AUDIENCE y enlazar la cuenta local por emisor y sujeto.

La transacción tiene cinco minutos de vigencia y se consume en PostgreSQL al verificar el estado antes de canjear el código. La cookie de transacción se elimina al completar el flujo. Para mantenimiento, eliminar mediante tareas operativas las filas vencidas de oidc_transactions.

## F02.01 — MFA privilegiado con Keycloak

- En PostgreSQL, marcar con `roles.requires_mfa` los roles privilegiados de cada institución, incluidos los roles personalizados. El rol con clave `admin` exige MFA automáticamente. Usar `users.requires_mfa` para cuentas privilegiadas de plataforma, incluso sin membresía institucional. Cualquier rol privilegiado asignado mediante una membresía activa en una institución activa exige MFA en toda la sesión.
- En Keycloak, asignar el rol de realm `vinclea-privileged` a las mismas cuentas como parte del alta o cambio de privilegios. Configurar un cliente confidencial con flujo estándar y PKCE S256, y deshabilitar Direct Access Grants. Usar un flujo Browser con formulario de usuario y contraseña obligatorio, seguido de un subflujo condicional por ese rol con `OTP Form` obligatorio. Habilitar la acción `Configure OTP` y configurar la política OTP en modo TOTP. Si se reutiliza un realm, sustituir las credenciales HOTP heredadas de cuentas privilegiadas por credenciales TOTP antes de habilitar el cliente. El realm de prueba muestra la configuración completa con datos ficticios. [Configuración del realm de CI](../../tests/integration/keycloak/realm.json)
- En las ejecuciones de contraseña y TOTP, configurar las referencias `pwd` y `otp`, respectivamente, y un plazo que cubra el flujo OIDC. El realm de CI usa 300 segundos, que coinciden con la transacción OIDC. Agregar el mapper **Authentication Method Reference (AMR)** al ID token del cliente. La API pide autenticación interactiva en cada inicio de sesión. Si el primer acceso inscribe un autenticador, completar la inscripción en Keycloak y volver a iniciar sesión desde `/login` para validar un código en el formulario OTP.
- El API valida la firma y los claims OIDC del ID token y coteja su sujeto con el del token de acceso introspectado. Solo reconoce el nivel contraseña + TOTP si `amr` contiene ambas referencias. PostgreSQL guarda el nivel junto al digest de sesión y vuelve a comprobar las asignaciones locales en cada solicitud protegida. Si la cuenta pasa a ser privilegiada, una sesión de un solo factor deja de servir mientras tenga ese privilegio. Las sesiones emitidas antes de la migración se consideran de un solo factor. El MFA conserva los requisitos de membresía, permiso y concesión de campus.
- Keycloak administra los secretos TOTP. El API conserva el indicador de nivel y los eventos de emisión y revocación. Aplicar la migración con el rol de migraciones. El rol runtime conserva sus políticas RLS y el rol de autenticación solo obtiene un resultado booleano de la función que comprueba si una cuenta exige MFA.

## Verificación y criterios pendientes

CI ejecuta las migraciones y las pruebas PostgreSQL con dos instituciones. La integración API simula OIDC para comprobar firma, state, nonce, PKCE, consumo único, nivel insuficiente y cambios de privilegios. La prueba del navegador con Keycloak cubre inicio ordinario, inscripción TOTP, rechazo de código incorrecto, inicio privilegiado y revocación. Ambas integraciones verifican que una sesión con MFA tampoco habilita otro campus ni otra institución.

El realm de CI es desechable. Para cerrar la fase quedan pendientes la selección formal y verificación operativa del proveedor, la política de recuperación y revocación en el proveedor según ADR 020, y la aprobación del propietario.

## F02.02 — Operación y recuperación con Keycloak (candidata)

La herramienta `scripts/keycloak-operations.mjs` se ejecuta en una estación operativa autorizada, no como endpoint público ni con las credenciales runtime. Usa la API administrativa oficial de Keycloak y el cliente de autenticación PostgreSQL ya existente; no añade roles ni permisos. El emisor HTTPS debe corresponder al realm configurado y la identidad local debe coincidir por emisor y subject UUID. No usar correo como identificador de administración.

1. **Preflight de solo lectura:** configurar OIDC_ISSUER y ejecutar `node scripts/keycloak-operations.mjs check`. Verifica TLS normal, emisor exacto, endpoints del mismo realm, code + S256, RS256 y presencia de una llave RSA de firma. El indicador backchannelAdvertised expresa capacidad anunciada, no una integración activa. No deshabilitar validación TLS.
2. **Revocación coordinada:** construir @vinclea/database, cargar AUTH_DATABASE_URL y KEYCLOAK_OPERATOR_TOKEN temporal desde el gestor de secretos y ejecutar `node scripts/keycloak-operations.mjs revoke <subject-uuid> --apply`. El operador debe tener autorización específica para el usuario en el realm; no usar un administrador global. Invoca logout en Keycloak y revoca sesiones locales de esa identidad con auditoría en la misma sentencia. Si uno de los sistemas falla, informa resultado parcial y sale con código distinto de cero; repetir tras verificar conectividad. La bitácora existente identifica la cuenta afectada, no sustituye el registro operativo del operador y ticket. No registra tokens ni correos.
3. **Recuperación de contraseña:** validar la identidad y autorización fuera de banda antes de operar. Configurar SMTP y política de recuperación en Keycloak; ejecutar `node scripts/keycloak-operations.mjs recover <subject-uuid> --apply`. Primero exige revocación coordinada confirmada; luego verifica estado activo local, cuenta habilitada y correo verificado en el proveedor. Solicita exclusivamente UPDATE_PASSWORD con enlace de acción de 15 minutos. El proveedor administra la contraseña y el enlace; la herramienta no recibe contraseñas, no quita MFA ni envía correos a destinos indicados por el operador. En caso de compromiso, contener primero la cuenta según el procedimiento de incidentes; no confiar en la revocación puntual para impedir futuras autenticaciones. Después del cambio, repetir revocación y comprobar inicio con la contraseña nueva y TOTP para privilegiados.
4. **Pérdida de MFA:** escalar a revisión de identidad y aprobación de dos operadores antes de cualquier recuperación del factor. No implementar bypass ni retirar el MFA automáticamente. Registrar el ticket sin datos sensibles. El flujo de reenrolamiento y rescate de factor requiere validación y política aprobada antes de producción.

### Validación operativa pendiente

- En entorno desechable con buzón SMTP de prueba, comprobar recepción del enlace, uso único, expiración, rechazo de contraseña anterior y nuevo inicio con MFA.
- Verificar que una sesión existente de VINCLEA obtiene 401 tras la revocación coordinada, sin afectar otra identidad, y que la bitácora registra la revocación.
- Comprobar preflight con TLS de confianza y metadatos reales; validar conectividad, rotación de llaves, configuración SMTP, respaldo y recuperación del proveedor.
- La revocación iniciada directamente en la consola de Keycloak todavía no se propaga automáticamente: falta back-channel logout validado y correlación de sesiones. No considerar la fase cerrada ni afirmar que la recuperación real por correo fue probada sin evidencias.

Pruebas aisladas: `node --test tests/integration/keycloak/operations.test.mjs` (respuestas simuladas, sin envío de correos ni operaciones reales). Referencias: [Admin REST API](https://www.keycloak.org/docs-api/latest/rest-api/index.html), [Guía de administración](https://www.keycloak.org/docs/latest/server_admin/), [OIDC Back-Channel Logout](https://openid.net/specs/openid-connect-backchannel-1_0.html).
