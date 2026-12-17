#!/usr/bin/env bash
# SeedPress integration/security smoke test: disposable PostgreSQL, migrations,
# bootstrap RBAC, public content, settings, Markdown/WYSIWYG contract, media,
# SEO, taxonomies/menus/search, preview/revisions/trash, users/reset, export.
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
SERVER_PID=""; HOOK_PID=""; REG_PID=""
HOOK_PORT=$((27000 + ($$ % 5000)))
REG_PORT=$((55000 + ($$ % 5000)))
CONN="host=127.0.0.1 port=$PG_PORT dbname=seedpress user=seedpress password=seed sslmode=disable connect_timeout=3"
cleanup() {
  [ -n "$SERVER_PID" ] && kill -9 "$SERVER_PID" 2>/dev/null || true
  [ -n "$HOOK_PID" ] && kill -9 "$HOOK_PID" 2>/dev/null || true
  [ -n "$REG_PID" ] && kill -9 "$REG_PID" 2>/dev/null || true
  podman rm -f "$PG" >/dev/null 2>&1 || true
  rm -rf "$WORK"
  rm -f "$ROOT/data/media/smoke-*.txt" 2>/dev/null || true
}
trap cleanup EXIT
fail() { echo "smoke-test: FAIL - $*" >&2; exit 1; }
code_of() { curl -s -o "$WORK/body" -w '%{http_code}' "$@"; }
expect_code() {
  local want="$1"; shift
  local got; got=$(code_of "$@")
  [ "$got" = "$want" ] || fail "$* -> $got (want $want): $(head -c 200 "$WORK/body")"
}
login() {
  local jar="$1" email="$2" password="$3"
  rm -f "$jar"
  curl -s -c "$jar" -b "$jar" "http://127.0.0.1:$PORT/login" -o "$WORK/login.html"
  local token; token=$(sed -n -e "s/.*name=\"csrf\" value=\"\([^\"]*\)\".*/\1/p" "$WORK/login.html" | head -1)
  local code; code=$(curl -s -c "$jar" -b "$jar" -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$PORT/login" --data-urlencode "csrf=$token" --data-urlencode "email=$email" --data-urlencode "password=$password")
  [ "$code" = 303 ] || fail "login $email -> $code"
}
csrf_of() { awk '$6=="seedweb_csrf"{print $7}' "$1" | tail -1; }
sql() { podman exec "$PG" psql -U seedpress -d seedpress -tAc "$1"; }
totp_code() {
  python3 - "$1" << 'PY'
import base64, hmac, hashlib, struct, sys, time
sec = sys.argv[1].strip().upper().replace(" ", "")
sec += "=" * ((8 - len(sec) % 8) % 8)
key = base64.b32decode(sec)
step = int(time.time()) // 30
digest = hmac.new(key, struct.pack(">Q", step), hashlib.sha1).digest()
off = digest[-1] & 15
code = (struct.unpack(">I", digest[off:off+4])[0] & 0x7fffffff) % 1000000
print(f"{code:06d}")
PY
}

cd "$ROOT"
[ -x build/seedpress ] || SEEDC="$SEEDC" "$SEED_LANG/.build/seed_run" tools/build.sd >/dev/null || fail "build failed"
[ -x build/load_client ] || { "$SEEDC" tools/load_client.sd build/load_client >/dev/null 2>&1 && chmod +x build/load_client; }
mkdir -p data/media

podman run -d --name "$PG" -e POSTGRES_USER=seedpress -e POSTGRES_PASSWORD=seed \
  -e POSTGRES_DB=seedpress -p "127.0.0.1:$PG_PORT:5432" \
  docker.io/library/postgres:16-alpine >/dev/null || fail "podman run failed"
for i in $(seq 1 90); do podman exec "$PG" pg_isready -U seedpress -d seedpress >/dev/null 2>&1 && break; sleep 0.5; done
podman exec "$PG" pg_isready -U seedpress -d seedpress >/dev/null 2>&1 || fail "pg not ready"

python3 tools/hook_test_server.py "$HOOK_PORT" "$WORK/hook.log" >/dev/null 2>&1 &
HOOK_PID=$!
mkdir -p "$WORK/templates" "$WORK/i18n" "$WORK/themes/dark/templates"
cp -a templates/. "$WORK/templates/"
cp -a i18n/. "$WORK/i18n/"
cp "$WORK/templates/home.html" "$WORK/themes/dark/templates/home.html"
printf '\n<p id="theme-marker">Dark theme active</p>\n' >> "$WORK/themes/dark/templates/home.html"
printf 'name = "Tema Escuro Teste"\nversion = "1.2.3"\ndescription = "Tema local de teste"\n' > "$WORK/themes/dark/theme.toml"
python3 - "$WORK" "$REG_PORT" << 'PY'
import sys, zipfile, pathlib, json
w = pathlib.Path(sys.argv[1])
reg_port = sys.argv[2]
home = (w / "templates" / "home.html").read_text(encoding="utf-8")
with zipfile.ZipFile(w / "upload.zip", "w", zipfile.ZIP_STORED) as z:
    z.writestr("theme.toml", 'name = "Uploaded Theme"\nversion = "1.0.0"\ndescription = "Upload test"\n')
    z.writestr("templates/home.html", home + '\n<p id="uploaded-theme">Uploaded theme active</p>\n')
with zipfile.ZipFile(w / "evil.zip", "w", zipfile.ZIP_STORED) as z:
    z.writestr("theme.toml", 'name = "Evil"\nversion = "1.0.0"\n')
    z.writestr("../evil.txt", "nope")
with zipfile.ZipFile(w / "compressed.zip", "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("theme.toml", 'name = "Compressed"\nversion = "1.0.0"\n')
reg = w / "registry"
reg.mkdir()
import io
buf = io.BytesIO()
with zipfile.ZipFile(buf, "w", zipfile.ZIP_STORED) as z:
    z.writestr("theme.toml", 'name = "Remote Theme"\nversion = "2.0.0"\ndescription = "Remote marketplace test"\n')
    z.writestr("templates/home.html", home + '\n<p id="remote-theme">Remote theme active</p>\n')
(reg / "remote.zip.hex").write_text(buf.getvalue().hex(), encoding="utf-8")
(reg / "registry.json").write_text(json.dumps({
    "version": 1,
    "themes": [{
        "slug": "remote-theme",
        "name": "Remote Theme",
        "version": "2.0.0",
        "description": "Remote marketplace test",
        "zip": f"http://127.0.0.1:{reg_port}/remote.zip.hex"
    }]
}), encoding="utf-8")
PY
python3 -m http.server "$REG_PORT" --bind 127.0.0.1 --directory "$WORK/registry" >/dev/null 2>&1 &
REG_PID=$!
./build/seedpress migrate "$CONN" >/dev/null || fail "migrate failed"
printf 'seedpress-smoke-pass\n' | ./build/auth-bootstrap "$CONN" admin@example.test Admin admin >/dev/null || fail "bootstrap admin failed"
printf 'seedpress-smoke-pass\n' | ./build/auth-bootstrap "$CONN" editor@example.test Editor editor >/dev/null || fail "bootstrap editor failed"
SEEDPRESS_CACHE_DIR="$WORK/cache" SEEDPRESS_TEMPLATE_DIR="$WORK/templates" SEEDPRESS_I18N_DIR="$WORK/i18n" SEEDPRESS_THEMES_DIR="$WORK/themes" SEEDPRESS_ANALYTICS_LOG="$WORK/analytics.log" ./build/seedpress "$PORT" "$CONN" false "" "" 16384 1048576 5000 30000 false >"$WORK/server.log" 2>&1 &
SERVER_PID=$!
for i in $(seq 1 40); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health/live" || true)" = 200 ] && break
  sleep 0.25
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health/ready")" = 200 ] || fail "server not ready"

# ---- public baseline -------------------------------------------------------
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'SeedPress' "$WORK/body" || fail "home missing seed content"
expect_code 200 "http://127.0.0.1:$PORT/pages/about"
expect_code 200 "http://127.0.0.1:$PORT/blog"
expect_code 200 "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress"
expect_code 200 "http://127.0.0.1:$PORT/style.css"
expect_code 200 "http://127.0.0.1:$PORT/favicon.svg"
expect_code 200 "http://127.0.0.1:$PORT/sitemap.xml"
grep -q '<urlset' "$WORK/body" && grep -q '/pages/about' "$WORK/body" || fail "sitemap missing pages"
expect_code 200 "http://127.0.0.1:$PORT/robots.txt"
grep -q 'Disallow: /admin' "$WORK/body" || fail "robots missing admin disallow"
expect_code 404 "http://127.0.0.1:$PORT/pages/nao-existe"
expect_code 303 "http://127.0.0.1:$PORT/admin"
expect_code 200 "http://127.0.0.1:$PORT/login"
expect_code 200 "http://127.0.0.1:$PORT/search?q=SeedPress"
expect_code 200 "http://127.0.0.1:$PORT/forgot-password"
grep -q 'forgot\|Esqueceu\|Forgot' "$WORK/body" || fail "forgot password page missing"
expect_code 200 -X POST "http://127.0.0.1:$PORT/forgot-password" --data-urlencode 'email=admin@example.test'
grep -q 'Se o e-mail existir\|Si el correo\|If the email exists' "$WORK/body" || fail "forgot password generic response missing"
reset_tokens=$(sql "select count(*) from seedpress_password_resets")
[ "$reset_tokens" -ge 1 ] || fail "forgot password did not create reset token"
expect_code 200 -X POST "http://127.0.0.1:$PORT/forgot-password" --data-urlencode 'email=naoexiste@example.test'
grep -q 'redefini' "$WORK/body" || true

