#!/usr/bin/env bash
# End-to-end SMTP password reset test: local implicit-TLS SMTP server with a
# self-signed CA, SeedPress forgot-password, link extracted from the email,
# password reset and login with the new password.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SEED_LANG="${SEED_LANG:-}"
if [ -z "$SEED_LANG" ]; then
  if [ -d "$ROOT/../../seed-lang" ]; then SEED_LANG="$(cd "$ROOT/../../seed-lang" && pwd)"; else SEED_LANG=/opt/sandbox/seed-lang; fi
fi
SEEDC="${SEEDC:-$SEED_LANG/.build/seedc}"
PG="seedpress-smtp-pg-$$"
PG_PORT="${SEEDPRESS_SMTP_PG_PORT:-$((42000 + ($$ % 9000)))}"
PORT="${SEEDPRESS_SMTP_HTTP_PORT:-$((19000 + ($$ % 9000)))}"
SMTP_PORT="${SEEDPRESS_SMTP_TEST_PORT:-$((28000 + ($$ % 9000)))}"
WORK="$(mktemp -d /tmp/opencode/seedpress-smtp.XXXXXX)"
SERVER_PID=""; SMTP_PID=""
CONN="host=127.0.0.1 port=$PG_PORT dbname=seedpress user=seedpress password=seed sslmode=disable connect_timeout=3"
cleanup() {
  [ -n "$SERVER_PID" ] && kill -9 "$SERVER_PID" 2>/dev/null || true
  [ -n "$SMTP_PID" ] && kill -9 "$SMTP_PID" 2>/dev/null || true
  podman rm -f "$PG" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT
fail() { echo "smtp-test: FAIL - $*" >&2; exit 1; }
cd "$ROOT"
[ -x build/seedpress ] || SEEDC="$SEEDC" "$SEED_LANG/.build/seed_run" tools/build.sd >/dev/null || fail "build failed"

openssl req -x509 -newkey rsa:2048 -nodes -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
  -days 1 -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost" >/dev/null 2>&1 || fail "openssl cert failed"
python3 tools/smtp_test_server.py "$SMTP_PORT" "$WORK/cert.pem" "$WORK/key.pem" "$WORK/mail.txt" >"$WORK/smtp.log" 2>&1 &
SMTP_PID=$!
sleep 0.3
kill -0 "$SMTP_PID" 2>/dev/null || fail "SMTP test server did not start"

podman run -d --name "$PG" -e POSTGRES_USER=seedpress -e POSTGRES_PASSWORD=seed \
  -e POSTGRES_DB=seedpress -p "127.0.0.1:$PG_PORT:5432" \
  docker.io/library/postgres:16-alpine >/dev/null || fail "podman run failed"
for i in $(seq 1 90); do podman exec "$PG" pg_isready -U seedpress -d seedpress >/dev/null 2>&1 && break; sleep 0.5; done
podman exec "$PG" pg_isready -U seedpress -d seedpress >/dev/null 2>&1 || fail "pg not ready"
./build/seedpress migrate "$CONN" >/dev/null || fail "migrate failed"
podman exec "$PG" psql -U seedpress -d seedpress -c "UPDATE seedpress_settings SET value = 'http://127.0.0.1:$PORT' WHERE key = 'site_url'" >/dev/null || fail "site_url update failed"
podman exec "$PG" psql -U seedpress -d seedpress -c "UPDATE seedpress_settings SET value = '1' WHERE key = 'comments_enabled'; UPDATE seedpress_settings SET value = 'admin@example.test' WHERE key = 'comment_notify_email'; UPDATE seedpress_settings SET value = 'admin@example.test' WHERE key = 'contact_notify_email';" >/dev/null || fail "comment settings update failed"
printf 'seedpress-smtp-oldpass\n' | ./build/auth-bootstrap "$CONN" admin@example.test Admin admin >/dev/null || fail "bootstrap failed"

SEEDPRESS_SMTP_HOST=localhost SEEDPRESS_SMTP_PORT="$SMTP_PORT" \
SEEDPRESS_SMTP_USER=admin@example.test SEEDPRESS_SMTP_PASSWORD=test-password \
SEEDPRESS_SMTP_FROM=no-reply@example.test SEEDPRESS_SMTP_CA_FILE="$WORK/cert.pem" \
SEEDPRESS_CACHE_DIR="$WORK/cache" SEEDPRESS_ANALYTICS_LOG="$WORK/analytics.log" \
./build/seedpress "$PORT" "$CONN" false "" "" 16384 1048576 5000 30000 false >"$WORK/server.log" 2>&1 &
SERVER_PID=$!
for i in $(seq 1 40); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health/live" || true)" = 200 ] && break
  sleep 0.25
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health/ready")" = 200 ] || { cat "$WORK/server.log" >&2; fail "server not ready"; }

