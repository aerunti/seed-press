#!/usr/bin/env bash
# Restore a SeedPress backup (db.dump + optional media.tar.gz).
# Usage: bash tools/restore.sh BACKUP_DIR [TARGET_CONNINFO]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BACKUP="${1:?usage: restore.sh BACKUP_DIR [TARGET_CONNINFO]}"
if [ -n "${2:-}" ]; then
  CONN="$2"
elif [ -n "${SEEDPRESS_CONNINFO:-}" ]; then
  CONN="$SEEDPRESS_CONNINFO"
else
  source "$ROOT/tools/identity-config.sh"
  identity_load_config "$ROOT/config/identity.env"
  CONN="$PG_CONNINFO"
fi
[ -f "$BACKUP/db.dump" ] || { echo "restore: db.dump missing in $BACKUP" >&2; exit 1; }
if [ -f "$BACKUP/checksums.sha256" ]; then
  ( cd "$BACKUP" && sha256sum -c checksums.sha256 )
fi
# pg_dump/pg_restore version skew: pg_dump 18 emits SET transaction_timeout,
# which PostgreSQL 16 servers reject. Ignore only that known setting error;
# any other restore error fails the command.
set +e
RESTORE_OUT=$(pg_restore --clean --if-exists --no-owner --dbname="$CONN" "$BACKUP/db.dump" 2>&1)
RESTORE_RC=$?
set -e
if [ "$RESTORE_RC" -ne 0 ]; then
  REAL_ERRORS=$(printf '%s\n' "$RESTORE_OUT" | grep -E 'error:|fatal:' | grep -v 'transaction_timeout' || true)
  if [ -n "$REAL_ERRORS" ]; then
    printf '%s\n' "$RESTORE_OUT" >&2
    exit 1
  fi
fi
if [ -f "$BACKUP/media.tar.gz" ]; then
  MEDIA_DIR="${MEDIA_DIR:-$ROOT/data/media}"
  mkdir -p "$MEDIA_DIR"
  tar -xzf "$BACKUP/media.tar.gz" -C "$MEDIA_DIR"
fi
echo "restore: ok"
