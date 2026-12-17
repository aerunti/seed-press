#!/usr/bin/env bash
# SeedPress MVP integration test: disposable PostgreSQL, migrations, bootstrap
# (admin/editor RBAC), public pages/blog from DB, login+CSRF, admin CRUD,
# theme settings, XSS escaping and permission denials.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SEED_LANG="${SEED_LANG:-}"
if [ -z "$SEED_LANG" ]; then
  if [ -d "$ROOT/../../seed-lang" ]; then SEED_LANG="$(cd "$ROOT/../../seed-lang" && pwd)"; else SEED_LANG=/opt/sandbox/seed-lang; fi
fi
SEEDC="${SEEDC:-$SEED_LANG/.build/seedc}"
PG="seedpress-smoke-pg-$$"
PG_PORT=$((40000 + ($$ % 15000)))
PORT=$((20000 + ($$ % 15000)))
WORK="$(mktemp -d /tmp/opencode/seedpress-smoke.XXXXXX)"
SERVER_PID=""
CONN="host=127.0.0.1 port=$PG_PORT dbname=seedpress user=seedpress password=seed sslmode=disable connect_timeout=3"
cleanup() {
  [ -n "$SERVER_PID" ] && kill -9 "$SERVER_PID" 2>/dev/null || true
  podman rm -f "$PG" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT
fail() { echo "smoke-test: FAIL - $*" >&2; exit 1; }
code_of() { curl -s -o "$WORK/body" -w '%{http_code}' "$@"; }
expect_code() { # expected method url... (rest args to code_of)
  local want="$1"; shift
  local got; got=$(code_of "$@")
  [ "$got" = "$want" ] || fail "$* -> $got (want $want): $(head -c 200 "$WORK/body")"
}
login() { # jar email password
  local jar="$1" email="$2" password="$3"
  rm -f "$jar"
  curl -s -c "$jar" -b "$jar" "http://127.0.0.1:$PORT/login" -o "$WORK/login.html"
  local token; token=$(sed -n -e "s/.*name=\"csrf\" value=\"\([^\"]*\)\".*/\1/p" -e "s/.*name=csrf value='\([^']*\)'.*/\1/p" "$WORK/login.html" | head -1)
  local code; code=$(curl -s -c "$jar" -b "$jar" -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$PORT/login" --data-urlencode "csrf=$token" --data-urlencode "email=$email" --data-urlencode "password=$password")
  [ "$code" = 303 ] || fail "login $email -> $code"
}
csrf_of() { awk '$6=="seedweb_csrf"{print $7}' "$1" | tail -1; }

cd "$ROOT"
[ -x build/seedpress ] || bash tools/build.sh >/dev/null || fail "build failed"
[ -x build/load_client ] || { "$SEEDC" tools/load_client.sd build/load_client >/dev/null 2>&1 && chmod +x build/load_client; }

podman run -d --name "$PG" -e POSTGRES_USER=seedpress -e POSTGRES_PASSWORD=seed \
  -e POSTGRES_DB=seedpress -p "127.0.0.1:$PG_PORT:5432" \
  docker.io/library/postgres:16-alpine >/dev/null || fail "podman run failed"
for i in $(seq 1 90); do
  podman exec "$PG" pg_isready -U seedpress -d seedpress >/dev/null 2>&1 && break
  sleep 0.5
done
podman exec "$PG" pg_isready -U seedpress -d seedpress >/dev/null 2>&1 || fail "pg not ready"

./build/seedpress migrate "$CONN" >/dev/null || fail "migrate failed"
printf 'seedpress-smoke-pass\n' | ./build/auth-bootstrap "$CONN" admin@example.test Admin admin >/dev/null || fail "bootstrap admin failed"
printf 'seedpress-smoke-pass\n' | ./build/auth-bootstrap "$CONN" editor@example.test Editor editor >/dev/null || fail "bootstrap editor failed"
./build/seedpress "$PORT" "$CONN" false "" "" 16384 65536 5000 30000 false >"$WORK/server.log" 2>&1 &
SERVER_PID=$!
for i in $(seq 1 40); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health/live" || true)" = 200 ] && break
  sleep 0.25
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health/ready")" = 200 ] || fail "server not ready"

expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'SeedPress' "$WORK/body" || fail "home missing seed content"
expect_code 200 "http://127.0.0.1:$PORT/pages/sobre"
expect_code 200 "http://127.0.0.1:$PORT/blog"
expect_code 200 "http://127.0.0.1:$PORT/blog/bem-vindo-ao-seedpress"
expect_code 200 "http://127.0.0.1:$PORT/style.css"
expect_code 404 "http://127.0.0.1:$PORT/pages/nao-existe"
expect_code 303 "http://127.0.0.1:$PORT/admin"
expect_code 200 "http://127.0.0.1:$PORT/login"

login "$WORK/admin.jar" admin@example.test seedpress-smoke-pass
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin"
csrf=$(csrf_of "$WORK/admin.jar")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'id=0' \
  --data-urlencode 'slug=equipe' --data-urlencode 'title=Equipe' \
  --data-urlencode 'published=1' \
  --data-urlencode $'body=## Nossa equipe\n\nEquipe **dedicada** a projetos.\n\n- Estratégia\n- Design'
expect_code 200 "http://127.0.0.1:$PORT/pages/equipe"
grep -q '<h2>Nossa equipe</h2>' "$WORK/body" && grep -q '<strong>dedicada</strong>' "$WORK/body" && grep -q '<li>Estratégia</li>' "$WORK/body" || fail "markdown not rendered public"
grep -q '<script src="/admin-editor.js" defer></script>' <(curl -s -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/pages/edit?id=1") || fail "wysiwyg editor missing"
grep -q '<textarea id="body-input" name="body" hidden>' <(curl -s -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/pages/edit?id=1") || fail "markdown source field missing"
expect_code 200 "http://127.0.0.1:$PORT/admin-editor.js"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'site_name=SeedPress Teste' \
  --data-urlencode 'tagline=Modelo' --data-urlencode 'theme_color=#0f766e' \
  --data-urlencode 'hero_title=Hero' --data-urlencode 'hero_text=Texto' \
  --data-urlencode 'footer_text=Rodape' --data-urlencode 'blog_title=Noticias'
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'SeedPress Teste' "$WORK/body" && grep -q -- '--brand: #0f766e' "$WORK/body" || fail "settings not applied"

login "$WORK/editor.jar" editor@example.test seedpress-smoke-pass
expect_code 200 -b "$WORK/editor.jar" "http://127.0.0.1:$PORT/admin"
expect_code 403 -b "$WORK/editor.jar" "http://127.0.0.1:$PORT/admin/settings"
ecsrf=$(csrf_of "$WORK/editor.jar")
expect_code 403 -b "$WORK/editor.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$ecsrf" --data-urlencode 'site_name=X' \
  --data-urlencode 'tagline=x' --data-urlencode 'theme_color=#111111' \
  --data-urlencode 'hero_title=x' --data-urlencode 'hero_text=x' \
  --data-urlencode 'footer_text=x' --data-urlencode 'blog_title=x'
expect_code 303 -b "$WORK/editor.jar" -X POST "http://127.0.0.1:$PORT/admin/posts" \
  --data-urlencode "csrf=$ecsrf" --data-urlencode 'id=0' \
  --data-urlencode 'slug=artigo-editor' --data-urlencode 'title=<script>x</script>' \
  --data-urlencode 'excerpt=Resumo' --data-urlencode 'published=1' \
  --data-urlencode 'body=Texto seguro'
expect_code 200 "http://127.0.0.1:$PORT/blog/artigo-editor"
grep -q '&lt;script&gt;x&lt;/script&gt;' "$WORK/body" && ! grep -q '<script>x</script>' "$WORK/body" || fail "XSS escaping failed"
expect_code 403 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages" \
  --data-urlencode 'csrf=bad' --data-urlencode 'id=0' --data-urlencode 'slug=x' \
  --data-urlencode 'title=X' --data-urlencode 'body=x'

rows=$(podman exec "$PG" psql -U seedpress -d seedpress -tAc "select count(*) from seedpress_pages where slug = 'equipe'")
[ "$rows" = 1 ] || fail "page not persisted in database"
stored=$(podman exec "$PG" psql -U seedpress -d seedpress -tAc "select body from seedpress_pages where slug = 'equipe'")
printf '%s' "$stored" | grep -q '\*\*dedicada\*\*' || fail "markdown not stored in database"
{
  echo "seedpress-smoke-test $(date -Is) ok"
  echo "public pages/blog/style + login/CSRF + admin CRUD + settings + RBAC(editor denied settings) + XSS escaping + DB persistence"
} | tee "$ROOT/build/smoke-latest.txt"
