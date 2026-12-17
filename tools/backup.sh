#!/usr/bin/env bash
# Backup SeedPress PostgreSQL database + media directory with checksums.
# Usage: bash tools/backup.sh [OUTPUT_DIR]
# Connection: SEEDPRESS_CONNINFO env (may include password for disposable tests)
# or config/identity.env + ~/.pgpass.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/backups/$(date +%Y%m%d-%H%M%S)}"
if [ -n "${SEEDPRESS_CONNINFO:-}" ]; then
  CONN="$SEEDPRESS_CONNINFO"
else
  source "$ROOT/tools/identity-config.sh"
  identity_load_config "$ROOT/config/identity.env"
  CONN="$PG_CONNINFO"
fi
mkdir -p "$OUT"
pg_dump --format=custom --no-owner --file="$OUT/db.dump" "$CONN"
MEDIA_DIR="${MEDIA_DIR:-$ROOT/data/media}"
if [ -d "$MEDIA_DIR" ] && [ -n "$(find "$MEDIA_DIR" -mindepth 1 -maxdepth 1 -type f -print -quit)" ]; then
  tar -czf "$OUT/media.tar.gz" -C "$MEDIA_DIR" .
fi
( cd "$OUT" && sha256sum db.dump > checksums.sha256; [ -f media.tar.gz ] && sha256sum media.tar.gz >> checksums.sha256 || true )
echo "backup: $OUT"
ls -l "$OUT"
