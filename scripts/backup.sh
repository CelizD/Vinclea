#!/usr/bin/env bash
# F13: logical backup of the VINCLEA database (pg_dump custom format).
# Usage: DATABASE_URL=... BACKUP_DIR=/path scripts/backup.sh
# In production (APP_ENV=production) the dump MUST be encrypted: set BACKUP_ENCRYPT_CMD to a command that reads stdin and
# writes ciphertext to stdout (for example "age -r <public-key>" or "gpg --encrypt -r <key>"). Keys are never stored here.
# Set BACKUP_ALLOW_UNENCRYPTED=true only for non-production rehearsals.
set -euo pipefail
: "${DATABASE_URL:?DATABASE_URL is required}"
: "${BACKUP_DIR:?BACKUP_DIR is required}"
if [ "${APP_ENV:-}" = "production" ] && [ -z "${BACKUP_ENCRYPT_CMD:-}" ]; then
  echo "Refusing to write an unencrypted production backup: set BACKUP_ENCRYPT_CMD." >&2
  exit 2
fi
if [ -z "${BACKUP_ENCRYPT_CMD:-}" ] && [ "${BACKUP_ALLOW_UNENCRYPTED:-}" != "true" ]; then
  echo "No BACKUP_ENCRYPT_CMD: set BACKUP_ALLOW_UNENCRYPTED=true to confirm this is a non-production rehearsal." >&2
  exit 2
fi
umask 077
mkdir -p "$BACKUP_DIR"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
out="$BACKUP_DIR/vinclea-$stamp.dump"
if [ -n "${BACKUP_ENCRYPT_CMD:-}" ]; then
  out="$out.enc"
  pg_dump --format=custom --no-owner --no-privileges "$DATABASE_URL" | bash -c "$BACKUP_ENCRYPT_CMD" > "$out"
else
  pg_dump --format=custom --no-owner --no-privileges --file="$out" "$DATABASE_URL"
fi
test -s "$out" || { echo "Backup is empty" >&2; rm -f "$out"; exit 1; }
( cd "$BACKUP_DIR" && sha256sum "$(basename "$out")" > "$(basename "$out").sha256" )
echo "Backup written: $out ($(wc -c < "$out") bytes)"
