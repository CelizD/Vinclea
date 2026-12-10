# Reversión (candidato)

1. **Aplicación**: volver a desplegar la imagen anterior (API, web, worker). Es seguro solo si las migraciones fueron compatibles hacia atrás (expandir → migrar → contraer en versiones separadas).
2. **Migraciones**: Prisma no revierte. Una migración defectuosa se corrige con una migración nueva hacia adelante. `scripts/check-migrations.mjs` bloquea en CI `DROP TABLE/COLUMN`, `TRUNCATE`, cambios de tipo y `DELETE` sin `WHERE` salvo marca `-- vinclea:destructive-approved <motivo>` revisada por el propietario.
3. **Datos dañados**: restaurar (RESTORE) en una base nueva, comparar y decidir con el propietario; no sobrescribir la base viva sin autorización.
4. Registrar el incidente (INCIDENT).
