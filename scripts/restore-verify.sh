#!/usr/bin/env bash
# F13: restore a backup into a SCRATCH database and verify it. Never restores over the source database.
# Usage: SOURCE_DATABASE_URL=... ADMIN_DATABASE_URL=... scripts/restore-verify.sh <backup.dump>
# SOURCE_DATABASE_URL: database the backup came from (read-only comparison). ADMIN_DATABASE_URL: server where the scratch DB is created.
# An encrypted backup must be decrypted first (RESTORE runbook); this script takes a plain custom-format dump.
set -euo pipefail
dump="${1:?backup file required}"
: "${SOURCE_DATABASE_URL:?}"; : "${ADMIN_DATABASE_URL:?}"
scratch="vinclea_restore_check_$(date -u +%s)"
scratch_url="$(printf '%s' "$ADMIN_DATABASE_URL" | sed -E "s#/[^/?]+(\\?|$)#/$scratch\\1#")"
if [ "$scratch_url" = "$SOURCE_DATABASE_URL" ] || [ "$scratch_url" = "$ADMIN_DATABASE_URL" ]; then echo "Refusing: scratch database equals a real one" >&2; exit 2; fi
sha="$dump.sha256"
if [ -f "$sha" ]; then ( cd "$(dirname "$dump")" && sha256sum --check --status "$(basename "$sha")" ) || { echo "Checksum mismatch" >&2; exit 1; }; echo "checksum ok"; fi
cleanup() { psql "$ADMIN_DATABASE_URL" -q -c "DROP DATABASE IF EXISTS $scratch" >/dev/null 2>&1 || true; }
trap cleanup EXIT
psql "$ADMIN_DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "CREATE DATABASE $scratch"
pg_restore --no-owner --no-privileges --exit-on-error --dbname="$scratch_url" "$dump"
q() { psql "$1" -At -v ON_ERROR_STOP=1 -c "$2"; }
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1 ($2)"; else echo "FAIL $1: source=$2 restored=$3" >&2; fail=1; fi; }
check migrations "$(q "$SOURCE_DATABASE_URL" 'SELECT count(*) FROM _prisma_migrations')" "$(q "$scratch_url" 'SELECT count(*) FROM _prisma_migrations')"
rls_query="SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind='r' AND c.relrowsecurity"
check rls_tables "$(q "$SOURCE_DATABASE_URL" "$rls_query")" "$(q "$scratch_url" "$rls_query")"
fk_query="SELECT count(*) FROM pg_constraint WHERE contype='f'"
check foreign_keys "$(q "$SOURCE_DATABASE_URL" "$fk_query")" "$(q "$scratch_url" "$fk_query")"
fn_query="SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public'"
check functions "$(q "$SOURCE_DATABASE_URL" "$fn_query")" "$(q "$scratch_url" "$fn_query")"
for table in $(q "$SOURCE_DATABASE_URL" "SELECT relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind='r' ORDER BY 1"); do
  check "rows:$table" "$(q "$SOURCE_DATABASE_URL" "SELECT count(*) FROM public.\"$table\"")" "$(q "$scratch_url" "SELECT count(*) FROM public.\"$table\"")"
done
[ "$fail" = 0 ] && echo "Restore verification PASSED" || { echo "Restore verification FAILED" >&2; exit 1; }
