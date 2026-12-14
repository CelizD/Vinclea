# Despliegue sobre Supabase y Vercel (candidato, sin ejecutar)

Instrucción del propietario: preparar VINCLEA para **Supabase** (PostgreSQL) y **Vercel** (web). Es una **decisión candidata de hosting**, no un ADR aprobado. **No se creó ningún proyecto ni se tocó ninguna cuenta**; nada de esto se ha probado en Supabase ni en Vercel. No apto para producción.

## Topología propuesta
| Pieza | Dónde | Estado |
|---|---|---|
| Web (Next.js 15) | Vercel, Root Directory `apps/web` | Configurada (`apps/web/vercel.json`), sin desplegar |
| Base de datos | Supabase (PostgreSQL gestionado) | Verificación preparada (`scripts/supabase-check.sql`), sin probar en Supabase |
| API (NestJS) | **Sin host elegido** | Pendiente: proceso de larga duración con límites de tasa y sesiones; no se adaptó a funciones serverless |
| Scheduler (Python/FastAPI) y worker | **Sin host elegido** | Pendiente |
| Redis (límites de tasa compartidos) | **Sin host elegido** | Pendiente; sin él cada instancia de la API limita por su cuenta |
| Proveedor de identidad (OIDC) | **Sin proveedor elegido** (ADR 020) | Pendiente |

Sin API ni proveedor de identidad la web no puede iniciar sesión: este documento prepara dos de las piezas, no un despliegue completo.

## Vercel (web)
1. Importar el repositorio; **Root Directory** `apps/web`; activar «Include source files outside of the Root Directory» (el lockfile y el espacio de trabajo están en la raíz).
2. `apps/web/vercel.json` fija el framework y `pnpm install --frozen-lockfile`.
3. Variables del proyecto (solo nombres; valores en el gestor de Vercel, nunca en Git):
   - `API_URL`: origen HTTPS de la API **sin ruta**. Next.js lo fija **al construir** (reescritura de `/api/v1/*`); cambiarlo exige reconstruir.
   - `APP_URL`: origen público del web.
4. El web fija sus cabeceras y una CSP con nonce por petición (`middleware.ts`); no añadir caché ni transformaciones de HTML en la red de entrega.
5. `API_TRUSTED_PROXY_HOPS` de la API debe reflejar los saltos reales entre el cliente y la API (Vercel y cualquier otro proxy). **Sin verificar**: medirlo en un entorno real antes de confiar en los límites de tasa por IP.

## Supabase (base de datos)
Preparar con **datos sintéticos**; nunca datos reales de una escuela.
1. **Desactivar la Data API (PostgREST)** del proyecto y no usar Supabase Auth ni Realtime: VINCLEA accede por conexión PostgreSQL directa con sus roles propios. Supabase concede por defecto privilegios a `anon`, `authenticated` y `service_role` sobre objetos nuevos en `public`; hay que revocarlos (ver paso 4).
2. Conexiones: tres cadenas distintas y con roles distintos: migraciones (`DATABASE_URL`, rol propietario), `RUNTIME_DATABASE_URL` (`vinclea_runtime`) y `AUTH_DATABASE_URL` (`vinclea_auth`). La API se niega a arrancar si las dos últimas usan el mismo rol.
3. Migrar con el rol de migraciones: `pnpm --filter @vinclea/database migrate`. Usar la conexión **directa** (o la de sesión) para migrar, no el pooler en modo transacción.
4. Verificar: `psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f scripts/supabase-check.sql`; todas las filas deben decir `ok = t`. Si `anon`/`authenticated` conservan privilegios, revocarlos (`REVOKE ALL ON ALL TABLES/FUNCTIONS IN SCHEMA public FROM anon, authenticated, service_role`, y `ALTER DEFAULT PRIVILEGES … REVOKE …` para los objetos futuros) y repetir.
5. El script solo lee catálogos; no imprime datos de tablas.

## Riesgos de compatibilidad (sin verificar en Supabase)
- **Roles y propiedad de funciones**: las migraciones crean roles `vinclea_*` (`NOLOGIN`, sin superusuario ni `BYPASSRLS`) y funciones `SECURITY DEFINER` cuyo propietario es uno de esos roles (`ALTER … OWNER TO`). En Supabase el rol administrador no es superusuario: puede que no pueda cambiar la propiedad a roles que no sean sus miembros. Es la incompatibilidad más probable y se resuelve (o no) solo ejecutando las migraciones en un proyecto de prueba.
- **Roles con inicio de sesión**: `vinclea_runtime` y `vinclea_auth` deben poder iniciar sesión con contraseña propia; cómo se crean esas credenciales en Supabase (sin guardarlas en Git) no está probado.
- **Extensión** `btree_gist`: Supabase la ofrece; se verifica con el script.
- **Pooler (Supavisor)**: el contexto por institución usa `set_config(…, true)` dentro de una transacción, que es compatible con el modo transacción. Prisma con pooler puede requerir `pgbouncer=true` en la cadena de conexión (sin probar).
- **Respaldo y restauración**: `scripts/backup.sh` y `scripts/restore-verify.sh` asumen acceso por `pg_dump`; los respaldos gestionados de Supabase y su RPO/RTO dependen del plan contratado (sin precios ni límites asumidos aquí).
- **Región**, residencia de datos y base legal de datos de menores: decisiones del propietario pendientes (F14/F15).

## Qué se verificó y qué no
| Elemento | Resultado |
|---|---|
| `scripts/supabase-check.sql` en PostgreSQL local con las 52 migraciones | Las 5 comprobaciones dan `ok`. Con un rol `anon` simulado con privilegios, falla donde debe; una tabla nueva con `tenant_id` sin RLS también falla |
| `apps/web/vercel.json` | Solo JSON; sin desplegar ni validar contra Vercel |
| Migraciones, roles y funciones en Supabase real | **Sin ejecutar** |
| Despliegue en Vercel, `API_URL`, saltos de proxy | **Sin ejecutar** |

## Decisiones del propietario
Host de la API, del scheduler y de Redis; proveedor de identidad; región y plan de Supabase y Vercel; autorización para crear proyectos reales y manejar sus credenciales.
