# Respaldo y restauración (candidato; RPO/RTO sin definir)

## Respaldo
`DATABASE_URL=... BACKUP_DIR=... BACKUP_ENCRYPT_CMD="age -r <clave-publica>" scripts/backup.sh`
- Formato `pg_dump` personalizado, sin propietarios ni privilegios, más suma SHA-256.
- Con `APP_ENV=production` el script **se niega** a escribir sin `BACKUP_ENCRYPT_CMD`. Sin cifrado solo en ensayos con `BACKUP_ALLOW_UNENCRYPTED=true`.
- Las claves de cifrado no se guardan en el repositorio. Frecuencia, retención y ubicación: `[PROVEEDOR]` / decisión del propietario.

## Verificación (ensayo periódico)
1. Descifrar el respaldo a un archivo temporal protegido.
2. `SOURCE_DATABASE_URL=... ADMIN_DATABASE_URL=... scripts/restore-verify.sh <archivo.dump>`: valida la suma, restaura en una base **temporal** (nunca sobre la real) y compara migraciones, tablas con RLS, claves foráneas, funciones y conteo de filas por tabla.
3. Borrar el archivo descifrado.

## Restauración real
Solo con autorización expresa del propietario: restaurar en una base nueva, validar con el paso 2, apuntar las aplicaciones a ella y conservar la anterior hasta confirmar. Los roles de base de datos (`vinclea_auth`, `vinclea_runtime`, etc.) y sus contraseñas se crean fuera del respaldo. `[PROVEEDOR]`

CI ensaya respaldo + verificación sobre PostgreSQL 16 sin datos reales; **no** se ha ensayado sobre infraestructura real.
