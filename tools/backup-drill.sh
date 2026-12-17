#!/usr/bin/env bash
# Backup/restore drill with a disposable PostgreSQL container and media file.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PG="seedpress-backup-pg-$$"
PG_PORT=$((30000 + ($$ % 15000)))
WORK="$(mktemp -d /tmp/opencode/seedpress-backup.XXXXXX)"
cleanup() { podman rm -f "$PG" >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT
fail() { echo "backup-drill: FAIL - $*" >&2; exit 1; }
cd "$ROOT"
[ -x build/seedpress ] || bash tools/build.sh >/dev/null || fail "build failed"
podman run -d --name "$PG" -e POSTGRES_USER=seedpress -e POSTGRES_PASSWORD=seed \
  -e POSTGRES_DB=seedpress -p "127.0.0.1:$PG_PORT:5432" \
  docker.io/library/postgres:16-alpine >/dev/null || fail "podman run failed"
for i in $(seq 1 90); do podman exec "$PG" pg_isready -U seedpress -d seedpress >/dev/null 2>&1 && break; sleep 0.5; done
podman exec "$PG" pg_isready -U seedpress -d seedpress >/dev/null 2>&1 || fail "pg not ready"
CONN="host=127.0.0.1 port=$PG_PORT dbname=seedpress user=seedpress password=seed sslmode=disable connect_timeout=3"
./build/seedpress migrate "$CONN" >/dev/null || fail "migrate failed"
# create a media fixture and a page via SQL so DB + media are covered
mkdir -p data/media
printf 'seedpress-media-drill\n' > data/media/drill-test.txt
podman exec "$PG" psql -U seedpress -d seedpress -q -c "INSERT INTO seedpress_pages (slug,title,body,published,created_at,updated_at) VALUES ('drill-page','Drill Page','Backup drill body',1,1,1)" >/dev/null || fail "insert failed"
SEEDPRESS_CONNINFO="$CONN" bash tools/backup.sh "$WORK/backup" >/dev/null || fail "backup failed"
BEFORE_PAGES=$(podman exec "$PG" psql -U seedpress -d seedpress -tAc "select count(*) from seedpress_pages where slug='drill-page'")
BEFORE_MEDIA=$(podman exec "$PG" psql -U seedpress -d seedpress -tAc "select count(*) from seedpress_media")
# wipe database and media file
podman exec "$PG" psql -U seedpress -d seedpress -q -c "DROP SCHEMA public CASCADE; CREATE SCHEMA public;" >/dev/null || fail "drop failed"
rm -f data/media/drill-test.txt
# restore into fresh schema (pg_restore needs public schema; owner user works)
SEEDPRESS_CONNINFO="$CONN" bash tools/restore.sh "$WORK/backup" >/dev/null || fail "restore failed"
AFTER_PAGES=$(podman exec "$PG" psql -U seedpress -d seedpress -tAc "select count(*) from seedpress_pages where slug='drill-page'")
[ "$BEFORE_PAGES" = "$AFTER_PAGES" ] && [ "$AFTER_PAGES" = 1 ] || fail "page count mismatch before=$BEFORE_PAGES after=$AFTER_PAGES"
[ -f data/media/drill-test.txt ] || fail "media not restored"
# cleanup fixture created only for the drill
rm -f data/media/drill-test.txt
{
  echo "seedpress-backup-drill $(date -Is) ok"
  echo "pages_before=$BEFORE_PAGES pages_after=$AFTER_PAGES media_before=$BEFORE_MEDIA"
  echo "backup_contents=$(ls "$WORK/backup" | tr '\n' ' ')"
} | tee "$ROOT/build/backup-drill-latest.txt"