code=$(curl -s -o "$WORK/forgot.html" -w '%{http_code}' -X POST "http://127.0.0.1:$PORT/forgot-password" --data-urlencode 'email=admin@example.test')
[ "$code" = 200 ] || fail "forgot-password returned $code"
grep -q 'If the email exists\|Se o e-mail existir' "$WORK/forgot.html" || fail "generic forgot response missing"
for i in $(seq 1 80); do [ -s "$WORK/mail.txt" ] && break; sleep 0.1; done
[ -s "$WORK/mail.txt" ] || { cat "$WORK/server.log" >&2; fail "SMTP test server received no mail"; }
grep -q '^To: admin@example.test' "$WORK/mail.txt" || fail "mail recipient missing"
grep -q '^From: no-reply@example.test' "$WORK/mail.txt" || fail "mail sender missing"
LINK=$(python3 - "$WORK/mail.txt" << 'PY'
import base64, re, sys
raw = open(sys.argv[1], encoding="utf-8").read()
for m in re.finditer(r"Content-Transfer-Encoding: base64\r?\n\r?\n((?:[A-Za-z0-9+/=]+\r?\n)+)", raw):
    text = base64.b64decode(re.sub(r"\s", "", m.group(1))).decode("utf-8", "replace")
    found = re.search(r"http://127\.0\.0\.1:[0-9]+/reset-password\?token=[0-9a-f]+", text)
    if found:
        print(found.group(0))
        break
PY
)
[ -n "$LINK" ] || fail "reset link not found in mail body"
TOKEN="${LINK##*token=}"
RESET_CODE=$(curl -s -o "$WORK/reset.html" -w '%{http_code}' "$LINK")
[ "$RESET_CODE" = 200 ] || { echo "LINK=$LINK code=$RESET_CODE"; head -c 300 "$WORK/reset.html"; echo; fail "reset page failed"; }
[ "$(curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$PORT/reset-password" \
  --data-urlencode "token=$TOKEN" --data-urlencode 'password=seedpress-smtp-newpass' \
  --data-urlencode 'password2=seedpress-smtp-newpass')" = 303 ] || fail "reset submit failed"
JAR="$WORK/login.jar"
curl -s -c "$JAR" -b "$JAR" "http://127.0.0.1:$PORT/login" -o "$WORK/login.html"
CSRF=$(sed -n -e 's/.*name="csrf" value="\([^"]*\)".*/\1/p' "$WORK/login.html" | head -1)
[ "$(curl -s -c "$JAR" -b "$JAR" -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$PORT/login" \
  --data-urlencode "csrf=$CSRF" --data-urlencode 'email=admin@example.test' \
  --data-urlencode 'password=seedpress-smtp-newpass')" = 303 ] || fail "login with new password failed"
