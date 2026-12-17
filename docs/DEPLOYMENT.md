# Linux deployment guide

This guide describes a deployment shape for the generated authenticated starter. SeedWeb remains experimental: the service, proxy, upgrades, and restore procedure still need environment-specific operational validation before production use. The generated server handles up to eight concurrent requests, with one PostgreSQL connection per request worker and a 10-second PostgreSQL statement timeout. It stops accepting while all worker slots are occupied, providing bounded concurrency and backpressure; load and shutdown behavior still need runtime validation. Place it behind a TLS-terminating reverse proxy and size database capacity for up to eight app connections.

## Build and prepare a release

Build on a compatible Linux x86-64 environment with the Seed toolchain and required native libraries. In the generated project:

```sh
tools/build.sh
```

Review and archive the source revision, `seed.lock`, `VENDORED`, and resulting binary together. Keep application configuration and credentials outside the release tree. `tools/auth-server.sh` reads `config/identity.env`; point that path to a root-managed file, for example with a symlink to `/etc/seedweb/identity.env`. Store the PostgreSQL password in the service account's `.pgpass` (mode `0600`), not in the environment file. Keep OIDC client secrets in a separately protected configuration file and set `OIDC_CONFIG_FILE` to its absolute path.

## Link an OIDC identity to a local account

The generated starter requires an operator-created mapping before OIDC sign-in.
Build the tools with `tools/build.sh`, provision the target local account with
`tools/auth-bootstrap.sh`, then link the exact identity key from the configured
authority:

```sh
# Entra with identity_mode=tenant_object:
tools/auth-link-identity.sh admin@example.test tenant_object "$ENTRA_TENANT_ID" "$ENTRA_OBJECT_ID"

# Generic OIDC with identity_mode=issuer_subject:
tools/auth-link-identity.sh admin@example.test issuer_subject "$OIDC_ISSUER" "$OIDC_SUBJECT"
```

The command selects an existing active local account by email as an explicit
operator choice. The persisted login key is `tid`/`oid` for Entra or `iss`/`sub`
for generic OIDC; the login callback never links by email. Use values from the
same trusted tenant/provider configured in `config/oidc.env`. PostgreSQL access
comes from `identity.env` and the service account's `.pgpass`. Run the command
under an authorized deployment operator account; it writes an external identity
mapping and returns no password or token material.

Set `COOKIE_SECURE=true` when users access the site through HTTPS. Keep the application listener on loopback. Configure `TRUSTED_PROXIES` in `config/identity.env` as a comma-separated list of explicit canonical IPv4/IPv6 direct proxy peers (up to 8); setting both `TRUSTED_PROXIES` and the legacy single-peer `TRUSTED_PROXY_IPV4` is refused, while empty `TRUSTED_PROXIES` falls back to `TRUSTED_PROXY_IPV4`. The app trusts forwarding headers only from a listed direct peer, parses `X-Forwarded-For` as canonical IPv4/IPv6 hops, and strips listed trusted hops right-to-left to the first client address (single-hop entries are the client). Edge proxies should overwrite untrusted client-supplied forwarding headers; internal proxies in an explicitly configured chain append the edge hop (see `tools/proxy-suite.sh` for the tested edge->inner nginx chain). The application's direct listener defaults to IPv4 loopback; set `HTTP_LISTEN_IPV6=true` in `config/identity.env` to bind only the IPv6 loopback listener on `::1`, or `HTTP_LISTEN_IPV6=dual` to bind both `127.0.0.1` and `::1` in one process (the generated wrapper passes it to the auth server).

## Service account and systemd example

Create a dedicated non-login service account and a private state directory for its home and `.pgpass`. Install the release under a versioned directory owned by root and readable by the service account. The executable should not be writable by the service account. The example below assumes `/opt/seedweb/current` is a symlink to an immutable release and the service home is `/var/lib/seedweb`:

```ini
[Unit]
Description=SeedWeb application
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=seedweb
Group=seedweb
WorkingDirectory=/opt/seedweb/current
Environment=HOME=/var/lib/seedweb
Environment=PGPASSFILE=/var/lib/seedweb/.pgpass
ExecStart=/opt/seedweb/current/tools/auth-server.sh
Restart=on-failure
RestartSec=3s
TimeoutStopSec=45s
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
ProtectSystem=strict

[Install]
WantedBy=multi-user.target
```

`TimeoutStopSec` is an operational choice, not a proven upper bound: the server stops accepting on SIGTERM and joins active request workers. Each request has bounded socket deadlines and a 10-second PostgreSQL statement timeout, but shutdown timing has not been runtime-verified. Observe shutdown under expected load before selecting the production value. The unit uses a state directory outside `/home` because `ProtectHome=true` hides home directories. Validate the unit with the target distribution's systemd before enabling it. `ProtectSystem=strict` makes the filesystem read-only to the service; add narrow writable paths only if the chosen deployment needs them.

## Reverse proxy and health checks

