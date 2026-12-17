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
- Media storage: `MEDIA_DIR` (default `data/media`).
- Local themes: `SEEDPRESS_THEMES_DIR` (default `themes`); each theme package
  `themes/<slug>/theme.toml` + optional `templates/` overrides; activate in
  `/admin/themes`. Keep theme directories owned/readable by the service user
  and include them in deployment/backup checks.
- Analytics log: `SEEDPRESS_ANALYTICS_LOG` (default `data/analytics.log`).
  Retention setting lives at `/admin/analytics` (`analytics_retention_days`,
  default 30). Schedule raw-log compaction with cron/systemd, e.g.
  `SEEDPRESS_ANALYTICS_LOG=/var/lib/seedpress/analytics.log
  /opt/seedpress/build/seedpress analytics-compact 30` (or
  `build/seedpress analytics-compact 30`); daily summaries stay in
  `analytics.log.days` and are never dropped by compaction.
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
  `build/seedpress analytics-compact 30` from cron/systemd timer.
- Public cache: `SEEDPRESS_CACHE_DIR` (default `data/cache`); `.html` entries
  pruned on admin mutations; keep the directory writable by the service user.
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
   `/health/ready` plus login/content smoke checks.
5. Rollback: previous binary only if schema-compatible; otherwise restore the
   database backup to a recovery target and follow an approved recovery plan.
   Applied migrations are not reversed by switching binaries.
