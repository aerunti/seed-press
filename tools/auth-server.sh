#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/tools/identity-config.sh"
identity_load_config "$ROOT/config/identity.env"
[ -x "$ROOT/build/seedpress" ] || { echo "auth-server: build is missing; run tools/build.sh" >&2; exit 1; }
if [ -n "$OIDC_CONFIG_FILE" ] && [[ "$OIDC_CONFIG_FILE" != /* ]]; then
  OIDC_CONFIG_FILE="$ROOT/$OIDC_CONFIG_FILE"
fi
cd "$ROOT"
exec "$ROOT/build/seedpress" "$HTTP_PORT" "$PG_CONNINFO" "$COOKIE_SECURE" "$TRUSTED_PROXIES" "$OIDC_CONFIG_FILE" "$HTTP_MAX_HEADER_BYTES" "$HTTP_MAX_BODY_BYTES" "$HTTP_REQUEST_TIMEOUT_MS" "$HTTP_WRITE_TIMEOUT_MS" "$HTTP_LISTEN_IPV6"
