#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ "$#" -eq 4 ] || { echo "usage: auth-link-identity.sh ACTIVE_ACCOUNT_EMAIL IDENTITY_MODE KEY1 KEY2 (tenant_object: tid oid; issuer_subject: iss sub)" >&2; exit 2; }
source "$ROOT/tools/identity-config.sh"
identity_load_config "$ROOT/config/identity.env"
[ -x "$ROOT/build/auth-link-identity" ] || { echo "auth-link-identity: build/auth-link-identity missing; compile examples/auth_server/link_identity.sd" >&2; exit 1; }
exec "$ROOT/build/auth-link-identity" "$PG_CONNINFO" "$1" "$2" "$3" "$4"