Terminate TLS at a maintained reverse proxy. The planned compatibility matrix covers usher, nginx, Apache httpd, and Caddy with versioned reference configurations and an automated suite (`tools/proxy-suite.sh`; see `SPECS.md` and `ROADMAP.md`). Forward HTTP to `127.0.0.1:8081`, preserve the original host and scheme, and enforce request header/body/time limits that are at least as restrictive as the application configuration. Configure the proxy to supply the `X-Forwarded-For` chain only when the app's direct peer matches `TRUSTED_PROXIES` (or the legacy `TRUSTED_PROXY_IPV4`); otherwise leave both empty. A single edge proxy should overwrite it with one canonical client IPv4/IPv6 value. Do not expose the loopback application port publicly. The neutral `seed-libs/persist` contract is implemented and contract-tested on PostgreSQL, MySQL/MariaDB, and SQLite, but the generated starter's auth/session adapters still require PostgreSQL; see the roadmap.

The starter exposes `/health/live` and `/health/ready`. Use liveness to tell whether the process responds and readiness to include its PostgreSQL availability. Check actual status codes and proxy routing after installation. Completion logs are JSON and include request ID, method, registered route key, and status; they omit raw URLs and credentials. Send stdout/stderr to the service manager or a controlled log collector, restrict access, and define retention at the host level.

## Upgrade and rollback

Build each release in a new versioned directory. Before activating it, take a database backup and preserve the current release and configuration. Review migration changes and release notes. The generated project includes tools/migrate.sh. After taking a backup, run it from the new release directory to apply the registered PostgreSQL migrations before switching the service. The server repeats the same idempotent check at startup. Applied migration SQL is immutable: a changed fingerprint aborts startup, so create a new forward migration instead. Switching the binary back does not reverse a migration. Use backward-compatible expand/contract schema changes until a rollback procedure has been exercised. Then switch the current symlink atomically, restart the service, and verify readiness and the primary login/application flow. If rollback is needed, restore the previous binary and configuration only when compatible with the current schema; otherwise restore the database backup to a separate recovery target and follow an approved recovery plan.

## Backup and restore

Back up the PostgreSQL database and deployment configuration separately. Keep `.pgpass`, identity configuration, and OIDC secrets encrypted with restricted access; do not place them in ordinary source archives. A custom-format database dump can be produced using the configured database credentials:

```sh
umask 077
pg_dump --format=custom --file="seedweb-$(date -u +%Y%m%dT%H%M%SZ).dump" --host="$PG_HOST" --port="$PG_PORT" --username="$PG_USER" "$PG_DATABASE"
```

Set those `PG_*` variables from the protected identity configuration in the backup operator's environment, including `PGSSLMODE` when the database requires TLS; do not print secrets or place a database password in command-line arguments. The password should be supplied via the protected `.pgpass`. Protect the dump as sensitive identity data. Store the corresponding release revision, lockfile, vendored manifest, and configuration version with backup metadata.

For a restore drill, create a separate empty recovery database, set its host, port, database, and user in the backup operator's environment, then restore with `pg_restore --no-owner --host="$RECOVERY_PG_HOST" --port="$RECOVERY_PG_PORT" --username="$RECOVERY_PG_USER" --dbname="$RECOVERY_PG_DATABASE" <dump-file>`. Supply its password through a restricted `.pgpass`. Start the matching application release against that database and verify readiness, account login, sessions, roles, and application records. Replace the target database only through a separately reviewed maintenance procedure. Record restore duration and verify that the restored schema matches the selected binary. A successful dump command alone does not prove recoverability.

## Automated validation

`tools/deploy-validation.sh` (in the SeedWeb source tree) generates a clean
project and exercises the documented deployment path against a disposable
Podman PostgreSQL container: `tools/build.sh`, `tools/migrate.sh`,
`tools/auth-bootstrap.sh`, `tools/auth-server.sh`, `/health/live`,
`/health/ready`, `/login`, graceful SIGTERM shutdown, `pg_dump`/`pg_restore`
into a recovery database, and restarting the generated server against the
restored database. The latest record is written to
`build/deploy-validation-latest.txt`.

When running the service account's `.pgpass` outside systemd, set
`PGPASSFILE` to its path. Do not change `HOME` merely to point libpq at
`.pgpass` in a rootless Podman environment: rootless Podman locates container
storage under `HOME`, so changing it makes later `podman exec` calls unable to
find containers started earlier.

## Current operational limits

- The generated starter caps concurrency at eight workers, each with a separate PostgreSQL connection; it has not been load-validated for production.
- Graceful signal handling stops accepts and joins active workers, but shutdown timing has not been runtime-verified.
- Proxy, systemd confinement, database upgrade, backup retention, and restore procedures must be exercised on the target Linux distribution and infrastructure.
- The framework has no stable compatibility promise yet; review `VERSIONING.md` and `RELEASE.md` before upgrading.

## References

- [systemd execution environment](https://freedesktop.org/software/systemd/man/latest/systemd.exec.html)
- [systemd service timeouts](https://freedesktop.org/software/systemd/man/latest/systemd.service.html)
- [PostgreSQL `pg_dump`](https://www.postgresql.org/docs/current/app-pgdump.html)
