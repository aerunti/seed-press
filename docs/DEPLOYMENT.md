# SeedPress — deployment, backup, restore and upgrade

## Configuration

Copy the generated `config/identity.env` pattern and keep the real file private
and outside version control. Wrappers read:

- `HTTP_PORT` (default 8081), `HTTP_LISTEN_IPV6` (`false`/`true`/`dual`),
  `COOKIE_SECURE` (`true` behind TLS), `TRUSTED_PROXIES` (comma-separated
  canonical IPv4/IPv6 proxy peers, max 8).
- PostgreSQL connection fields (`PG_HOST`, `PG_PORT`, `PG_DATABASE`, `PG_USER`,
  `PG_SSLMODE`); passwords stay in the service account's `.pgpass` mode 0600.
- HTTP limits: `HTTP_MAX_HEADER_BYTES` (≤65536), `HTTP_MAX_BODY_BYTES`
  (default 1048576 for media/form uploads), `HTTP_REQUEST_TIMEOUT_MS`,
  `HTTP_WRITE_TIMEOUT_MS`.
- Optional `OIDC_CONFIG_FILE` pointing to a private OIDC config file.
- Media storage: `MEDIA_DIR` (default `data/media`) for local mode, or
  S3-compatible object storage (see next subsection).
- Local themes: `SEEDPRESS_THEMES_DIR` (default `themes`); each theme package
  `themes/<slug>/theme.toml` + optional `templates/` overrides for tenant 1 and
  `themes/tenant-<id>/<slug>/` for other tenants; activate in
  `/admin/themes`. Keep theme directories owned/readable by the service user
  and include them in deployment/backup checks.
- Analytics log: `SEEDPRESS_ANALYTICS_LOG` (default `data/analytics.log`).
  Retention setting lives at `/admin/analytics` (`analytics_retention_days`,
  default 30) and is per tenant. Analytics files are per tenant too: tenant 1
  uses the base path, tenant N uses `<base>.tN` (with `.refs`/`.days`
  summaries). Schedule raw-log compaction with cron/systemd per tenant, e.g.
  `SEEDPRESS_ANALYTICS_LOG=/var/lib/seedpress/analytics.log
  /opt/seedpress/build/seedpress analytics-compact 30` for tenant 1 and
  `... analytics-compact 30 2` for tenant 2; daily summaries stay in the
  `.days` files and are never dropped by compaction. Back up the whole
  `analytics.log*` set.
- GeoIP locations (optional): `SEEDPRESS_GEOIP_DB` points at a MaxMind DB
  file. GeoLite2-City is the recommended source (MaxMind account + license
  key; it carries city names in many languages, including pt-BR; CC BY-SA 4.0
  attribution required). DB-IP City Lite or IP2Location also work but are
  mostly English-only. Unset disables the feature. Only country/region/city
  are written to the `.refs` lines (the English city name plus the pt-BR name
  when the database carries one); the client address is resolved in memory and
  never stored. The file is loaded at startup, so replace it (MaxMind
  publishes weekly) and restart the service to pick up a new database.
  `tools/geoip-update.sd` automates that: it reads `MAXMIND_ACCOUNT_ID` and
  `MAXMIND_LICENSE_KEY` (plus optional `SEEDPRESS_GEOIP_DB`/
  `SEEDPRESS_SERVICE`) from a root-only `/etc/seedpress/geoip.env`, sends an
  authenticated HEAD request and compares `Last-Modified` (a HEAD does not
  count against the daily download limit), downloads the tarball only when it
  changed, validates the `.mmdb` with the `seed-libs/geoip` reader, swaps it atomically
  and restarts SeedPress. `--check` reports without changing anything,
  `--force` re-downloads, `--no-restart` skips the restart. On the deployed
  host it runs from `/usr/local/lib/seedpress/geoip-update` through
  `seedpress-geoip-update.timer` (weekly, persistent).
- Sessions: `SEEDPRESS_SESSION_BACKEND` selects the store (`valkey` by
  default, `postgres` forces the database). With Valkey the session is one key
  `seedpress:session:<sha256(token)>` holding `user_id<TAB>csrf_hash<TAB>expires_at`
  with the 8 h TTL, plus a per-user set `seedpress:user_sessions:<id>` that makes
  "revoke all" one operation; the raw token stays only in the HttpOnly cookie.
  `SEEDPRESS_VALKEY_ADDR` (default `127.0.0.1:6379`, IPv4 literal),
  `SEEDPRESS_VALKEY_PASSWORD`. Keep the password in a root-only
  EnvironmentFile. If Valkey cannot be reached the server logs it and falls
  back to PostgreSQL sessions for that request, so a Valkey outage does not
  take the site down. Deactivating a user, revoking sessions in /admin/users or
  completing a password reset revokes the user's sessions in the active
  backend. Login rate limiting stays in PostgreSQL.
