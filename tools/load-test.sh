#!/usr/bin/env bash
# SeedPress MVP load test: disposable PostgreSQL, built server, concurrent
# keep-alive clients against a public route, latency histogram and throughput.
# Usage: bash tools/load-test.sh [clients] [requests-per-client] [path]
set -uo pipefail

CLIENTS="${1:-8}"
REQUESTS="${2:-400}"
PATH_TO_TEST="${3:-/}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SEED_LANG="${SEED_LANG:-}"
if [ -z "$SEED_LANG" ]; then
  if [ -d "$ROOT/../../seed-lang" ]; then SEED_LANG="$(cd "$ROOT/../../seed-lang" && pwd)"; else SEED_LANG=/opt/sandbox/seed-lang; fi
fi
SEEDC="${SEEDC:-$SEED_LANG/.build/seedc}"
PG="seedpress-load-pg-$$"
PG_PORT="${SEEDPRESS_LOAD_PG_PORT:-$((30000 + ($$ % 20000)))}"
PORT="${SEEDPRESS_LOAD_PORT:-$((18000 + ($$ % 10000)))}"
WORK="$(mktemp -d /tmp/opencode/seedpress-load.XXXXXX)"
SERVER_PID=""
CONNINFO="host=127.0.0.1 port=$PG_PORT dbname=seedpress user=seedpress password=seed sslmode=disable connect_timeout=3"
mkdir -p "$ROOT/build"

cleanup() {
  [ -n "$SERVER_PID" ] && kill -9 "$SERVER_PID" 2>/dev/null || true
  podman rm -f "$PG" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "load-test: FAIL - $*" >&2; exit 1; }
port_free() { ss -ltn 2>/dev/null | grep -q ":$1 " && fail "loopback port $1 is in use"; return 0; }
wait_http() {
  local url="$1" limit="$2" i
  for i in $(seq 1 "$limit"); do
    curl -s -o /dev/null --max-time 2 "$url" && return 0
    sleep 0.5
  done
  return 1
}
rss_mib() { awk '/VmRSS/{printf "%d", $2/1024}' "/proc/$1/status" 2>/dev/null || echo 0; }
peak_rss_mib() { awk '/VmHWM/{printf "%d", $2/1024}' "/proc/$1/status" 2>/dev/null || echo 0; }

cd "$ROOT"
[ -x build/seedpress ] || SEEDC="$SEEDC" "$SEED_LANG/.build/seed_run" tools/build.sd >/dev/null || fail "server build failed"
[ -x build/load_client ] || { "$SEEDC" tools/load_client.sd build/load_client >/dev/null 2>&1 && chmod +x build/load_client; } || fail "load client build failed"

port_free "$PG_PORT"
port_free "$PORT"
echo "load-test: starting disposable PostgreSQL on 127.0.0.1:$PG_PORT"
podman run -d --name "$PG" -e POSTGRES_USER=seedpress \
  -e POSTGRES_PASSWORD=seed -e POSTGRES_DB=seedpress \
  -p "127.0.0.1:$PG_PORT:5432" docker.io/library/postgres:16-alpine >/dev/null ||
  fail "podman run failed"
for i in $(seq 1 90); do
  podman exec "$PG" pg_isready -U seedpress -d seedpress >/dev/null 2>&1 && break
  sleep 0.5
done
podman exec "$PG" pg_isready -U seedpress -d seedpress >/dev/null 2>&1 ||
  fail "PostgreSQL did not become ready"

echo "load-test: starting SeedPress on 127.0.0.1:$PORT"
SEEDPRESS_CACHE_DIR="$WORK/cache" SEEDPRESS_ANALYTICS_LOG="$WORK/analytics.log" ./build/seedpress "$PORT" "$CONNINFO" false "" "" 16384 1048576 5000 30000 false \
  >"$WORK/server.log" 2>&1 &
SERVER_PID=$!
wait_http "http://127.0.0.1:$PORT/health/live" 40 ||
  { cat "$WORK/server.log" >&2; fail "server did not become live"; }
wait_http "http://127.0.0.1:$PORT$PATH_TO_TEST" 20 ||
  { cat "$WORK/server.log" >&2; fail "route $PATH_TO_TEST did not respond"; }