# Comment notification through the same implicit-TLS SMTP config.
curl -s -c "$WORK/comment.jar" -b "$WORK/comment.jar" "http://127.0.0.1:$PORT/blog/welcome-to-seedpress" -o "$WORK/post.html"
C_CSRF=$(sed -n -e 's/.*name="csrf" value="\([^"]*\)".*/\1/p' "$WORK/post.html" | head -1)
C_STARTED=$(sed -n -e 's/.*name="started" value="\([^"]*\)".*/\1/p' "$WORK/post.html" | head -1)
C_PROOF=$(sed -n -e 's/.*name="proof" value="\([^"]*\)".*/\1/p' "$WORK/post.html" | head -1)
C_POST=$(sed -n -e 's/.*name="post_id" value="\([^"]*\)".*/\1/p' "$WORK/post.html" | head -1)
[ -n "$C_CSRF" ] && [ -n "$C_POST" ] || fail "comment form missing in SMTP test"
sleep 2.2
COMMENT_CODE=$(curl -s -b "$WORK/comment.jar" -D "$WORK/comment.headers" -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$PORT/blog/welcome-to-seedpress/comments" \
  --data-urlencode "csrf=$C_CSRF" --data-urlencode 'name=Visitante SMTP' --data-urlencode 'email=visitante@example.test' \
  --data-urlencode 'body=Comentário SMTP teste' --data-urlencode 'website=' \
  --data-urlencode "started=$C_STARTED" --data-urlencode "proof=$C_PROOF" --data-urlencode "post_id=$C_POST")
[ "$COMMENT_CODE" = 303 ] || fail "comment submit failed: $COMMENT_CODE"
grep -qi '^location: .*comment=ok' "$WORK/comment.headers" || { cat "$WORK/comment.headers"; cat "$WORK/server.log" | tail -10; fail "comment submit not ok"; }
for i in $(seq 1 80); do
  grep -q 'New pending comment' "$WORK/mail.txt" && python3 - "$WORK/mail.txt" << 'PY' && break || true
import base64, re, sys
raw = open(sys.argv[1], encoding="utf-8").read()
text = raw
for m in re.finditer(r"Content-Transfer-Encoding: base64\r?\n\r?\n((?:[A-Za-z0-9+/=]+\r?\n)+)", raw):
    try:
        text += base64.b64decode(re.sub(r"\s", "", m.group(1))).decode("utf-8", "replace")
    except Exception:
        pass
assert "Visitante SMTP" in text and "Comentário SMTP teste" in text and "/admin/comments" in text
PY
  sleep 0.1
done
python3 - "$WORK/mail.txt" << 'PY' || fail "comment notification email missing"
import base64, re, sys
raw = open(sys.argv[1], encoding="utf-8").read()
text = raw
for m in re.finditer(r"Content-Transfer-Encoding: base64\r?\n\r?\n((?:[A-Za-z0-9+/=]+\r?\n)+)", raw):
    try:
        text += base64.b64decode(re.sub(r"\s", "", m.group(1))).decode("utf-8", "replace")
    except Exception:
        pass
assert "Visitante SMTP" in text and "Comentário SMTP teste" in text and "/admin/comments" in text
PY
# Contact form notification through the same SMTP config.
curl -s -c "$WORK/contact.jar" -b "$WORK/contact.jar" "http://127.0.0.1:$PORT/contact" -o "$WORK/contact.html"
K_CSRF=$(sed -n -e 's/.*name="csrf" value="\([^"]*\)".*/\1/p' "$WORK/contact.html" | head -1)
K_STARTED=$(sed -n -e 's/.*name="started" value="\([^"]*\)".*/\1/p' "$WORK/contact.html" | head -1)
K_PROOF=$(sed -n -e 's/.*name="proof" value="\([^"]*\)".*/\1/p' "$WORK/contact.html" | head -1)
sleep 2.2
[ "$(curl -s -b "$WORK/contact.jar" -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$PORT/contact" \
  --data-urlencode "csrf=$K_CSRF" --data-urlencode 'name=Visitante Contato' --data-urlencode 'email=contato@example.test' \
  --data-urlencode 'subject=Assunto SMTP' --data-urlencode 'body=Mensagem de contato SMTP' \
  --data-urlencode 'website=' --data-urlencode "started=$K_STARTED" --data-urlencode "proof=$K_PROOF")" = 303 ] || fail "contact submit failed"
for i in $(seq 1 80); do
  python3 - "$WORK/mail.txt" << 'PY' && break || true
import base64, re, sys
raw = open(sys.argv[1], encoding="utf-8").read()
text = raw
for m in re.finditer(r"Content-Transfer-Encoding: base64\r?\n\r?\n((?:[A-Za-z0-9+/=]+\r?\n)+)", raw):
    try:
        text += base64.b64decode(re.sub(r"\s", "", m.group(1))).decode("utf-8", "replace")
    except Exception:
        pass
assert "Visitante Contato" in text and "Mensagem de contato SMTP" in text and "/admin/messages" in text
PY
  sleep 0.1
done
python3 - "$WORK/mail.txt" << 'PY' || fail "contact notification email missing"
import base64, re, sys
raw = open(sys.argv[1], encoding="utf-8").read()
text = raw
for m in re.finditer(r"Content-Transfer-Encoding: base64\r?\n\r?\n((?:[A-Za-z0-9+/=]+\r?\n)+)", raw):
    try:
        text += base64.b64decode(re.sub(r"\s", "", m.group(1))).decode("utf-8", "replace")
    except Exception:
        pass
assert "Visitante Contato" in text and "Mensagem de contato SMTP" in text and "/admin/messages" in text
PY
{
  echo "seedpress-smtp-test $(date -Is) ok"
  echo "forgot-password + comment/contact notifications -> implicit TLS SMTP (self-signed CA) -> reset link -> reset -> login"
} | tee "$ROOT/build/smtp-latest.txt"