- Optional host tool: the AVIF encoder (`avifenc`, package `libavif-bin` on
  Debian/Ubuntu, `libavif` on Void/Arch, `libavif-tools` on Fedora). With it,
  uploaded raster images are re-encoded to AVIF where the result is smaller
  (CMS media, and library/LMS/content image assets); without it the originals
  are stored and served unchanged. `seed tools/install-deps.sd [--check]`
  installs or reports it.
- Session cleanup: `build/seedpress sessions-cleanup "CONNINFO"` deletes
  expired PostgreSQL session rows (Valkey sessions expire by TTL). Run it
  from a daily timer with the service account's `.pgpass`.
- API tokens: `seed tools/api-token.sd "CONNINFO" create NAME [read|read,write]
  [TTL_DAYS] [TENANT]` prints the token once (only its digest is stored);
  `list` and `revoke ID` manage them. Clients send
  `Authorization: Bearer <token>` to `/api/v1/{pages,posts}`.
- Outbound webhooks (optional): set `hook_url`, `hook_secret`, `hook_events`
  in `/admin/settings`; verify receiver signature header
  (`X-SeedPress-Signature`); no retry queue, keep receiver idempotent.
- External analytics (optional): configure Plausible/Umami Cloud/GA4 in
  `/admin/settings` only after adding consent/LGPD disclosure to the public
  site; keep it `off` otherwise. CSP automatically allows only the chosen
  provider origin.
- Password-reset + comment-notification SMTP (optional): `SEEDPRESS_SMTP_HOST`,
  `SEEDPRESS_SMTP_PORT` (default 465, implicit TLS only), optional
  `SEEDPRESS_SMTP_USER`, `SEEDPRESS_SMTP_PASSWORD`, `SEEDPRESS_SMTP_FROM`, and
  `SEEDPRESS_SMTP_CA_FILE` (PEM root CA, default `data/mail-ca.pem`). Keep
  credentials in a private env file; the server verifies the SMTP chain against
  that CA and fails closed without sending if config/CA is invalid. Verify a
  deployment's SMTP/CA/reset flow with `seed tools/smtp-test.sd` (local
  self-signed implicit-TLS server) and a real test send before opening traffic.

Terminate TLS at a maintained reverse proxy (usher/nginx/Apache/Caddy). Keep the
application on loopback, overwrite forwarding headers at the edge, set
`TRUSTED_PROXIES`/`COOKIE_SECURE=true`, and set `site_url` in
`/admin/settings` to the public HTTPS origin.

## Platform tenancy / modules

SeedPress migrations now include the mandatory `platform` module and the
`cms` module's tenant migration v20. Single-tenant deployments use the seeded
default tenant (`id=1`) with no extra setup. Multi-tenant deployments use
`/admin/platform` to create organizations, manage memberships and enable
optional modules per tenant; `seedpress_tenant` cookie selects the active
tenant and only accessible tenants are accepted. CMS tenant isolation uses
explicit tenant predicates plus PostgreSQL FORCE RLS: a non-superuser
application role (or table owner without SUPERUSER/BYPASSRLS) is recommended
as defense-in-depth, although superuser connections are still isolated by the
explicit predicates. The `dns` business module/control API is the next phase
(`docs/PLATFORM-MODULES-MULTITENANT-PLAN.md`).

### DNS control API connection

To use the optional `dns` module, `dns-auth` needs a loopback
`admin_listen 127.0.0.1 <port>` plus `admin_token <secret>` (16..512
printable bytes, no spaces) in `/etc/seed-dns/auth.conf`. Configure SeedPress
with `SEEDPRESS_DNS_CONTROL_HOST=127.0.0.1` (loopback only),
`SEEDPRESS_DNS_CONTROL_PORT=<port>` and
`SEEDPRESS_DNS_CONTROL_TOKEN=<same secret>`; keep the token out of argv/logs
and in the root/service env file. If these are unset the module UI reports
the control API unavailable. The API mutates only configured primary zones
and persists to the configured file/SQLite/LMDB backend; SeedPress stores
metadata only (`seedpress_dns_zones`).

### S3-compatible media storage

Local storage is the default. To store media objects in AWS S3 or MinIO,
set these environment variables for the SeedPress process (keep secrets in
the root/service-owned env file, not in argv or database):