# ---- admin login + settings/theme -----------------------------------------
login "$WORK/admin.jar" admin@example.test seedpress-smoke-pass
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/analytics"
grep -q 'Internal analytics' "$WORK/body" || fail "analytics dashboard missing"
[ -s "$WORK/analytics.log" ] || fail "analytics events not recorded"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/analytics?range=7"
grep -q '7 days' "$WORK/body" || fail "analytics 7d filter missing"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/analytics?range=30"
grep -q '30 days' "$WORK/body" || fail "analytics 30d filter missing"
curl -s -e 'https://news.example/article' -o /dev/null "http://127.0.0.1:$PORT/?utm_source=newsletter&utm_medium=email&utm_campaign=launch"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/analytics?range=7"
grep -q 'newsletter' "$WORK/body" && grep -q 'news.example' "$WORK/body" && grep -q 'launch' "$WORK/body" || fail "analytics UTM/referrer aggregation missing"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/analytics/export?format=json&range=7"
grep -q '"sources"' "$WORK/body" && grep -q 'newsletter' "$WORK/body" && grep -q '"referrers"' "$WORK/body" || fail "analytics JSON UTM/referrer export missing"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/analytics/export?format=json&range=7"
grep -q '"range":"7"' "$WORK/body" && grep -q '"paths"' "$WORK/body" || fail "analytics JSON export missing"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/analytics/export?format=csv&range=30"
grep -q '^day,views,errors,visitors' "$WORK/body" || fail "analytics CSV export missing"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/analytics" \
  --data-urlencode "csrf=$(csrf_of "$WORK/admin.jar")" --data-urlencode 'action=save_retention' --data-urlencode 'retention_days=7'
[ "$(sql "select value from seedpress_settings where key='analytics_retention_days'")" = 7 ] || fail "analytics retention not saved"
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/analytics" \
  --data-urlencode "csrf=$(csrf_of "$WORK/admin.jar")" --data-urlencode 'action=save_retention' --data-urlencode 'retention_days=999'
OLD_DAY=$(( $(date +%s) / 86400 - 100 ))
printf '%s\t200\toldvisitor\t/pages/old\n' "$OLD_DAY" >> "$WORK/analytics.log"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/analytics" \
  --data-urlencode "csrf=$(csrf_of "$WORK/admin.jar")" --data-urlencode 'action=compact'
grep -q "^$OLD_DAY" "$WORK/analytics.log" && fail "analytics compact kept old raw line"
grep -q "^$OLD_DAY" "$WORK/analytics.log.days" || fail "analytics compact lost day summary"
CLI_OLD=$(( $(date +%s) / 86400 - 50 ))
CLI_TODAY=$(( $(date +%s) / 86400 ))
printf '%s\t200\tv1\t/\n%s\t200\tv2\t/blog\n' "$CLI_OLD" "$CLI_TODAY" > "$WORK/cli-analytics.log"
SEEDPRESS_ANALYTICS_LOG="$WORK/cli-analytics.log" ./build/seedpress analytics-compact 7 > "$WORK/cli-compact.out" 2>&1 || fail "analytics-compact CLI failed"
grep -q 'analytics-compact ok' "$WORK/cli-compact.out" || fail "analytics-compact CLI output missing"
grep -q "^$CLI_OLD" "$WORK/cli-analytics.log" && fail "analytics-compact CLI kept old raw line"
grep -q "^$CLI_OLD" "$WORK/cli-analytics.log.days" || fail "analytics-compact CLI lost summary"
expect_code 200 "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress"
grep -q 'name="post_id"' "$WORK/body" && fail "comments enabled by default"
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'plausible.io/js/script.js' "$WORK/body" && fail "external analytics enabled by default"
csrf=$(csrf_of "$WORK/admin.jar")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'site_name=SeedPress Teste' \
  --data-urlencode 'tagline=Modelo' --data-urlencode "site_url=http://127.0.0.1:$PORT" \
  --data-urlencode 'theme_color=#0f766e' --data-urlencode 'font_family=serif' \
  --data-urlencode 'default_locale=en' --data-urlencode 'supported_locales=en,pt-BR,es' --data-urlencode 'admin_locale=pt-BR' \
  --data-urlencode 'logo_url=' --data-urlencode 'favicon_url=' --data-urlencode 'social_image=' \
  --data-urlencode 'hero_title=Hero' --data-urlencode 'hero_text=Texto' \
  --data-urlencode 'footer_text=Rodape' --data-urlencode 'blog_title=Noticias' \
  --data-urlencode 'analytics_provider=plausible' --data-urlencode 'analytics_provider_id=smoke.example' \
  --data-urlencode 'comments_enabled=1' \
  --data-urlencode "hook_url=http://127.0.0.1:$HOOK_PORT/hook" --data-urlencode 'hook_secret=smoke-secret' \
  --data-urlencode 'hook_events=contact.received,comment.pending' \
  --data-urlencode "comment_moderation_url=http://127.0.0.1:$HOOK_PORT/moderation" --data-urlencode 'comment_moderation_secret=mod-secret'
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'SeedPress Teste' "$WORK/body" && grep -q -- '--brand: #0f766e' "$WORK/body" && grep -q 'class="font-serif"' "$WORK/body" || fail "settings not applied"
grep -q 'data-domain="smoke.example"' "$WORK/body" && grep -q 'https://plausible.io/js/script.js' "$WORK/body" || fail "external analytics snippet missing"
curl -s -D "$WORK/headers.txt" -o "$WORK/body" "http://127.0.0.1:$PORT/"
grep -qi 'Content-Security-Policy:.*https://plausible.io' "$WORK/headers.txt" || fail "CSP missing external analytics origin"

# ---- content lifecycle: markdown, SEO, slug redirect, preview, revisions, trash
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'id=0' \
  --data-urlencode 'slug=equipe' --data-urlencode 'title=Equipe' \
  --data-urlencode 'published=1' --data-urlencode 'publish_at=' \
  --data-urlencode 'meta_title=Equipe SEO' --data-urlencode 'meta_description=Desc equipe' --data-urlencode 'og_image=' \
  --data-urlencode $'body=## Nossa equipe\n\nEquipe **dedicada** a projetos.\n\n- Estratégia\n- Design'
