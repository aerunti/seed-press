#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${SEED_LANG:-}" ]; then
  if [ -d "$ROOT/../../seed-lang" ]; then SEED_LANG="$ROOT/../../seed-lang"; else SEED_LANG="/opt/sandbox/seed-lang"; fi
fi
SEEDDEPS="$SEED_LANG/.build/seeddeps"
SEEDPROJECT="$SEED_LANG/.build/seed_project"
SEEDC="$SEED_LANG/.build/seedc"
cd "$ROOT"
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" pkg verify .
SEEDC="$SEEDC" SEEDDEPS="$SEEDDEPS" "$SEEDPROJECT" check .
# Compile the application entry point directly: seed_project build cache can
# reuse a stale artifact when only imported application modules change.
"$SEEDC" src/main.sd "build/seedpress"
"$SEEDC" examples/auth_server/bootstrap.sd "build/auth-bootstrap"
"$SEEDC" examples/auth_server/link_identity.sd "build/auth-link-identity"
"$SEEDC" examples/route_params/main.sd "build/route-params"
chmod +x "build/seedpress" build/auth-bootstrap build/auth-link-identity build/route-params