- `SEEDPRESS_MEDIA_STORAGE=s3` (`local` remains the default).
- `SEEDPRESS_S3_ENDPOINT` — host[:port], e.g. `s3.us-east-1.amazonaws.com`
  or `127.0.0.1:9000` (an `https://`/`http://` scheme is accepted; paths are
  rejected).
- `SEEDPRESS_S3_REGION` — default `us-east-1`.
- `SEEDPRESS_S3_BUCKET` — existing bucket name (3..63 chars; SeedPress does
  not create buckets at runtime).
- `SEEDPRESS_S3_ACCESS_KEY` / `SEEDPRESS_S3_SECRET_KEY`, or
  `SEEDPRESS_S3_ACCESS_KEY_FILE` / `SEEDPRESS_S3_SECRET_KEY_FILE` for
  single-line secret files.
- `SEEDPRESS_S3_PATH_STYLE` — `1` default (MinIO and most S3-compatible
  services); set `0` for virtual-host-style endpoints.
- `SEEDPRESS_S3_TLS` — `1` default (HTTPS). `0` (plain HTTP) is refused unless
  the endpoint is loopback (`127.x.x.x` or `localhost`) to avoid sending
  credentials/objects in clear text.
- `SEEDPRESS_S3_CA_FILE` — PEM trust anchor for HTTPS; default
  `data/s3-ca.pem`. For public AWS S3 point to the system CA bundle, e.g.
  `/etc/ssl/certs/ca-certificates.crt`.
- `SEEDPRESS_S3_PREFIX` — object key prefix; default `media/`. Keys are
  `prefix + stored_name`; stored names are random and database metadata
  remains tenant-scoped. Keep the bucket private; `/media/:name` is served
  through SeedPress after its database/tenant lookup.
  `tools/s3-media-test.sd` is the loopback MinIO integration gate (uses
  `MINIO_BIN` or `/tmp/opencode/bin/minio`).

`tools/backup.sd` snapshots all objects under the prefix into `media.tar.gz`
when S3 mode is enabled, and `tools/restore.sd` re-uploads them to the
configured bucket/prefix when restoring in S3 mode. Existing local objects
are not automatically migrated to S3 when switching modes.

### Quotas, rate limits and invitations

Tenant quota/rate defaults are stored per tenant in `seedpress_tenant_quotas`
(edited in `/admin/platform`); the global tenant cap is
`seedpress_platform_limits.max_tenants` (default 100). Invitation links are
single-use `/invite/<token>` URLs valid for 7 days and only their SHA-256 hash
is stored; deliver the link through your trusted channel (the UI shows it once
to the admin). Audit pruning deletes only the current tenant's older rows.
Before promoting a stable release, complete the manual external security
audit gate recorded in `docs/SECURITY.md` / `docs/ROADMAP.md`.

## Build and run

```sh
# SEED_LANG points to a Seed checkout (default sibling ../../seed-lang)
seed tools/build.sd
seed tools/migrate.sd          # apply forward-only migrations (safe to rerun)
seed tools/serve.sd      # run under systemd/supervisor in production
```

The server applies the same idempotent migration check at startup; migrations
are forward-only and checksum-fingerprinted, so never edit applied SQL — add a
new version. Production process supervision and target-host validation remain
operator tasks.


## Production supervision (systemd example)

```ini
[Unit]
Description=SeedPress CMS
After=network-online.target postgresql.service
Wants=network-online.target

[Service]
Type=simple
User=seedpress
Group=seedpress
WorkingDirectory=/opt/seedpress/current
EnvironmentFile=/etc/seedpress/seedpress.env
ExecStart=/opt/seedpress/current/build/seedpress 8081 "$PG_CONNINFO" true "" "" 65536 1048576 10000 30000 false
Restart=on-failure
RestartSec=2
LimitNOFILE=4096
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/var/lib/seedpress /opt/seedpress/current/data
# Keep SMTP/DB secrets in the root-owned 0600 env file, not in unit/argv.

[Install]
WantedBy=multi-user.target
```

Run migrations explicitly before switching binaries (`tools/migrate.sd`), then
`systemctl restart seedpress` and check `curl -fsS http://127.0.0.1:8081/health/ready`.
Use a single instance per data directory (public cache and analytics are local
files); stop the service cleanly so active requests finish.

## Reverse proxy TLS (example)

Caddy:

```caddy
example.com {
  encode zstd gzip
  reverse_proxy 127.0.0.1:8081 {
    header_up X-Forwarded-Proto https
  }
}
```

nginx:

