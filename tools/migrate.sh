#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/tools/identity-config.sh"
identity_load_config "$ROOT/config/identity.env"
[ -x "$ROOT/build/seedpress" ] || { echo "migrate: build/seedpress missing; run tools/build.sh" >&2; exit 1; }
cd "$ROOT"
exec "$ROOT/build/seedpress" migrate "$PG_CONNINFO"
