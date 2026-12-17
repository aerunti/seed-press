#!/usr/bin/env bash
identity_load_config() {
  local file="$1" key value identity_seen=" "
  IDENTITY_PROVIDER=local HTTP_PORT=8081 PG_HOST=127.0.0.1 PG_PORT=5432
  PG_DATABASE=seedweb PG_USER=seedweb_app PG_SSLMODE=disable
  COOKIE_SECURE=false TRUSTED_PROXIES= TRUSTED_PROXY_IPV4= OIDC_CONFIG_FILE=
  HTTP_MAX_HEADER_BYTES=16384 HTTP_MAX_BODY_BYTES=65536
  HTTP_REQUEST_TIMEOUT_MS=5000 HTTP_WRITE_TIMEOUT_MS=30000
  HTTP_LISTEN_IPV6=false
  [ -f "$file" ] || { echo "identity: config missing: $file" >&2; return 1; }
  while IFS='=' read -r key value || [ -n "$key" ]; do
    case "$key" in ''|'#'*) continue ;; esac
    case " $identity_seen " in *" $key "*) echo "identity: duplicate key $key" >&2; return 1 ;; esac
    identity_seen="$identity_seen$key "
    case "$key" in
      IDENTITY_PROVIDER) IDENTITY_PROVIDER="$value" ;;
      HTTP_PORT) HTTP_PORT="$value" ;;
      PG_HOST) PG_HOST="$value" ;;
      PG_PORT) PG_PORT="$value" ;;
      PG_DATABASE) PG_DATABASE="$value" ;;
      PG_USER) PG_USER="$value" ;;
      PG_SSLMODE) PG_SSLMODE="$value" ;;
      COOKIE_SECURE) COOKIE_SECURE="$value" ;;
      TRUSTED_PROXIES) TRUSTED_PROXIES="$value" ;;
      TRUSTED_PROXY_IPV4) TRUSTED_PROXY_IPV4="$value" ;;
      OIDC_CONFIG_FILE) OIDC_CONFIG_FILE="$value" ;;
      HTTP_MAX_HEADER_BYTES) HTTP_MAX_HEADER_BYTES="$value" ;;
      HTTP_MAX_BODY_BYTES) HTTP_MAX_BODY_BYTES="$value" ;;
      HTTP_REQUEST_TIMEOUT_MS) HTTP_REQUEST_TIMEOUT_MS="$value" ;;
      HTTP_WRITE_TIMEOUT_MS) HTTP_WRITE_TIMEOUT_MS="$value" ;;
      HTTP_LISTEN_IPV6) HTTP_LISTEN_IPV6="$value" ;;
      *) echo "identity: unknown config key $key" >&2; return 1 ;;
    esac
  done < "$file"
  [ "$IDENTITY_PROVIDER" = local ] || { echo "identity: only local auth is supported" >&2; return 1; }
  [[ "$HTTP_PORT" =~ ^[0-9]{1,5}$ ]] && ((10#$HTTP_PORT >= 1 && 10#$HTTP_PORT <= 65535)) || { echo "identity: invalid HTTP_PORT" >&2; return 1; }
  [[ "$PG_PORT" =~ ^[0-9]{1,5}$ ]] && ((10#$PG_PORT >= 1 && 10#$PG_PORT <= 65535)) || { echo "identity: invalid PG_PORT" >&2; return 1; }
  [[ "$PG_HOST" =~ ^[A-Za-z0-9._:-]+$ && "$PG_DATABASE" =~ ^[A-Za-z0-9_.-]+$ && "$PG_USER" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "identity: invalid database setting" >&2; return 1; }
  case "$PG_SSLMODE" in disable|allow|prefer|require|verify-ca|verify-full) ;; *) echo "identity: invalid PG_SSLMODE" >&2; return 1 ;; esac
  case "$COOKIE_SECURE" in true|false) ;; *) echo "identity: invalid COOKIE_SECURE" >&2; return 1 ;; esac
  [[ -z "$TRUSTED_PROXY_IPV4" || "$TRUSTED_PROXY_IPV4" =~ ^[0-9.]+$ ]] || { echo "identity: invalid TRUSTED_PROXY_IPV4" >&2; return 1; }
  if [ -n "$TRUSTED_PROXIES" ] && [ -n "$TRUSTED_PROXY_IPV4" ]; then
    echo "identity: set only one of TRUSTED_PROXIES or TRUSTED_PROXY_IPV4" >&2
    return 1
  fi
  if [ -n "$TRUSTED_PROXIES" ]; then
    local item count=0 old_ifs="$IFS"
    [[ "$TRUSTED_PROXIES" == *" "* || "$TRUSTED_PROXIES" == *, || "$TRUSTED_PROXIES" == ,* || "$TRUSTED_PROXIES" == *,,* ]] && { echo "identity: invalid TRUSTED_PROXIES" >&2; return 1; }
    IFS=','
    for item in $TRUSTED_PROXIES; do
      if [[ "$item" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        :
      elif [[ "$item" == *:* && "$item" =~ ^[0-9a-fA-F:]+$ ]]; then
        :
      else
        IFS="$old_ifs"
        echo "identity: invalid TRUSTED_PROXIES entry" >&2
        return 1
      fi
      count=$((count + 1))
      if [ "$count" -gt 8 ]; then
        IFS="$old_ifs"
        echo "identity: TRUSTED_PROXIES accepts at most 8 peers" >&2
        return 1
      fi
    done
    IFS="$old_ifs"
  fi
  if [ -z "$TRUSTED_PROXIES" ] && [ -n "$TRUSTED_PROXY_IPV4" ]; then
    TRUSTED_PROXIES="$TRUSTED_PROXY_IPV4"
  fi
  case "$OIDC_CONFIG_FILE" in *[!A-Za-z0-9_./-]*) echo "identity: invalid OIDC_CONFIG_FILE path" >&2; return 1 ;; esac
  [[ "$HTTP_MAX_HEADER_BYTES" =~ ^[0-9]{1,5}$ ]] && ((10#$HTTP_MAX_HEADER_BYTES >= 1 && 10#$HTTP_MAX_HEADER_BYTES <= 65536)) || { echo "identity: HTTP_MAX_HEADER_BYTES must be 1..65536" >&2; return 1; }
  [[ "$HTTP_MAX_BODY_BYTES" =~ ^[0-9]{1,7}$ ]] && ((10#$HTTP_MAX_BODY_BYTES <= 1048576)) || { echo "identity: HTTP_MAX_BODY_BYTES must be 0..1048576" >&2; return 1; }
  [[ "$HTTP_REQUEST_TIMEOUT_MS" =~ ^[0-9]{1,6}$ ]] && ((10#$HTTP_REQUEST_TIMEOUT_MS >= 1 && 10#$HTTP_REQUEST_TIMEOUT_MS <= 600000)) || { echo "identity: HTTP_REQUEST_TIMEOUT_MS must be 1..600000" >&2; return 1; }
  [[ "$HTTP_WRITE_TIMEOUT_MS" =~ ^[0-9]{1,6}$ ]] && ((10#$HTTP_WRITE_TIMEOUT_MS >= 1 && 10#$HTTP_WRITE_TIMEOUT_MS <= 600000)) || { echo "identity: HTTP_WRITE_TIMEOUT_MS must be 1..600000" >&2; return 1; }
  case "$HTTP_LISTEN_IPV6" in true|false|dual) ;; *) echo "identity: HTTP_LISTEN_IPV6 must be false, true, or dual" >&2; return 1 ;; esac
  PG_CONNINFO="host=$PG_HOST port=$PG_PORT dbname=$PG_DATABASE user=$PG_USER sslmode=$PG_SSLMODE connect_timeout=3"
}