```nginx
server {
  listen 443 ssl http2;
  server_name example.com;
  ssl_certificate /etc/letsencrypt/live/example.com/fullchain.pem;
  ssl_certificate_key /etc/letsencrypt/live/example.com/privkey.pem;
  client_max_body_size 2m;
  location / {
    proxy_pass http://127.0.0.1:8081;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Forwarded-Proto https;
    proxy_http_version 1.1;
  }
}
```

Keep SeedPress on loopback (`HTTP_LISTEN_IPV6=false`), set `COOKIE_SECURE=true`
and `TRUSTED_PROXIES` to the proxy's canonical IP(s), and set `site_url` in
`/admin/settings` to the public HTTPS origin. Do not expose the app port
directly; overwrite forwarding headers at the edge.

## Metrics, logs and health checks

- `GET /health/live` (process alive) and `GET /health/ready` (runs `SELECT 1`
  against PostgreSQL; 503 when unavailable) for load balancers/supervision.
- Request logs are JSON lines on stdout (`{"event":"http_request",...}` with
  route/status/latency request id); ship stdout via journald/Docker logs.
  Access logs contain no session/password values.
- Admin audit log: `/admin/audit` (DB rows, configurable retention/prune).
- Analytics raw/summary files: `SEEDPRESS_ANALYTICS_LOG` (default
  `data/analytics.log`, plus `.days`, `.paths`, `.refs`); compact with
  `build/seedpress analytics-compact 30` from cron/systemd timer. Optional
  `SEEDPRESS_GEOIP_DB` (MaxMind DB) adds coarse locations to `.refs`; restart
  after replacing it.
- Public cache: `SEEDPRESS_CACHE_DIR` (default `data/cache`); `.html` entries
  pruned on admin mutations; keep the directory writable by the service user.
- Off-site backups: `tools/backup-offsite.sd [--local DIR] [--remote
  HOST:DIR] [--keep N] [--check]` copies the newest backup to another host
  over SSH (default `mail.aerun.ai:/var/backups/seedpress`, 14 copies kept),
  verifies `db.dump` there and prunes older copies. The destination host
  needs the source host's SSH key; `--check` only prints the plan.
- Backups: run `tools/backup.sd /secure/backups/seedpress-$(date +%Y%m%d-%H%M%S)`
  daily, keep 7 daily/4 weekly/3 monthly copies encrypted off-host, verify
  checksums with `sha256sum -c checksums.sha256`, and run
  `tools/backup-drill.sd` on a schedule (disposable PostgreSQL restore drill).
  Backups include DB dumps + media + TOTP/recovery metadata; treat as sensitive.

## Backup

```sh
seed tools/backup.sd /secure/backups/seedpress-$(date +%Y%m%d-%H%M%S)
```

Creates `db.dump` (pg_dump custom format), optional `media.tar.gz` (media
directory) and `checksums.sha256`. Backups contain the full database and media:
encrypt/store them as sensitive data with restricted access and retention.
Run `pg_dump` with a role that bypasses row-level security (superuser or
`BYPASSRLS`): the application role is subject to FORCE RLS, so a dump as the
app user fails on tenant tables. On a single host,
`runuser -u postgres -- pg_dump ...` (local peer auth) avoids storing a second
password.

## Restore

```sh
seed tools/restore.sd /secure/backups/seedpress-...
```

Verifies checksums, runs `pg_restore --clean --if-exists --no-owner` and
extracts media. Use matching `pg_dump`/`pg_restore` versions to the PostgreSQL
server in production; the script tolerates only the known PG18
`transaction_timeout` skew against PG16. `seed tools/backup-drill.sd` exercises
backup, wipe and restore with a disposable PostgreSQL container.

Content export without a full DB restore: `GET /admin/export` returns JSON
pages/posts/settings/categories/tags/menus/media metadata. Content import at
`/admin/import` accepts that JSON (pages/posts/categories/tags, upsert by slug)
or WordPress WXR (posts/pages/categories/tags/dates/slugs → Markdown, HTML
converted, no network media fetch) with a dry-run report and explicit
confirmation; it does not restore settings/menus/media binaries—use
`pg_restore`/`tools/restore.sd` for full recovery.

## Upgrade

1. Build and verify the new revision (`tools/build.sd`, `tools/smoke-test.sd`).
2. Take a backup and preserve the current release/configuration.
3. Review migrations; run `tools/migrate.sd` from the new release directory.
4. Switch the service binary/current symlink atomically, restart and check
   `/health/ready` plus login/content smoke checks. The public HTML cache is
   invalidated on every server start, so cached pages cannot outlive the
   previous binary; no manual cache clear is needed.
5. Rollback: previous binary only if schema-compatible; otherwise restore the
   database backup to a recovery target and follow an approved recovery plan.
   Applied migrations are not reversed by switching binaries.