RSS_BEFORE=$(rss_mib "$SERVER_PID")

echo "load-test: $CLIENTS clients x $REQUESTS requests to $PATH_TO_TEST"
i=1
PIDS=""
START_NS=$(date +%s%N)
while [ "$i" -le "$CLIENTS" ]; do
  timeout 180 ./build/load_client "$PORT" "$PATH_TO_TEST" "$REQUESTS" \
    "$WORK/h$i.txt" >"$WORK/c$i.log" 2>&1 &
  PIDS="$PIDS $!"
  i=$((i + 1))
done
CLIENT_FAIL=0
for pid in $PIDS; do wait "$pid" || CLIENT_FAIL=1; done
END_NS=$(date +%s%N)
[ "$CLIENT_FAIL" -eq 0 ] || fail "a load client failed or timed out"
RSS_AFTER=$(rss_mib "$SERVER_PID")
kill -0 "$SERVER_PID" 2>/dev/null || { cat "$WORK/server.log" >&2; fail "server died under load"; }
cat "$WORK"/h*.txt > "$WORK/all.txt" 2>/dev/null || fail "no histogram"
ELAPSED_MS=$(( (END_NS - START_NS) / 1000000 ))
SUMMARY=$(awk -v elapsed_ms="$ELAPSED_MS" '
  /^ok / { ok += $2 }
  /^bad / { bad += $2 }
  /^err / { err += $2 }
  /^b / { bucket[$2] += $3; total += $3 }
  END {
    if (total == 0) { print "NO_SAMPLES"; exit 1 }
    cum = 0
    for (i = 0; i <= 1000; i++) {
      if (bucket[i] > 0) {
        cum += bucket[i]
        if (p50 == 0 && cum >= 0.50 * total) p50 = i
        if (p95 == 0 && cum >= 0.95 * total) p95 = i
        if (p99 == 0 && cum >= 0.99 * total) p99 = i
      }
    }
    rps = (elapsed_ms > 0) ? total * 1000.0 / elapsed_ms : 0
    printf "samples=%d ok=%d bad=%d err=%d p50=%dms p95=%dms p99=%dms elapsed_ms=%d requests_per_sec=%.1f", total, ok, bad, err, p50, p95, p99, elapsed_ms, rps
  }' "$WORK/all.txt") || fail "no latency samples"
PEAK=$(peak_rss_mib "$SERVER_PID")
echo "load-test: $SUMMARY"
ERRORS=$(printf '%s' "$SUMMARY" | sed -n 's/.*bad=\([0-9]*\) err=\([0-9]*\).*/\1 \2/p' | awk '{print $1 + $2}')
SAMPLES=$(printf '%s' "$SUMMARY" | sed -n 's/.*samples=\([0-9]*\).*/\1/p')
awk -v bad="$ERRORS" -v n="$SAMPLES" 'BEGIN { exit !(bad <= n / 100) }' ||
  fail "error rate ${ERRORS}/${SAMPLES} exceeds 1%"

WRK_LINE=""
if command -v wrk >/dev/null 2>&1; then
  WRK_OUT=$(wrk -t2 -c20 -d5s "http://127.0.0.1:$PORT$PATH_TO_TEST" 2>/dev/null || true)
  WRK_LINE=$(printf '%s\n' "$WRK_OUT" | awk '/Requests\/sec/ {print $2}')
  [ -n "$WRK_LINE" ] && WRK_LINE="wrk_c20_rps=$WRK_LINE"
fi

{
  echo "seedpress-load-test $(date -Is)"
  echo "path=$PATH_TO_TEST clients=$CLIENTS requests_per_client=$REQUESTS"
  echo "$SUMMARY"
  echo "rss_before=${RSS_BEFORE}MiB rss_after=${RSS_AFTER}MiB peak_rss=${PEAK}MiB"
  [ -n "$WRK_LINE" ] && echo "$WRK_LINE"
  echo "gate_errors=ok"
} | tee "$ROOT/build/load-latest.txt"
echo "load-test: ok (recorded in build/load-latest.txt)"
