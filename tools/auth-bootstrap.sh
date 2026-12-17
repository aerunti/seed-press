#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ "$#" -eq 2 ] || [ "$#" -eq 3 ] || { echo "usage: auth-bootstrap.sh EMAIL DISPLAY_NAME [admin|editor]" >&2; exit 2; }
source "$ROOT/tools/identity-config.sh"
identity_load_config "$ROOT/config/identity.env"
[ -x "$ROOT/build/auth-bootstrap" ] || { echo "auth-bootstrap: build/auth-bootstrap missing; run tools/build.sh" >&2; exit 1; }
if [ "$#" -eq 3 ]; then
  exec "$ROOT/build/auth-bootstrap" "$PG_CONNINFO" "$1" "$2" "$3"
fi
exec "$ROOT/build/auth-bootstrap" "$PG_CONNINFO" "$1" "$2"