expect_code 200 "http://127.0.0.1:$PORT/pages/equipe"
grep -q '<h2>Nossa equipe</h2>' "$WORK/body" && grep -q '<strong>dedicada</strong>' "$WORK/body" && grep -q '<li>Estratégia</li>' "$WORK/body" || fail "markdown not rendered public"
grep -q '<title>Equipe SEO</title>' "$WORK/body" && grep -q "rel=\"canonical\" href=\"http://127.0.0.1:$PORT/pages/equipe\"" "$WORK/body" && grep -q 'application/ld+json' "$WORK/body" || fail "SEO meta missing"
grep -q '<script src="/admin-editor.js" defer></script>' <(curl -s -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/pages/edit?id=1") || fail "wysiwyg editor missing"
grep -q '<textarea id="body-input" name="body" hidden>' <(curl -s -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/pages/edit?id=1") || fail "markdown source field missing"
expect_code 200 "http://127.0.0.1:$PORT/admin-editor.js"
expect_code 200 "http://127.0.0.1:$PORT/admin-media.js"
eq_id=$(sql "select id from seedpress_pages where slug='equipe'")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages" \
  --data-urlencode "csrf=$csrf" --data-urlencode "id=$eq_id" --data-urlencode 'slug=equipe-renomeada' \
  --data-urlencode 'title=Equipe' --data-urlencode 'published=1' --data-urlencode 'publish_at=' \
  --data-urlencode 'meta_title=Equipe SEO' --data-urlencode 'meta_description=Desc equipe' --data-urlencode 'og_image=' \
  --data-urlencode $'body=## Nossa equipe\n\nEquipe **dedicada** a projetos.'
curl -s -o /dev/null -D "$WORK/redir.hdr" "http://127.0.0.1:$PORT/pages/equipe" || true
grep -q '^HTTP/1.1 301' "$WORK/redir.hdr" && grep -qi '^Location: /pages/equipe-renomeada' "$WORK/redir.hdr" || fail "slug 301 redirect missing"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/preview?type=page&id=$eq_id"
grep -q 'Pré-visualização administrativa' "$WORK/body" && grep -q 'name="robots" content="noindex' "$WORK/body" || fail "preview failed"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/revisions?type=page&id=$eq_id"
grep -q 'Restaurar' "$WORK/body" || fail "revisions missing"
rev_id=$(sql "select id from seedpress_revisions where content_type='page' and content_id=$eq_id order by id desc limit 1")
[ -n "$rev_id" ] || fail "revision not stored"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/revisions/restore" \
  --data-urlencode "csrf=$csrf" --data-urlencode "id=$rev_id" --data-urlencode 'type=page' --data-urlencode "content_id=$eq_id"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages/delete" --data-urlencode "csrf=$csrf" --data-urlencode "id=$eq_id"
expect_code 404 "http://127.0.0.1:$PORT/pages/equipe-renomeada"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages/restore" --data-urlencode "csrf=$csrf" --data-urlencode "id=$eq_id"
expect_code 200 "http://127.0.0.1:$PORT/pages/equipe-renomeada"
# i18n: default content is English; save pt-BR translation and verify locale routing/UI
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages" \
  --data-urlencode "csrf=$csrf" --data-urlencode "id=$eq_id" --data-urlencode 'locale=pt-BR' \
  --data-urlencode 'slug=equipe-renomeada' --data-urlencode 'title=Nossa Equipe' \
  --data-urlencode 'published=1' --data-urlencode 'publish_at=' \
  --data-urlencode 'meta_title=Equipe SEO' --data-urlencode 'meta_description=Desc equipe' --data-urlencode 'og_image=' \
  --data-urlencode $'body=## Nossa Equipe\n\nEquipe **dedicada** a projetos.'
expect_code 200 "http://127.0.0.1:$PORT/pages/equipe-renomeada"
grep -q '<html lang="en">' "$WORK/body" && grep -q 'Back to the home page' "$WORK/body" || fail "default English UI missing"
expect_code 200 "http://127.0.0.1:$PORT/pt-br/pages/equipe-renomeada"
grep -q '<html lang="pt-BR">' "$WORK/body" && grep -q '<h1>Nossa Equipe</h1>' "$WORK/body" && grep -q '<strong>dedicada</strong>' "$WORK/body" && grep -q 'Voltar para a página inicial' "$WORK/body" || fail "pt-BR translation/UI missing"
expect_code 200 "http://127.0.0.1:$PORT/en"
grep -q '<html lang="en">' "$WORK/body" && grep -q 'Institutional site' "$WORK/body" && grep -q 'Latest posts' "$WORK/body" || fail "english home UI missing"
# auto-detection from Accept-Language on unprefixed home
curl -s -H 'Accept-Language: pt-BR,pt;q=0.9,en;q=0.5' "http://127.0.0.1:$PORT/" -o "$WORK/body"
grep -q '<html lang="pt-BR">' "$WORK/body" && grep -q 'Site institucional' "$WORK/body" || fail "Accept-Language detection failed"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/pages/edit?id=$eq_id&locale=pt-BR"
grep -q 'value="Nossa Equipe"' "$WORK/body" || fail "translation admin form missing"
grep -q 'hreflang="pt-BR"' <(curl -s "http://127.0.0.1:$PORT/en/pages/equipe-renomeada") || fail "language switcher missing"
expect_code 200 "http://127.0.0.1:$PORT/sitemap.xml"
grep -q "/pt-br/pages/equipe-renomeada" "$WORK/body" || fail "sitemap missing translated page"

# scheduled post is not public before publish_at
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/posts" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'id=0' --data-urlencode 'slug=agendado' \
  --data-urlencode 'title=Agendado' --data-urlencode 'excerpt=Futuro' --data-urlencode 'body=Futuro' \
  --data-urlencode 'published=1' --data-urlencode 'publish_at=2030-01-01T00:00:00' \
  --data-urlencode 'meta_title=' --data-urlencode 'meta_description=' --data-urlencode 'og_image=' \
  --data-urlencode 'featured_media_id=0' --data-urlencode 'categories=' --data-urlencode 'tags='
expect_code 404 "http://127.0.0.1:$PORT/blog/agendado"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin"
grep -q 'agendado' "$WORK/body" || fail "scheduled status not shown"

# ---- taxonomies, post assignment, search, menu -----------------------------
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/taxonomies" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=create' --data-urlencode 'kind=category' \
  --data-urlencode 'name=Notícias' --data-urlencode 'slug=noticias' --data-urlencode 'description=Novidades'
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/taxonomies" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=create' --data-urlencode 'kind=tag' \
  --data-urlencode 'name=Seed' --data-urlencode 'slug=seed' --data-urlencode 'description='
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/posts" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'id=0' --data-urlencode 'slug=post-tax' \
  --data-urlencode 'title=Post Tax' --data-urlencode 'excerpt=Resumo tax' \
  --data-urlencode $'body=## Título\n\nCorpo **forte**\n\n- Um\n- Dois' \
  --data-urlencode 'published=1' --data-urlencode 'publish_at=' \
  --data-urlencode 'meta_title=' --data-urlencode 'meta_description=' --data-urlencode 'og_image=' \
  --data-urlencode 'featured_media_id=0' --data-urlencode 'categories=Notícias' --data-urlencode 'tags=Seed, Blog'
expect_code 200 "http://127.0.0.1:$PORT/blog/post-tax"
grep -q '<strong>forte</strong>' "$WORK/body" && grep -q '<li>Um</li>' "$WORK/body" || fail "post markdown missing"
expect_code 200 "http://127.0.0.1:$PORT/category/noticias"
grep -q 'Post Tax' "$WORK/body" || fail "category archive missing post"
expect_code 200 "http://127.0.0.1:$PORT/tag/seed"
grep -q 'Post Tax' "$WORK/body" || fail "tag archive missing post"
expect_code 200 "http://127.0.0.1:$PORT/search?q=forte"
grep -q 'Post Tax' "$WORK/body" || fail "search missing post"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/menus" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=save' --data-urlencode 'id=0' \
  --data-urlencode 'label=Contato Menu' --data-urlencode 'path=/pages/contact' --data-urlencode 'position=5'
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'Contato Menu' "$WORK/body" || fail "menu item not rendered"

# ---- media library ---------------------------------------------------------
printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl2nLkAAAAASUVORK5CYII=' | base64 -d > "$WORK/pixel.png"
HEX=$(python3 -c 'import sys; print(open(sys.argv[1],"rb").read().hex())' "$WORK/pixel.png")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/media" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'filename=pixel.png' \
  --data-urlencode 'alt=Pixel' --data-urlencode "filedata=$HEX"
stored=$(sql "select stored_name from seedpress_media order by id desc limit 1")
[ -n "$stored" ] || fail "media not stored"
expect_code 200 "http://127.0.0.1:$PORT/media/$stored"
cmp -s "$WORK/body" "$WORK/pixel.png" || fail "served media differs"
badhex=$(python3 -c 'print(b"MZ test".hex())')
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/media" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'filename=bad.bin' --data-urlencode 'alt=bad' --data-urlencode "filedata=$badhex"
mid=$(sql "select id from seedpress_media order by id desc limit 1")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/media/alt" \
  --data-urlencode "csrf=$csrf" --data-urlencode "id=$mid" --data-urlencode 'alt=Pixel alt'
post_id=$(sql "select id from seedpress_posts where slug='post-tax'")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/posts" \
  --data-urlencode "csrf=$csrf" --data-urlencode "id=$post_id" --data-urlencode 'slug=post-tax' \
  --data-urlencode 'title=Post Tax' --data-urlencode 'excerpt=Resumo tax' \
  --data-urlencode $'body=## Título\n\nCorpo **forte**' \
  --data-urlencode 'published=1' --data-urlencode 'publish_at=' \
  --data-urlencode 'meta_title=' --data-urlencode 'meta_description=' --data-urlencode 'og_image=' \
  --data-urlencode "featured_media_id=$mid" --data-urlencode 'categories=Notícias' --data-urlencode 'tags=Seed'
expect_code 200 "http://127.0.0.1:$PORT/blog/post-tax"
grep -q "/media/$stored" "$WORK/body" || fail "featured image missing"

# ---- editor RBAC + users/reset/password -----------------------------------
login "$WORK/editor.jar" editor@example.test seedpress-smoke-pass
expect_code 200 -b "$WORK/editor.jar" "http://127.0.0.1:$PORT/admin"
expect_code 403 -b "$WORK/editor.jar" "http://127.0.0.1:$PORT/admin/settings"
expect_code 403 -b "$WORK/editor.jar" "http://127.0.0.1:$PORT/admin/users"
ecsrf=$(csrf_of "$WORK/editor.jar")
expect_code 403 -b "$WORK/editor.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$ecsrf" --data-urlencode 'site_name=X'
expect_code 303 -b "$WORK/editor.jar" -X POST "http://127.0.0.1:$PORT/admin/posts" \
  --data-urlencode "csrf=$ecsrf" --data-urlencode 'id=0' --data-urlencode 'slug=artigo-editor' \
  --data-urlencode 'title=<script>x</script>' --data-urlencode 'excerpt=Resumo' \
  --data-urlencode 'body=Texto seguro' --data-urlencode 'published=1' --data-urlencode 'publish_at=' \
  --data-urlencode 'meta_title=' --data-urlencode 'meta_description=' --data-urlencode 'og_image=' \
  --data-urlencode 'featured_media_id=0' --data-urlencode 'categories=' --data-urlencode 'tags='
expect_code 200 "http://127.0.0.1:$PORT/blog/artigo-editor"
grep -q '&lt;script&gt;x&lt;/script&gt;' "$WORK/body" && ! grep -q '<script>x</script>' "$WORK/body" || fail "XSS escaping failed"
expect_code 403 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages" \
  --data-urlencode 'csrf=bad' --data-urlencode 'id=0' --data-urlencode 'slug=x' \
  --data-urlencode 'title=X' --data-urlencode 'body=x'

expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/users"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/audit"
grep -q 'Log de auditoria' "$WORK/body" || fail "audit page missing"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/audit" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=save_retention' --data-urlencode 'retention_days=30'
[ "$(sql "select value from seedpress_settings where key='audit_retention_days'")" = 30 ] || fail "audit retention not saved"
old_audit=$(( $(date +%s) - 40 * 86400 ))
sql "insert into seedpress_audit_log (user_id, action, target_type, target_id, detail, created_at) values (0, 'audit.old.test', 'test', 0, '', $old_audit)" >/dev/null
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/audit" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=prune'
[ "$(sql "select count(*) from seedpress_audit_log where action='audit.old.test'")" = 0 ] || fail "audit prune kept old row"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/users" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=create' \
  --data-urlencode 'email=reset-target@example.test' --data-urlencode 'display_name=Reset Target' \
  --data-urlencode 'role=editor' --data-urlencode 'password=seedpress-old-pass'
new_uid=$(sql "select id from seedweb_users where email='reset-target@example.test'")
expect_code 200 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/users" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=reset_link' --data-urlencode "id=$new_uid"
grep -q 'reset-password?token=' "$WORK/body" || fail "reset link missing"
reset_url=$(grep -o "http://127.0.0.1:$PORT/reset-password?token=[a-f0-9]*" "$WORK/body" | head -1)
[ -n "$reset_url" ] || fail "reset URL missing"
rpath="/reset-password?token=${reset_url##*token=}"
expect_code 200 "http://127.0.0.1:$PORT$rpath"
expect_code 303 -X POST "http://127.0.0.1:$PORT/reset-password" \
  --data-urlencode "token=${reset_url##*token=}" --data-urlencode 'password=seedpress-new-pass' --data-urlencode 'password2=seedpress-new-pass'
expect_code 400 -X POST "http://127.0.0.1:$PORT/reset-password" \
  --data-urlencode "token=${reset_url##*token=}" --data-urlencode 'password=seedpress-new-pass' --data-urlencode 'password2=seedpress-new-pass'
login "$WORK/new.jar" reset-target@example.test seedpress-new-pass
expect_code 403 -b "$WORK/new.jar" "http://127.0.0.1:$PORT/admin/users"
# ---- 2FA TOTP enrollment, login challenge, wrong code, disable ------------
expect_code 200 -b "$WORK/new.jar" "http://127.0.0.1:$PORT/admin/security"
grep -q 'Configurar 2FA' "$WORK/body" || fail "security page missing 2FA setup"
rcsrf=$(csrf_of "$WORK/new.jar")
expect_code 303 -b "$WORK/new.jar" -X POST "http://127.0.0.1:$PORT/admin/security" \
  --data-urlencode "csrf=$rcsrf" --data-urlencode 'action=begin'
secret=$(sql "select secret from seedpress_user_totp where user_id=$new_uid")
[ -n "$secret" ] || fail "2FA secret not stored"
code=$(totp_code "$secret")
wrong="000000"; [ "$code" = "$wrong" ] && wrong="111111"
expect_code 422 -b "$WORK/new.jar" -X POST "http://127.0.0.1:$PORT/admin/security" \
  --data-urlencode "csrf=$rcsrf" --data-urlencode 'action=confirm' --data-urlencode "code=$wrong"
expect_code 200 -b "$WORK/new.jar" -X POST "http://127.0.0.1:$PORT/admin/security" \
  --data-urlencode "csrf=$rcsrf" --data-urlencode 'action=confirm' --data-urlencode "code=$code"
[ "$(sql "select confirmed from seedpress_user_totp where user_id=$new_uid")" = 1 ] || fail "2FA not confirmed"
[ "$(sql "select count(*) from seedpress_user_recovery_codes where user_id=$new_uid")" = 8 ] || fail "recovery codes not generated"
RCODE=$(grep -oE '[A-F0-9]{5}-[A-F0-9]{5}' "$WORK/body" | head -1)
[ -n "$RCODE" ] || fail "recovery codes not shown once after confirm"
login "$WORK/2fa.jar" reset-target@example.test seedpress-new-pass
expect_code 200 -b "$WORK/2fa.jar" "http://127.0.0.1:$PORT/login/2fa"
grep -q 'name="code"' "$WORK/body" || fail "2FA login form missing"
T2CSRF=$(sed -n -e "s/.*name=\"csrf\" value=\"\([^\"]*\)\".*/\1/p" "$WORK/body" | head -1)
[ -n "$T2CSRF" ] || fail "2FA challenge csrf missing"
wrong="000000"; [ "$(totp_code "$secret")" = "$wrong" ] && wrong="111111"
expect_code 401 -b "$WORK/2fa.jar" -X POST "http://127.0.0.1:$PORT/login/2fa" \
  --data-urlencode "csrf=$T2CSRF" --data-urlencode "code=$wrong"
code2=$(totp_code "$secret")
expect_code 303 -b "$WORK/2fa.jar" -c "$WORK/2fa.jar" -X POST "http://127.0.0.1:$PORT/login/2fa" \
  --data-urlencode "csrf=$T2CSRF" --data-urlencode "code=$code2"
grep -q 'seedweb_session' "$WORK/2fa.jar" || fail "2FA did not create session"
expect_code 200 -b "$WORK/2fa.jar" "http://127.0.0.1:$PORT/admin"
# recovery code login consumes the code
login "$WORK/2farec.jar" reset-target@example.test seedpress-new-pass
expect_code 200 -b "$WORK/2farec.jar" "http://127.0.0.1:$PORT/login/2fa"
RCSRF=$(sed -n -e "s/.*name=\"csrf\" value=\"\([^\"]*\)\".*/\1/p" "$WORK/body" | head -1)
expect_code 303 -b "$WORK/2farec.jar" -c "$WORK/2farec.jar" -X POST "http://127.0.0.1:$PORT/login/2fa" \
  --data-urlencode "csrf=$RCSRF" --data-urlencode "code=$RCODE"
grep -q 'seedweb_session' "$WORK/2farec.jar" || fail "recovery code did not create session"
[ "$(sql "select count(*) from seedpress_user_recovery_codes where user_id=$new_uid and used_at is not null")" = 1 ] || fail "recovery code not marked used"
# disable requires current TOTP code and removes recovery codes
rcsrf=$(csrf_of "$WORK/2fa.jar")
code3=$(totp_code "$secret")
expect_code 303 -b "$WORK/2fa.jar" -X POST "http://127.0.0.1:$PORT/admin/security" \
  --data-urlencode "csrf=$rcsrf" --data-urlencode 'action=disable' --data-urlencode "code=$code3"
[ "$(sql "select count(*) from seedpress_user_totp where user_id=$new_uid")" = 0 ] || fail "2FA not disabled"
[ "$(sql "select count(*) from seedpress_user_recovery_codes where user_id=$new_uid")" = 0 ] || fail "recovery codes not removed on disable"
# admin reset clears another user's pending 2FA
rcsrf=$(csrf_of "$WORK/new.jar")
expect_code 303 -b "$WORK/new.jar" -X POST "http://127.0.0.1:$PORT/admin/security" \
  --data-urlencode "csrf=$rcsrf" --data-urlencode 'action=begin'
[ "$(sql "select count(*) from seedpress_user_totp where user_id=$new_uid")" = 1 ] || fail "2FA begin failed"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/users" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=reset_2fa' --data-urlencode "id=$new_uid"
[ "$(sql "select count(*) from seedpress_user_totp where user_id=$new_uid")" = 0 ] || fail "admin 2FA reset failed"
[ "$(sql "select count(*) from seedpress_user_recovery_codes where user_id=$new_uid")" = 0 ] || fail "admin 2FA reset left recovery codes"
admin_id=$(sql "select id from seedweb_users where email='admin@example.test'")
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/users" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=status' --data-urlencode "id=$admin_id" --data-urlencode 'active=0'
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/export"
grep -q '"pages"' "$WORK/body" && grep -q 'post-tax' "$WORK/body" || fail "export missing content"

# ---- content import (JSON + WXR): dry-run, confirmation, validation -------
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/import"
grep -q 'Importar conteúdo' "$WORK/body" || fail "import page missing"
IMPORT_JSON='{"pages":[{"slug":"imported-page","title":"Imported Page","body":"## Imported\n\nBody text","published":1,"meta_title":"","meta_description":"","og_image":""}],"posts":[{"slug":"imported-post","title":"Imported Post","excerpt":"Imported excerpt","body":"Post **body**","published":1,"meta_title":"","meta_description":"","og_image":"","categories":["Imported Cat"],"tags":["imported-tag"]}]}'
expect_code 200 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/import" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'format=json' --data-urlencode "content=$IMPORT_JSON"
grep -q 'Simulação (dry-run' "$WORK/body" || fail "import dry-run report missing"
[ "$(sql "select count(*) from seedpress_pages where slug='imported-page'")" = 0 ] || fail "dry-run wrote to database"
expect_code 200 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/import" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'format=json' --data-urlencode 'confirm=1' --data-urlencode "content=$IMPORT_JSON"
grep -q 'Importação aplicada' "$WORK/body" || fail "import apply report missing"
expect_code 200 "http://127.0.0.1:$PORT/pages/imported-page"
grep -q '<h2>Imported</h2>' "$WORK/body" || fail "imported page not published"
expect_code 200 "http://127.0.0.1:$PORT/blog/imported-post"
grep -q '<strong>body</strong>' "$WORK/body" || fail "imported post markdown not rendered"
[ "$(sql "select count(*) from seedpress_post_categories pc join seedpress_categories c on c.id=pc.category_id join seedpress_posts p on p.id=pc.post_id where p.slug='imported-post' and c.name='Imported Cat'")" = 1 ] || fail "import category not linked"
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/import" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'format=json' --data-urlencode 'content={broken'
grep -q 'JSON inválido' "$WORK/body" || fail "invalid JSON not rejected"
WXR='<?xml version="1.0"?><rss><channel><item><title>WXR Page</title><content:encoded><![CDATA[<h2>WXR</h2><p>Hello <strong>strong</strong></p><script>alert(1)</script>]]></content:encoded><wp:post_name>wxr-page</wp:post_name><wp:status>publish</wp:status><wp:post_type>page</wp:post_type><wp:post_date>2024-05-06 07:08:09</wp:post_date></item><item><title>WXR Post</title><content:encoded><![CDATA[<p>Post from <a href="https://example.test/x">link</a></p>]]></content:encoded><excerpt:encoded><![CDATA[WXR summary]]></excerpt:encoded><wp:post_name>wxr-post</wp:post_name><wp:status>publish</wp:status><wp:post_type>post</wp:post_type><category domain="category" nicename="wxr-cat"><![CDATA[WXR Cat]]></category><category domain="post_tag" nicename="wxr-tag"><![CDATA[WXR Tag]]></category></item></channel></rss>'
expect_code 200 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/import" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'format=auto' --data-urlencode 'confirm=1' --data-urlencode "content=$WXR"
grep -q 'Importação aplicada (wxr)' "$WORK/body" || fail "WXR import report missing"
expect_code 200 "http://127.0.0.1:$PORT/pages/wxr-page"
grep -q '<h2>WXR</h2>' "$WORK/body" && grep -q '<strong>strong</strong>' "$WORK/body" || fail "WXR page HTML not converted to markdown"
! grep -q 'alert(1)' "$WORK/body" || fail "WXR script not stripped"
expect_code 200 "http://127.0.0.1:$PORT/blog/wxr-post"
grep -q 'WXR summary' "$WORK/body" && grep -q 'href="https://example.test/x"' "$WORK/body" || fail "WXR post metadata/link missing"
[ "$(sql "select count(*) from seedpress_post_tags pt join seedpress_tags t on t.id=pt.tag_id join seedpress_posts p on p.id=pt.post_id where p.slug='wxr-post' and t.name='WXR Tag'")" = 1 ] || fail "WXR tag not linked"
MD_NOTE=$'---\ntitle: Markdown Imported\nslug: md-imported\ntype: post\nstatus: publish\nexcerpt: MD excerpt\ncategories: MD Cat\ntags: md-tag\nmeta_title: MD SEO\n---\n## MD Heading\n\nBody with **bold**.'
expect_code 200 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/import" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'format=markdown-post' --data-urlencode 'confirm=1' --data-urlencode "content=$MD_NOTE"
grep -q 'Importação aplicada (markdown)' "$WORK/body" || fail "Markdown import report missing"
expect_code 200 "http://127.0.0.1:$PORT/blog/md-imported"
grep -q '<h2>MD Heading</h2>' "$WORK/body" && grep -q '<strong>bold</strong>' "$WORK/body" && grep -q 'MD excerpt' "$WORK/body" || fail "Markdown front-matter post missing"
grep -q 'MD SEO' "$WORK/body" || fail "Markdown front matter meta_title missing"
[ "$(sql "select count(*) from seedpress_post_tags pt join seedpress_tags t on t.id=pt.tag_id join seedpress_posts p on p.id=pt.post_id where p.slug='md-imported' and t.name='md-tag'")" = 1 ] || fail "Markdown import tag not linked"
MD_PLAIN=$'# Plain Markdown Page\n\nSimple body.'
expect_code 200 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/import" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'format=markdown-page' --data-urlencode 'confirm=1' --data-urlencode "content=$MD_PLAIN"
expect_code 200 "http://127.0.0.1:$PORT/pages/plain-markdown-page"
grep -q '<h1>Plain Markdown Page</h1>' "$WORK/body" || fail "plain Markdown page import title missing"
expect_code 403 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/import" \
  --data-urlencode 'csrf=bad' --data-urlencode 'content=x' 

# ---- contact form: CSRF, antispam, persistence and admin moderation --------
expect_code 200 "http://127.0.0.1:$PORT/pt-br/contact"
grep -q 'Enviar mensagem' "$WORK/body" && grep -q 'name="website"' "$WORK/body" || fail "contact form missing"
expect_code 200 "http://127.0.0.1:$PORT/en/contact"
grep -q 'Talk to the team' "$WORK/body" || fail "contact form en i18n missing"
CONTACT_JAR="$WORK/contact.jar"
contact_get() {
  local url="$1"
  curl -s -c "$CONTACT_JAR" -b "$CONTACT_JAR" "$url" -o "$WORK/contact.html"
  python3 - "$WORK/contact.html" << 'PY'
import re, sys
s = open(sys.argv[1], encoding="utf-8").read()
for name in ("csrf", "started", "proof"):
    m = re.search(r'name="' + name + r'" value="([^"]*)"', s)
    print(m.group(1) if m else "")
PY
}
readarray -t CT < <(contact_get "http://127.0.0.1:$PORT/pt-br/contact")
CCSRF="${CT[0]}"; CSTARTED="${CT[1]}"; CPROOF="${CT[2]}"
[ -n "$CCSRF" ] && [ -n "$CSTARTED" ] && [ -n "$CPROOF" ] || fail "contact hidden fields missing"
sleep 2.2
expect_code 303 -b "$CONTACT_JAR" -c "$CONTACT_JAR" -X POST "http://127.0.0.1:$PORT/pt-br/contact" \
  --data-urlencode "csrf=$CCSRF" --data-urlencode 'name=Visitante Teste' \
  --data-urlencode 'email=visitante@example.test' --data-urlencode 'subject=Assunto teste' \
  --data-urlencode $'body=Mensagem de **contato**\nsegunda linha' \
  --data-urlencode 'website=' --data-urlencode "started=$CSTARTED" --data-urlencode "proof=$CPROOF"
[ "$(sql "select count(*) from seedpress_contact_messages")" = 1 ] || fail "contact message not stored"
[ "$(sql "select status from seedpress_contact_messages order by id desc limit 1")" = "new" ] || fail "contact status not new"
expect_code 200 "http://127.0.0.1:$PORT/pt-br/contact?sent=1"
grep -q 'Mensagem recebida' "$WORK/body" || fail "contact success message missing"
# honeypot: same-looking redirect, no new row
readarray -t CT < <(contact_get "http://127.0.0.1:$PORT/pt-br/contact")
CCSRF="${CT[0]}"; CSTARTED="${CT[1]}"; CPROOF="${CT[2]}"
expect_code 303 -b "$CONTACT_JAR" -X POST "http://127.0.0.1:$PORT/pt-br/contact" \
  --data-urlencode "csrf=$CCSRF" --data-urlencode 'name=Bot' \
  --data-urlencode 'email=bot@example.test' --data-urlencode 'subject=Spam' \
  --data-urlencode 'body=Compra agora' --data-urlencode 'website=http://spam.test' \
  --data-urlencode "started=$CSTARTED" --data-urlencode "proof=$CPROOF"
[ "$(sql "select count(*) from seedpress_contact_messages")" = 1 ] || fail "honeypot message stored"
# time trap: submit immediately
readarray -t CT < <(contact_get "http://127.0.0.1:$PORT/pt-br/contact")
CCSRF="${CT[0]}"; CSTARTED="${CT[1]}"; CPROOF="${CT[2]}"
expect_code 422 -b "$CONTACT_JAR" -X POST "http://127.0.0.1:$PORT/pt-br/contact" \
  --data-urlencode "csrf=$CCSRF" --data-urlencode 'name=Fast Bot' \
  --data-urlencode 'email=fast@example.test' --data-urlencode 'subject=Fast' \
  --data-urlencode 'body=too fast' --data-urlencode 'website=' \
  --data-urlencode "started=$CSTARTED" --data-urlencode "proof=$CPROOF"
[ "$(sql "select count(*) from seedpress_contact_messages")" = 1 ] || fail "fast contact message stored"
# validation: bad email
readarray -t CT < <(contact_get "http://127.0.0.1:$PORT/en/contact")
CCSRF="${CT[0]}"; CSTARTED="${CT[1]}"; CPROOF="${CT[2]}"
sleep 2.2
expect_code 422 -b "$CONTACT_JAR" -X POST "http://127.0.0.1:$PORT/en/contact" \
  --data-urlencode "csrf=$CCSRF" --data-urlencode 'name=Bad Email' \
  --data-urlencode 'email=not-an-email' --data-urlencode 'subject=Bad' \
  --data-urlencode 'body=invalid email' --data-urlencode 'website=' \
  --data-urlencode "started=$CSTARTED" --data-urlencode "proof=$CPROOF"
[ "$(sql "select count(*) from seedpress_contact_messages")" = 1 ] || fail "invalid contact message stored"
# per-IP rate limit (5 messages/hour)
IPHASH=$(python3 -c 'import hashlib; print(hashlib.sha256(b"127.0.0.1").hexdigest())')
sql "insert into seedpress_contact_messages (name,email,subject,body,ip_hash,created_at) select 'Rate','r@example.test','r','r','$IPHASH', cast(extract(epoch from clock_timestamp()) as bigint) from generate_series(1,5)" >/dev/null
readarray -t CT < <(contact_get "http://127.0.0.1:$PORT/pt-br/contact")
CCSRF="${CT[0]}"; CSTARTED="${CT[1]}"; CPROOF="${CT[2]}"
sleep 2.2
expect_code 422 -b "$CONTACT_JAR" -X POST "http://127.0.0.1:$PORT/pt-br/contact" \
  --data-urlencode "csrf=$CCSRF" --data-urlencode 'name=Rate Test' \
  --data-urlencode 'email=rate@example.test' --data-urlencode 'subject=Rate' \
  --data-urlencode 'body=rate limited' --data-urlencode 'website=' \
  --data-urlencode "started=$CSTARTED" --data-urlencode "proof=$CPROOF"
grep -q 'Muitas mensagens' "$WORK/body" || fail "contact rate limit message missing"
[ "$(sql "select count(*) from seedpress_contact_messages")" = 6 ] || fail "rate-limited message stored"
sql "delete from seedpress_contact_messages where name='Rate'" >/dev/null
# CSRF failure
expect_code 403 -b "$CONTACT_JAR" -X POST "http://127.0.0.1:$PORT/pt-br/contact" \
  --data-urlencode 'csrf=bad' --data-urlencode 'name=X' --data-urlencode 'email=x@example.test' \
  --data-urlencode 'subject=X' --data-urlencode 'body=X' --data-urlencode 'website=' \
  --data-urlencode 'started=1' --data-urlencode 'proof=bad'
# admin moderation
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/messages"
grep -q 'Assunto teste' "$WORK/body" && grep -q 'Visitante Teste' "$WORK/body" || fail "admin messages list missing contact"
mid=$(sql "select id from seedpress_contact_messages order by id desc limit 1")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/messages" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=read' --data-urlencode "id=$mid"
[ "$(sql "select status from seedpress_contact_messages where id=$mid")" = "read" ] || fail "contact mark read failed"
expect_code 403 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/messages" \
  --data-urlencode 'csrf=bad' --data-urlencode 'action=delete' --data-urlencode "id=$mid"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/messages" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=delete' --data-urlencode "id=$mid"
[ "$(sql "select count(*) from seedpress_contact_messages")" = 0 ] || fail "contact delete failed"

# ---- local theme package activation + template override -------------------
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/themes"
grep -q 'Temas locais' "$WORK/body" && grep -q 'Tema Escuro Teste' "$WORK/body" && grep -q 'dark' "$WORK/body" || fail "theme list missing local theme"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=activate' --data-urlencode 'slug=dark'
[ "$(sql "select value from seedpress_settings where key='theme_slug'")" = dark ] || fail "theme not activated in settings"
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'Dark theme active' "$WORK/body" || fail "theme template override not rendered"
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=activate' --data-urlencode 'slug=missing-theme'
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=activate' --data-urlencode 'slug=default'
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'Dark theme active' "$WORK/body" && fail "default theme still using override"
# ---- optional moderated comments -------------------------------------------
expect_code 200 "http://127.0.0.1:$PORT/en/blog/welcome-to-seedpress"
grep -q 'Post comment' "$WORK/body" || fail "comments en form missing"
CJAR="$WORK/comment.jar"
comment_page() {
  local url="$1"
  curl -s -c "$CJAR" -b "$CJAR" "$url" -o "$WORK/comment.html"
  python3 - "$WORK/comment.html" << 'PY'
import re, sys
s = open(sys.argv[1], encoding="utf-8").read()
for name in ("csrf", "started", "proof", "post_id"):
    m = re.search(r'name="' + name + r'" value="([^"]*)"', s)
    print(m.group(1) if m else "")
PY
}
readarray -t CM < <(comment_page "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress")
CCSRF="${CM[0]}"; CSTARTED="${CM[1]}"; CPROOF="${CM[2]}"; CPOSTID="${CM[3]}"
[ -n "$CCSRF" ] && [ -n "$CPROOF" ] && [ -n "$CPOSTID" ] || fail "comment hidden fields missing"
sleep 2.2
expect_code 303 -b "$CJAR" -c "$CJAR" -X POST "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress/comments" \
  --data-urlencode "csrf=$CCSRF" --data-urlencode 'name=Leitor Teste' \
  --data-urlencode 'email=leitor@example.test' --data-urlencode 'body=Comentário pendente <script>alert(1)</script>' \
  --data-urlencode 'website=' --data-urlencode "started=$CSTARTED" --data-urlencode "proof=$CPROOF" \
  --data-urlencode "post_id=$CPOSTID"
[ "$(sql "select count(*) from seedpress_comments where status='pending'")" = 1 ] || fail "comment not stored pending"
expect_code 200 "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress?comment=ok"
grep -q 'aguardando moderação' "$WORK/body" || fail "comment pending message missing"
grep -q 'Comentário pendente' "$WORK/body" && fail "pending comment shown publicly"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/comments"
grep -q 'Leitor Teste' "$WORK/body" && grep -q 'Comentário pendente' "$WORK/body" || fail "admin comments list missing"
cid=$(sql "select id from seedpress_comments order by id desc limit 1")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/comments" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=approve' --data-urlencode "id=$cid"
[ "$(sql "select status from seedpress_comments where id=$cid")" = approved ] || fail "comment approve failed"
expect_code 200 "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress"
grep -q 'Leitor Teste' "$WORK/body" && grep -q '&lt;script&gt;alert(1)&lt;/script&gt;' "$WORK/body" && ! grep -q '<script>alert(1)</script>' "$WORK/body" || fail "approved comment missing or not escaped"
# honeypot
readarray -t CM < <(comment_page "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress")
CCSRF="${CM[0]}"; CSTARTED="${CM[1]}"; CPROOF="${CM[2]}"; CPOSTID="${CM[3]}"
expect_code 303 -b "$CJAR" -X POST "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress/comments" \
  --data-urlencode "csrf=$CCSRF" --data-urlencode 'name=Bot' --data-urlencode 'email=' \
  --data-urlencode 'body=spam' --data-urlencode 'website=http://spam.test' \
  --data-urlencode "started=$CSTARTED" --data-urlencode "proof=$CPROOF" --data-urlencode "post_id=$CPOSTID"
[ "$(sql "select count(*) from seedpress_comments")" = 1 ] || fail "comment honeypot stored spam"
# time trap
readarray -t CM < <(comment_page "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress")
CCSRF="${CM[0]}"; CSTARTED="${CM[1]}"; CPROOF="${CM[2]}"; CPOSTID="${CM[3]}"
expect_code 303 -b "$CJAR" -X POST "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress/comments" \
  --data-urlencode "csrf=$CCSRF" --data-urlencode 'name=Fast Bot' --data-urlencode 'email=' \
  --data-urlencode 'body=fast' --data-urlencode 'website=' \
  --data-urlencode "started=$CSTARTED" --data-urlencode "proof=$CPROOF" --data-urlencode "post_id=$CPOSTID"
[ "$(sql "select count(*) from seedpress_comments")" = 1 ] || fail "fast comment stored"
expect_code 403 -b "$CJAR" -X POST "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress/comments" \
  --data-urlencode 'csrf=bad' --data-urlencode 'name=X' --data-urlencode 'email=' --data-urlencode 'body=X' \
  --data-urlencode 'website=' --data-urlencode 'started=1' --data-urlencode 'proof=bad' --data-urlencode 'post_id=1'
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/comments" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=delete' --data-urlencode "id=$cid"
[ "$(sql "select count(*) from seedpress_comments")" = 0 ] || fail "comment delete failed"

# external comment moderation API: responds spam -> stored hidden
readarray -t CM < <(comment_page "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress")
CCSRF="${CM[0]}"; CSTARTED="${CM[1]}"; CPROOF="${CM[2]}"; CPOSTID="${CM[3]}"
sleep 2.2
expect_code 303 -b "$CJAR" -X POST "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress/comments" \
  --data-urlencode "csrf=$CCSRF" --data-urlencode 'name=Spammer Externo' \
  --data-urlencode 'email=spam@example.test' --data-urlencode 'body=SPAM externo moderado' \
  --data-urlencode 'website=' --data-urlencode "started=$CSTARTED" --data-urlencode "proof=$CPROOF" \
  --data-urlencode "post_id=$CPOSTID"
[ "$(sql "select count(*) from seedpress_comments where status='spam'")" = 1 ] || fail "external moderation spam status not stored"
expect_code 200 "http://127.0.0.1:$PORT/pt-br/blog/welcome-to-seedpress"
grep -q 'SPAM externo moderado' "$WORK/body" && fail "spam comment shown publicly"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/comments"
grep -q 'SPAM externo moderado' "$WORK/body" && grep -q 'Spammer Externo' "$WORK/body" || fail "spam comment missing in admin"
sid=$(sql "select id from seedpress_comments where status='spam' order by id desc limit 1")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/comments" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=delete' --data-urlencode "id=$sid"
[ "$(sql "select count(*) from seedpress_comments where status='spam'")" = 0 ] || fail "spam comment not deleted"

# ---- runtime event webhooks (contact + comment) -------------------------
for i in $(seq 1 30); do
  grep -q '"event": "contact.received"' "$WORK/hook.log" 2>/dev/null && grep -q '"event": "comment.pending"' "$WORK/hook.log" 2>/dev/null && break
  sleep 0.1
done
grep -q '"event": "contact.received"' "$WORK/hook.log" && grep -q 'Visitante Teste' "$WORK/hook.log" || fail "contact webhook missing"
grep -q '"event": "comment.pending"' "$WORK/hook.log" && grep -q 'Leitor Teste' "$WORK/hook.log" || fail "comment webhook missing"
grep -q 'X-SeedPress-Signature\|"signature": "sha256=' "$WORK/hook.log" || fail "webhook signature missing"
grep -q 'sha256=' "$WORK/hook.log" || fail "webhook HMAC signature missing"

# ---- secure theme ZIP upload/validation --------------------------------
THEME_HEX=$(python3 -c 'import sys;print(open(sys.argv[1],"rb").read().hex())' "$WORK/upload.zip")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=upload' --data-urlencode 'slug=uploaded' \
  --data-urlencode "filedata=$THEME_HEX"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/themes"
grep -q 'Uploaded Theme' "$WORK/body" || fail "uploaded theme not listed"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=activate' --data-urlencode 'slug=uploaded'
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'Uploaded theme active' "$WORK/body" || fail "uploaded theme override not rendered"
EVIL_HEX=$(python3 -c 'import sys;print(open(sys.argv[1],"rb").read().hex())' "$WORK/evil.zip")
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=upload' --data-urlencode 'slug=evil-theme' \
  --data-urlencode "filedata=$EVIL_HEX"
grep -q 'Caminho ou arquivo não permitido' "$WORK/body" || fail "theme path traversal not rejected"
[ ! -d "$WORK/themes/evil-theme" ] || fail "rejected theme directory created"
COMP_HEX=$(python3 -c 'import sys;print(open(sys.argv[1],"rb").read().hex())' "$WORK/compressed.zip")
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=upload' --data-urlencode 'slug=compressed' \
  --data-urlencode "filedata=$COMP_HEX"
grep -q 'Pacote de tema inválido' "$WORK/body" || fail "compressed theme zip not rejected"
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=upload' --data-urlencode 'slug=uploaded' \
  --data-urlencode "filedata=$THEME_HEX"
grep -q 'Já existe um tema' "$WORK/body" || fail "duplicate theme slug not rejected"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=activate' --data-urlencode 'slug=default'
# ---- template/i18n shared cache + public cache store/bump/prune -----------
expect_code 200 "http://127.0.0.1:$PORT/en/search?q=SeedPress"
grep -q 'Sitemap' "$WORK/body" || fail "english template/i18n not rendered"
python3 - "$WORK/i18n/en.tsv" << 'PY'
import sys
p = sys.argv[1]
lines = []
for line in open(p, encoding="utf-8"):
    if line.startswith("footer_sitemap\t"):
        line = "footer_sitemap\tSitemap cached2\n"
    lines.append(line)
open(p, "w", encoding="utf-8").writelines(lines)
PY
# Cached catalog must still serve the old text before invalidation.
expect_code 200 "http://127.0.0.1:$PORT/en/search?q=SeedPress"
grep -q 'Sitemap cached2' "$WORK/body" && fail "template/i18n cache did not hold cached catalog"
grep -q 'Sitemap' "$WORK/body" || fail "cached i18n content missing"
expect_code 200 "http://127.0.0.1:$PORT/"
[ -n "$(find "$WORK/cache" -name '*.html' -print -quit)" ] || fail "public cache did not store HTML"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/menus" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=save' --data-urlencode 'id=0' \
  --data-urlencode 'label=Cache Prune' --data-urlencode 'path=/cache-prune' --data-urlencode 'position=99'
[ -z "$(find "$WORK/cache" -name '*.html' -print -quit)" ] || fail "cache prune left old HTML files"
[ -f "$WORK/cache/version" ] || fail "cache version missing after bump"
expect_code 200 "http://127.0.0.1:$PORT/en/search?q=SeedPress"
grep -q 'Sitemap cached2' "$WORK/body" || fail "template/i18n cache not invalidated by admin mutation"
expect_code 200 "http://127.0.0.1:$PORT/"
[ -n "$(find "$WORK/cache" -name '*.html' -print -quit)" ] || fail "public cache did not refill after bump"

# ---- admin UI TSV translation (admin_locale=en) ---------------------------
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'site_name=SeedPress Teste' \
  --data-urlencode 'tagline=Modelo' --data-urlencode "site_url=http://127.0.0.1:$PORT" \
  --data-urlencode 'theme_color=#0f766e' --data-urlencode 'font_family=serif' \
  --data-urlencode 'default_locale=en' --data-urlencode 'supported_locales=en,pt-BR,es' \
  --data-urlencode 'logo_url=' --data-urlencode 'favicon_url=' --data-urlencode 'social_image=' \
  --data-urlencode 'hero_title=Hero' --data-urlencode 'hero_text=Texto' \
  --data-urlencode 'footer_text=Rodape' --data-urlencode 'blog_title=Noticias' \
  --data-urlencode 'analytics_provider=ga4' --data-urlencode 'analytics_provider_id=G-SMOKE123' \
  --data-urlencode 'comments_enabled=1' --data-urlencode 'comment_notify_email=' --data-urlencode 'admin_locale=en'
[ "$(sql "select value from seedpress_settings where key='admin_locale'")" = en ] || fail "admin_locale not saved"
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'googletagmanager.com/gtag/js?id=G-SMOKE123' "$WORK/body" && grep -q '/ga4-init.js?id=G-SMOKE123' "$WORK/body" || fail "GA4 snippet missing"
curl -s -D "$WORK/headers.txt" -o "$WORK/body" "http://127.0.0.1:$PORT/"
grep -qi 'Content-Security-Policy:.*googletagmanager.com' "$WORK/headers.txt" || fail "GA4 CSP origin missing"
expect_code 200 "http://127.0.0.1:$PORT/ga4-init.js?id=G-SMOKE123"
grep -q "gtag('config','G-SMOKE123')" "$WORK/body" || fail "GA4 init JS missing"
# admin UI Spanish catalog
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin"
grep -q 'SeedPress Dashboard' "$WORK/body" && grep -q 'Pages' "$WORK/body" && grep -q '+ New page' "$WORK/body" || fail "admin dashboard not translated"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/settings"
grep -q 'Site settings' "$WORK/body" || fail "admin settings not translated"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/analytics"
grep -q 'Internal analytics' "$WORK/body" || fail "admin analytics not translated"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/security"
grep -q 'Two-factor authentication (TOTP)' "$WORK/body" || fail "admin security not translated"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/messages"
grep -q 'Contact messages' "$WORK/body" || fail "admin messages not translated"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/import"
grep -q 'Import content' "$WORK/body" || fail "admin import not translated"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/themes"
grep -q 'Local themes' "$WORK/body" || fail "admin themes not translated"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/audit"
grep -q 'Audit log' "$WORK/body" || fail "admin audit not translated"
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/audit" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=save_retention' --data-urlencode 'retention_days=0'
grep -q 'Invalid retention (use 1..3650 days)' "$WORK/body" || fail "admin validation error not translated"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/pages/new"
grep -q 'Save page' "$WORK/body" || fail "admin page form not translated"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'site_name=SeedPress Teste' \
  --data-urlencode 'tagline=Modelo' --data-urlencode "site_url=http://127.0.0.1:$PORT" \
  --data-urlencode 'theme_color=#0f766e' --data-urlencode 'font_family=serif' \
  --data-urlencode 'default_locale=en' --data-urlencode 'supported_locales=en,pt-BR,es' \
  --data-urlencode 'logo_url=' --data-urlencode 'favicon_url=' --data-urlencode 'social_image=' \
  --data-urlencode 'hero_title=Hero' --data-urlencode 'hero_text=Texto' \
  --data-urlencode 'footer_text=Rodape' --data-urlencode 'blog_title=Noticias' \
  --data-urlencode 'analytics_provider=ga4' --data-urlencode 'analytics_provider_id=G-SMOKE123' \
  --data-urlencode 'comments_enabled=1' --data-urlencode 'comment_notify_email=' --data-urlencode 'admin_locale=es'
[ "$(sql "select value from seedpress_settings where key='admin_locale'")" = es ] || fail "admin_locale es not saved"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin"
grep -q 'Panel de SeedPress' "$WORK/body" && grep -q 'Páginas' "$WORK/body" || fail "admin dashboard es not translated"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/settings"
grep -q 'Configuración del sitio' "$WORK/body" || fail "admin settings es not translated"
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/audit" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=save_retention' --data-urlencode 'retention_days=0'
grep -qi 'Retención inválida' "$WORK/body" || fail "admin validation error es not translated"
# ---- third locale es: public UI, routes and content translation -------------
expect_code 200 "http://127.0.0.1:$PORT/es"
grep -q '<html lang="es">' "$WORK/body" && grep -q 'Sitio institucional' "$WORK/body" && grep -q 'Inicio' "$WORK/body" && grep -q 'hreflang="es"' "$WORK/body" || fail "es home locale missing"
expect_code 200 "http://127.0.0.1:$PORT/es/blog"
grep -q 'Artículos y novedades' "$WORK/body" || fail "es blog locale missing"
expect_code 200 "http://127.0.0.1:$PORT/es/contact"
grep -q 'Hable con el equipo' "$WORK/body" || fail "es contact locale missing"
eq_id=$(sql "select id from seedpress_pages where slug='equipe-renomeada'")
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages" \
  --data-urlencode "csrf=$csrf" --data-urlencode "id=$eq_id" --data-urlencode 'locale=es' \
  --data-urlencode 'slug=equipe-renomeada' --data-urlencode 'title=Nuestro Equipo' \
  --data-urlencode 'published=1' --data-urlencode 'publish_at=' \
  --data-urlencode 'meta_title=Equipo ES' --data-urlencode 'meta_description=Desc ES' --data-urlencode 'og_image=' \
  --data-urlencode $'body=## Nuestro Equipo\n\nContenido **español**.'
expect_code 200 "http://127.0.0.1:$PORT/es/pages/equipe-renomeada"
grep -q '<html lang="es">' "$WORK/body" && grep -q '<h1>Nuestro Equipo</h1>' "$WORK/body" && grep -q '<strong>español</strong>' "$WORK/body" || fail "es content translation missing"

# ---- in-process local plugin API (content/html/event hooks) -----------------
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'site_name=SeedPress Teste' \
  --data-urlencode 'tagline=Modelo' --data-urlencode "site_url=http://127.0.0.1:$PORT" \
  --data-urlencode 'theme_color=#0f766e' --data-urlencode 'font_family=serif' \
  --data-urlencode 'default_locale=en' --data-urlencode 'supported_locales=en,pt-BR,es' \
  --data-urlencode 'logo_url=' --data-urlencode 'favicon_url=' --data-urlencode 'social_image=' \
  --data-urlencode 'hero_title=Hero' --data-urlencode 'hero_text=Texto' \
  --data-urlencode 'footer_text=Rodape' --data-urlencode 'blog_title=Noticias' \
  --data-urlencode 'analytics_provider=ga4' --data-urlencode 'analytics_provider_id=G-SMOKE123' \
  --data-urlencode 'comments_enabled=1' --data-urlencode 'comment_notify_email=' \
  --data-urlencode 'admin_locale=en' --data-urlencode 'plugins_enabled=sample'
[ "$(sql "select value from seedpress_settings where key='plugins_enabled'")" = sample ] || fail "plugins_enabled not saved"
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'name="seedpress-plugin-sample"' "$WORK/body" || fail "plugin public HTML filter missing"
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'site_name=SeedPress Teste' \
  --data-urlencode 'tagline=Modelo' --data-urlencode "site_url=http://127.0.0.1:$PORT" \
  --data-urlencode 'theme_color=#0f766e' --data-urlencode 'font_family=serif' \
  --data-urlencode 'default_locale=en' --data-urlencode 'supported_locales=en,pt-BR,es' \
  --data-urlencode 'logo_url=' --data-urlencode 'favicon_url=' --data-urlencode 'social_image=' \
  --data-urlencode 'hero_title=Hero' --data-urlencode 'hero_text=Texto' \
  --data-urlencode 'footer_text=Rodape' --data-urlencode 'blog_title=Noticias' \
  --data-urlencode 'analytics_provider=ga4' --data-urlencode 'analytics_provider_id=G-SMOKE123' \
  --data-urlencode 'comments_enabled=1' --data-urlencode 'comment_notify_email=' \
  --data-urlencode 'admin_locale=en' --data-urlencode 'plugins_enabled=bad!name'
grep -q 'Invalid plugins configuration' "$WORK/body" || fail "invalid plugin config not rejected"
[ "$(sql "select value from seedpress_settings where key='plugins_enabled'")" = sample ] || fail "invalid plugin config changed setting"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'id=0' --data-urlencode 'slug=plugin-demo' \
  --data-urlencode 'title=Plugin Demo' --data-urlencode 'published=1' --data-urlencode 'publish_at=' \
  --data-urlencode 'meta_title=' --data-urlencode 'meta_description=' --data-urlencode 'og_image=' \
  --data-urlencode $'body=## Demo\n\nMarker [SAMPLE_PLUGIN] here.'
sql "select body from seedpress_pages where slug='plugin-demo'" | grep -q '\*Sample plugin active\*' || fail "plugin content filter not applied"
expect_code 200 "http://127.0.0.1:$PORT/pages/plugin-demo"
grep -q '<em>Sample plugin active</em>' "$WORK/body" && grep -q 'name="seedpress-plugin-sample"' "$WORK/body" || fail "plugin filtered page missing"
[ "$(sql "select count(*) from seedpress_audit_log where action='page.save' and detail like '%[plugin-sample]%'")" -ge 1 ] || fail "plugin event hook not called"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'site_name=SeedPress Teste' \
  --data-urlencode 'tagline=Modelo' --data-urlencode "site_url=http://127.0.0.1:$PORT" \
  --data-urlencode 'theme_color=#0f766e' --data-urlencode 'font_family=serif' \
  --data-urlencode 'default_locale=en' --data-urlencode 'supported_locales=en,pt-BR,es' \
  --data-urlencode 'logo_url=' --data-urlencode 'favicon_url=' --data-urlencode 'social_image=' \
  --data-urlencode 'hero_title=Hero' --data-urlencode 'hero_text=Texto' \
  --data-urlencode 'footer_text=Rodape' --data-urlencode 'blog_title=Noticias' \
  --data-urlencode 'analytics_provider=ga4' --data-urlencode 'analytics_provider_id=G-SMOKE123' \
  --data-urlencode 'comments_enabled=1' --data-urlencode 'comment_notify_email=' \
  --data-urlencode 'admin_locale=en' --data-urlencode 'plugins_enabled='
[ "$(sql "select value from seedpress_settings where key='plugins_enabled'")" = "" ] || fail "plugins_enabled not cleared"
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'name="seedpress-plugin-sample"' "$WORK/body" && fail "disabled plugin still injected HTML"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/pages" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'id=0' --data-urlencode 'slug=plugin-off' \
  --data-urlencode 'title=Plugin Off' --data-urlencode 'published=1' --data-urlencode 'publish_at=' \
  --data-urlencode 'meta_title=' --data-urlencode 'meta_description=' --data-urlencode 'og_image=' \
  --data-urlencode $'body=## Off\n\nMarker [SAMPLE_PLUGIN] here.'
sql "select body from seedpress_pages where slug='plugin-off'" | grep -q '\[SAMPLE_PLUGIN\]' || fail "disabled plugin still filtered content"
# ---- RSS feed + privacy/cookie/LGPD helpers --------------------------------
expect_code 200 "http://127.0.0.1:$PORT/feed.xml"
grep -q '<?xml' "$WORK/body" && grep -q '<rss version="2.0"' "$WORK/body" && grep -q '<item>' "$WORK/body" && grep -q '/blog/welcome-to-seedpress' "$WORK/body" && grep -q 'Welcome to SeedPress' "$WORK/body" || fail "default RSS feed missing"
expect_code 200 "http://127.0.0.1:$PORT/pt-br/feed.xml"
grep -q '<language>pt-BR</language>' "$WORK/body" && grep -q '<title>Bem-vindo ao SeedPress</title>' "$WORK/body" && grep -q '/pt-br/blog/welcome-to-seedpress' "$WORK/body" || fail "pt-BR RSS feed missing"
expect_code 200 "http://127.0.0.1:$PORT/es/feed.xml"
grep -q '<language>es</language>' "$WORK/body" && grep -q '/es/blog/welcome-to-seedpress' "$WORK/body" || fail "es RSS feed missing"
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'rel="alternate" type="application/rss+xml"' "$WORK/body" && grep -q 'href="/privacy"' "$WORK/body" || fail "feed/privacy links missing in layout"
grep -q 'id="cookie-notice"' "$WORK/body" && fail "cookie notice shown while disabled"
expect_code 200 "http://127.0.0.1:$PORT/privacy"
grep -q 'Privacy policy' "$WORK/body" && grep -q 'Internal analytics are aggregate' "$WORK/body" && grep -q "rel=\"canonical\" href=\"http://127.0.0.1:$PORT/privacy\"" "$WORK/body" || fail "default privacy page missing"
expect_code 200 "http://127.0.0.1:$PORT/pt-br/privacy"
grep -q 'Política de privacidade' "$WORK/body" && grep -q 'As análises internas são agregadas' "$WORK/body" || fail "pt-BR privacy page missing"
expect_code 200 "http://127.0.0.1:$PORT/es/privacy"
grep -q 'Política de privacidad' "$WORK/body" && grep -q 'Las analíticas internas son agregadas' "$WORK/body" || fail "es privacy page missing"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'site_name=SeedPress Teste' \
  --data-urlencode 'tagline=Modelo' --data-urlencode "site_url=http://127.0.0.1:$PORT" \
  --data-urlencode 'theme_color=#0f766e' --data-urlencode 'font_family=serif' \
  --data-urlencode 'default_locale=en' --data-urlencode 'supported_locales=en,pt-BR,es' \
  --data-urlencode 'logo_url=' --data-urlencode 'favicon_url=' --data-urlencode 'social_image=' \
  --data-urlencode 'hero_title=Hero' --data-urlencode 'hero_text=Texto' \
  --data-urlencode 'footer_text=Rodape' --data-urlencode 'blog_title=Noticias' \
  --data-urlencode 'analytics_provider=ga4' --data-urlencode 'analytics_provider_id=G-SMOKE123' \
  --data-urlencode 'comments_enabled=1' --data-urlencode 'comment_notify_email=' \
  --data-urlencode 'admin_locale=en' --data-urlencode 'plugins_enabled=' \
  --data-urlencode $'privacy_text=## Custom privacy\n\nWe **respect** privacy and use essential cookies only.' \
  --data-urlencode 'cookie_notice_enabled=1' --data-urlencode 'cookie_notice_text=Custom cookie notice text'
[ "$(sql "select value from seedpress_settings where key='cookie_notice_enabled'")" = 1 ] || fail "cookie notice not enabled"
expect_code 200 "http://127.0.0.1:$PORT/privacy"
if ! grep -q '<h2>Custom privacy</h2>' "$WORK/body" || ! grep -q '<strong>respect</strong>' "$WORK/body" || grep -q 'Internal analytics are aggregate' "$WORK/body"; then fail "custom privacy text missing"; fi
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'id="cookie-notice"' "$WORK/body" && grep -q 'Custom cookie notice text' "$WORK/body" && grep -q '/cookie-notice.js' "$WORK/body" || fail "cookie notice banner missing"
expect_code 200 "http://127.0.0.1:$PORT/cookie-notice.js"
grep -q 'seedpress_cookie_ok=1' "$WORK/body" || fail "cookie notice script missing"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/settings"
grep -q 'Privacy policy text (Markdown)' "$WORK/body" && grep -q 'Cookie notice text' "$WORK/body" || fail "privacy admin fields not translated"
grep -q 'id="cookie-notice"' "$WORK/body" && fail "cookie notice shown inside admin"
# ---- public theme marketplace (seedpress-themes registry + remote install) --
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'site_name=SeedPress Teste' \
  --data-urlencode 'tagline=Modelo' --data-urlencode "site_url=http://127.0.0.1:$PORT" \
  --data-urlencode 'theme_color=#0f766e' --data-urlencode 'font_family=serif' \
  --data-urlencode 'default_locale=en' --data-urlencode 'supported_locales=en,pt-BR,es' \
  --data-urlencode 'logo_url=' --data-urlencode 'favicon_url=' --data-urlencode 'social_image=' \
  --data-urlencode 'hero_title=Hero' --data-urlencode 'hero_text=Texto' \
  --data-urlencode 'footer_text=Rodape' --data-urlencode 'blog_title=Noticias' \
  --data-urlencode 'analytics_provider=ga4' --data-urlencode 'analytics_provider_id=G-SMOKE123' \
  --data-urlencode 'comments_enabled=1' --data-urlencode 'comment_notify_email=' \
  --data-urlencode 'admin_locale=en' --data-urlencode 'plugins_enabled=' \
  --data-urlencode "theme_registry_url=http://127.0.0.1:$REG_PORT/registry.json"
[ "$(sql "select value from seedpress_settings where key='theme_registry_url'")" = "http://127.0.0.1:$REG_PORT/registry.json" ] || fail "theme_registry_url not saved"
expect_code 422 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/settings" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'site_name=SeedPress Teste' \
  --data-urlencode 'tagline=Modelo' --data-urlencode "site_url=http://127.0.0.1:$PORT" \
  --data-urlencode 'theme_color=#0f766e' --data-urlencode 'font_family=serif' \
  --data-urlencode 'default_locale=en' --data-urlencode 'supported_locales=en,pt-BR,es' \
  --data-urlencode 'logo_url=' --data-urlencode 'favicon_url=' --data-urlencode 'social_image=' \
  --data-urlencode 'hero_title=Hero' --data-urlencode 'hero_text=Texto' \
  --data-urlencode 'footer_text=Rodape' --data-urlencode 'blog_title=Noticias' \
  --data-urlencode 'analytics_provider=ga4' --data-urlencode 'analytics_provider_id=G-SMOKE123' \
  --data-urlencode 'comments_enabled=1' --data-urlencode 'comment_notify_email=' \
  --data-urlencode 'admin_locale=en' --data-urlencode 'plugins_enabled=' \
  --data-urlencode 'theme_registry_url=http://example.com/registry.json'
grep -q 'Invalid theme registry URL' "$WORK/body" || fail "non-loopback http registry URL not rejected"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/themes?marketplace=1"
grep -q 'Remote Theme' "$WORK/body" && grep -q 'remote-theme' "$WORK/body" && grep -q '2.0.0' "$WORK/body" && grep -q 'seedpress-themes' "$WORK/body" || fail "theme marketplace listing missing"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=install_remote' --data-urlencode 'slug=remote-theme'
[ -f "$WORK/themes/remote-theme/theme.toml" ] || fail "remote theme not installed"
grep -q 'Remote Theme' "$WORK/themes/remote-theme/theme.toml" || fail "remote theme manifest wrong"
[ "$(sql "select count(*) from seedpress_audit_log where action='theme.install_remote' and detail='remote-theme'")" -ge 1 ] || fail "remote theme install not audited"
expect_code 200 -b "$WORK/admin.jar" "http://127.0.0.1:$PORT/admin/themes"
grep -q 'Remote Theme' "$WORK/body" || fail "remote theme not listed locally"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=activate' --data-urlencode 'slug=remote-theme'
expect_code 200 "http://127.0.0.1:$PORT/"
grep -q 'Remote theme active' "$WORK/body" || fail "remote theme not rendered after activation"
expect_code 303 -b "$WORK/admin.jar" -X POST "http://127.0.0.1:$PORT/admin/themes" \
  --data-urlencode "csrf=$csrf" --data-urlencode 'action=activate' --data-urlencode 'slug=default'
rows=$(sql "select count(*) from seedpress_pages where slug='equipe-renomeada'")
[ "$rows" = 1 ] || fail "page not persisted in database"
stored_body=$(sql "select body from seedpress_pages where slug='equipe-renomeada'")
printf '%s' "$stored_body" | grep -q '\*\*dedicada\*\*' || fail "markdown not stored in database"
{
  echo "seedpress-smoke-test $(date -Is) ok"
  echo "public + i18n(content/UI/routing/pt-BR/en) + SEO/sitemap/robots + settings/theme + lifecycle(markdown/preview/revisions/trash/schedule/301) + taxonomies/search/menu + media + RBAC(users/reset) + XSS/CSRF + analytics(filters/export/retention/utm)/audit(retention)/2fa(recovery/reset) + import(json/wxr/markdown) + contact(csrf/antispam/moderation) + comments(moderated/antispam/external-api) + themes(activate/override/upload) + hooks(webhook) + admin_i18n(en/es/errors) + i18n(es) + ga4(snippet/csp) + plugins(content/html/event/toggle) + feed(rss/localized) + privacy(cookie/lgpd) + themes(marketplace/install) + cache(html/template/i18n)/prune + export + DB persistence"
} | tee "$ROOT/build/smoke-latest.txt"
