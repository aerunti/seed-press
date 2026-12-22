# SeedPress — administration and accounts

## 1. Prerequisites

- PostgreSQL reachable according to `config/identity.env` (`PG_HOST`,
  `PG_PORT`, `PG_DATABASE`, `PG_USER`, `PG_SSLMODE`; defaults:
  `127.0.0.1:5432`, database and user `seedpress`).
- The wrappers build `PG_CONNINFO` without a password; libpq reads the
  password from the `.pgpass` of the account running the service (mode
  `0600`):

```text
127.0.0.1:5432:seedpress:seedpress:YOUR_PASSWORD
```

- Build: `seed tools/build.sd` (uses `SEED_LANG` or the sibling checkout
  `../../seed-lang`).
- Migrations: `seed tools/migrate.sd` (applies identity + the `cms` module
  version 1 migration, creates the tables and the default briefing content).

## 2. Create the first admin user

Bootstrap reads the password from stdin (never from an argument) and requires
**12..1024 bytes**:

```sh
read -rs -p "Admin password: " ADMIN_PASSWORD; echo
printf '%s\n' "$ADMIN_PASSWORD" | \
  seed tools/auth-bootstrap.sd admin@example.test "Administrator" admin
unset ADMIN_PASSWORD
```

The command:
1. applies the identity migration (idempotent);
2. creates/ensures the `admin` and `editor` roles and their grants;
3. creates the local account with an Argon2id hash;
4. assigns the chosen role (`admin` or `editor`).

It fails if the email already exists or the password is not 12..1024 bytes
long. Use a valid email and a strong password dedicated to this service.

### Create an editor

```sh
read -rs -p "Editor password: " EDITOR_PASSWORD; echo
printf '%s\n' "$EDITOR_PASSWORD" | \
  seed tools/auth-bootstrap.sd editor@example.test "Editor" editor
unset EDITOR_PASSWORD
```

## 3. Roles and permissions (RBAC)

| Role | Permissions | Can |
|---|---|---|
| `admin` | `cms.read`, `cms.write`, `cms.settings`, `cms.users`, `platform.tenants.read`, `platform.tenants.manage`, `platform.grants.manage`, all `dns.*` permissions | Access `/admin`, `/admin/platform`, `/app/dns`; create/edit pages/posts, settings, users; manage tenants/members/grants and DNS zones/records/DNSSEC metadata |
| `editor` | `cms.read`, `cms.write`, `dns.zone.read`, `dns.record.read`, `dns.record.write` | Access `/admin` and `/app/dns`; create/edit pages/posts and DNS records; receives `403` on `/admin/settings`, `/admin/platform` and DNS zone metadata/DNSSEC actions unless membership/grant grants them |
| `viewer` | `cms.read`, `dns.zone.read`, `dns.record.read` | Read-only account; useful for external/shared users (platform migration/bootstrap ensure the role) |

Permissions are checked by the platform module (`platform_user_permissions`
per active tenant) plus `WebModuleRegistry` route/module gating on every
request; bootstrap assigns the global role to the user and migration seeds
their default-tenant (tenant `1`) membership. In single-tenant mode this is
invisible and behaves like the original global RBAC. For extra roles in an
existing database use administrative SQL (tables `seedweb_users`,
`seedweb_user_roles`, `seedweb_roles`, `seedweb_role_permissions`,
`seedpress_tenant_members`) or bootstrap with `admin`, `editor` or `viewer`.
The platform tenant/member/grant UI is documented below. Idempotent example to make a user an `editor`:

```sql
INSERT INTO seedweb_user_roles (user_id, role_key, created_at)
SELECT id, 'editor', CAST(EXTRACT(EPOCH FROM CLOCK_TIMESTAMP()) AS BIGINT)
  FROM seedweb_users WHERE lower(email) = lower('user@example.test')
ON CONFLICT (user_id, role_key) DO NOTHING;
```

## 3.1 Managing users in the admin UI

`/admin/users` requires `cms.users` (granted to `admin`; editors receive `403`).
Administrators can create accounts (password 12..1024 bytes), switch roles
between `admin`/`editor`, deactivate/reactivate (self-deactivation and removing
the last active admin are refused), revoke all sessions, and generate a
single-use password reset link valid for 30 minutes. The reset link is shown
once on the users page for the admin to copy/send. Users can also request a
link at `/forgot-password`; when SMTP env vars are configured the server sends
the link via SMTP (implicit TLS, default port 465) and always shows the same
generic response. The user opens `/reset-password?token=...`, sets a new
password, and all old sessions are revoked. Tokens are stored hashed and
rejected after use, expiry or account deactivation.

## 3.2 Platform module, tenants and shared access

- **Default tenant**: migration `platform-tenancy-membership` seeds tenant
  `1` (`slug=default`) and enables `cms` for it; existing `seedweb_user_roles`
  users become active members of tenant `1`. Single-site deployments keep
  using tenant `1` without any extra setup.
- **Control UI** (`/admin/platform`, permission `platform.tenants.read`):
  - switch organization via `seedpress_tenant` cookie (or select any
    accessible tenant in the form; an inaccessible/malformed cookie fails
    closed with `403`);
  - create organizations (slug/name/kind; creator becomes active `admin`
    member);
  - add/remove members by e-mail with a role from `seedweb_roles` and kind
    `internal`/`external`/`guest`;
  - enable/disable the optional `cms` module per tenant (disable hides
    `/admin` and public CMS routes with `404`, preserving data; re-enable
    restores it; core modules always active);
  - grant/revoke resource access (`cms.page` or `dns.zone`) to a user's
    e-mail with a role; grants have optional expiry backend support and are
    evaluated by `platform_authz_can`; revoking removes only that grant.
- **Shared resource access**: a user with a valid grant (even without tenant
  membership) can open `GET /shared/cms/page/:id` while signed in; the handler
  checks the owner tenant's `cms` module and `platform_authz_can`, renders
  only that published page in owner-tenant context, and writes a
  `cms.page.shared_read` audit row under the owner tenant with actor tenant
  recorded. Sibling resource ids, expired/revoked grants and disabled modules
  return `404`.
- **Audit**: platform mutations write tenant-aware rows
  (`tenant_id`, `actor_tenant_id`, `resource_tenant_id`); cross-tenant reads
  are recorded under the affected owner tenant.

## 3.2.1 Analytics per tenant

Internal analytics are stored per tenant: tenant `1` keeps
`$SEEDPRESS_ANALYTICS_LOG` (default `data/analytics.log`) and other tenants
use `<base>.t<id>` (plus their own `.refs`/`.days` summaries). The dashboard,
JSON/CSV export and compaction read only the active tenant's files, and the
CLI accepts an optional tenant id:
`build/seedpress analytics-compact 30 2`. Existing historical lines remain
tenant `1`.

## 3.3 DNS module

- Enable the optional `dns` module per tenant in `/admin/platform` (default
  tenant starts with DNS disabled). `dns-auth` must expose its loopback control
  API and SeedPress must receive `SEEDPRESS_DNS_CONTROL_HOST` (must be
  `127.x.x.x`), `SEEDPRESS_DNS_CONTROL_PORT` and
  `SEEDPRESS_DNS_CONTROL_TOKEN` (same token as `admin_token` in `auth.conf`).
- `/app/dns` (`dns.zone.read`) lists the tenant's `seedpress_dns_zones`; a
  zone must already exist and be writable in `dns-auth`. Registering it stores
  only metadata (origin/backend/serial/DNSSEC/status) and verifies it through
  the control API; there is no record shadow table. `/app/dns/zone?origin=...`
  shows live records from `dns-auth` and lets roles with `dns.record.write`
  add/replace/delete RRsets (A/AAAA/NS/CNAME/PTR/MX/TXT/SRV/CAA/DS); SOA and
  generated DNSSEC records are protected. `dns.zone.write` clears the packet
  cache; `dns.dnssec.manage` updates DNSSEC/NSEC3 flags/status metadata.
- `/shared/dns` and `/shared/dns/:origin` are the restricted external view:
  only zones with an unexpired explicit grant in the owning tenant, whose
  `dns` module is enabled, are visible; sibling/non-granted zones return
  `404`. A grant using a role with `dns.record.write` (e.g. `editor`) also
  permits scoped RRset writes through `/shared/dns/record`; a `viewer` grant
  is read-only and write attempts fail closed. Disabling `dns` for the owner
  hides routes/shared views while preserving metadata.
- Every mutation is audited (`dns.zone.register`, `dns.zone.meta`,
  `dns.zone.cache_clear`, `dns.record.add/replace/delete`,
  `dns.zone.shared_read`) under the owner tenant with actor tenant recorded.

## 3.4 Quotas, rate limits and invitations

- `/admin/platform` now shows and edits per-tenant quotas
  (`max_members`, `max_zones`, `max_records_per_zone`,
  `requests_per_minute`). Defaults: 100 members, 20 DNS zones, 500 counted
  records per zone, unlimited requests (`0`). A global `max_tenants` limit
  (default 100, table `seedpress_platform_limits`, key `max_tenants`) is
  checked on tenant creation. Member adds, pending invitations and invitation
  acceptance enforce `max_members`; DNS zone registration enforces `max_zones`;
  RRset add/replace enforces `max_records_per_zone` (counts non-SOA and
  non-apex-NS records; replacing an existing RRset at the limit is allowed).
  When `requests_per_minute > 0`, requests for that active tenant use an
  atomic fixed-minute counter and return `429 Too Many Requests` with
  `Retry-After: 60` after the limit; other tenants are independent. Anonymous
  cookie-less default-tenant public file-cache hits bypass DB dispatch and are
  not counted.
- Invite flow: on `/admin/platform` use **Criar convite** (e-mail, role,
  kind). The single-use link `/invite/<token>` is shown once; only its
  SHA-256 hash is stored, with 7-day expiry. The invited signed-in user must
  have a matching active e-mail; opening shows a CSRF-protected **Aceitar
  convite** action that activates the membership (`seedpress_tenant_members`,
  status active, role/kind from invitation), marks the invitation accepted and
  audits `invite.accept` under the tenant. Revoked, accepted or expired
  invitations fail closed (`410`/`404`); wrong e-mail is `403`. Admins can
  revoke pending invitations from the list; `invite.create`/`invite.revoke`
  are audited. Audit retention pruning (`/admin/audit` or
  `platform_audit_prune`) deletes only the active tenant's old rows.
- Backup/restore drill covers multiple tenants and volume; external security
  audit remains a manual owner gate before stable release.

## 4. Login and operations

- `GET /login` shows the form in the site layout; `POST /login` requires CSRF
  (`seedweb_csrf` cookie + `csrf` field), applies per-IP login throttling and
  creates an 8-hour revocable session.
- Unauthenticated access to `/admin*` redirects `303` to `/login`.
- `POST /logout` requires CSRF and ends the session; it then redirects to `/`.
- **i18n**: English is the default original language. Settings
  `default_locale` and `supported_locales` accept `en`, `pt-BR`, `es`,
  `zh-Hans` (defaults `en`, `en,pt-BR,es`). Public pages and the admin panel
  share one request locale: prefixed `/pt-br/...`/`/es/...`/`/en/...` routes
  pin it, then the `seedpress_lang` cookie, then `Accept-Language`, then
  `default_locale`. There is no separate admin language: the language chosen on
  the site also renders `/admin` (catalog `i18n/<locale>.tsv`, all
  `admin_*.html` templates and validation/error messages via `admin_err_*`
  keys). Seeded content and settings are English with 301 redirects from old
  Portuguese slugs; original Portuguese content is seeded as pt-BR
  translations. Public locales include `es` (Spanish catalog, `/es/...` routes,
  ES content-translation tab, language switcher when `es` is listed in
  `supported_locales`). Public routes are also available under `/pt-br/...`
  and `/en/...`; visiting a prefixed route stores the choice in the
  `seedpress_lang` cookie. The content edit form exposes PT-BR/EN links to edit
  translations (stored in translation tables) and preview them. UI catalogs live
  in `i18n/<locale>.tsv` and are cached in process memory; any admin mutation
  invalidates the template/i18n cache (restart also does).
- The panel (`/admin`) lists pages/posts (with scheduled/draft/published
  status and trash restore), media library, categories/tags, menu, users,
  analytics, JSON export and `/admin/import`. Content import accepts the
  SeedPress JSON export, WordPress WXR or Markdown with optional front matter
  (500 KB max), shows a dry-run report first, then requires checking
  "Confirmar importação" to write; existing slugs are updated, HTML is
  converted to safe Markdown and external media is not fetched. The WYSIWYG editor saves Markdown; pages/posts
  support scheduled publishing, preview, revisions, soft delete/restore, slug
  change 301 redirects and SEO/OG metadata. Settings cover site name, tagline,
  site URL, `#RRGGBB` theme color, font family, logo/favicon/social image URLs,
  hero, footer and blog title.
- Media uploads accept PNG/JPEG/GIF/WebP/PDF up to 500 KB (magic bytes checked;
  SVG/executables rejected), stored under `data/media` (`MEDIA_DIR` override)
  or S3-compatible object storage (`SEEDPRESS_MEDIA_STORAGE=s3` plus
  `SEEDPRESS_S3_*` env configuration; see `docs/DEPLOYMENT.md`) and served at
  `/media/<stored-name>`; the admin form uses `admin_media.js` to hex-encode
  the file for the urlencoded POST. Backup/restore snapshots S3 objects under
  the configured prefix into `media.tar.gz` and re-uploads them on restore
  when S3 mode is active; switching an existing local media library to S3 does
  not migrate old files automatically.
- **2FA (TOTP)**: each user manages their own 2FA at `/admin/security`
  (`cms.read`): “Configurar 2FA” shows a Base32 secret and `otpauth://` URI;
  confirm with a 6-digit code to enable. When enabled, login asks for the code
  at `/login/2fa` after the password (5-minute challenge, max 5 attempts).
  Confirming 2FA shows 8 single-use recovery codes (`XXXXX-XXXXX`) once;
  login accepts a TOTP code or a recovery code. Regenerating codes or disabling
  requires a valid current TOTP code. Administrators can reset another user's
  2FA from `/admin/users` (“Resetar 2FA”, audited); self-reset uses a current
  TOTP code on `/admin/security`.
- **Local themes**: `/admin/themes` (`cms.settings`) lists `default` plus
  directories under `themes/<slug>/` containing `theme.toml` and optional
  `templates/` overrides for tenant `1`; other tenants use
  `themes/tenant-<id>/`, so uploaded themes are not shared across tenants; activate with the button (CSRF, audited, caches
  invalidated). Restart also reloads `theme_slug` from settings. Upload a new
  theme as an uncompressed ZIP (≤256 KB: `theme.toml` + allowlisted
  `templates/` files) with a new slug; traversal/compressed/duplicate packages
  are rejected before writing. `/admin/themes?marketplace=1` lists themes from
  the PR-based registry repository `aerunti/seedpress-themes`
  (`theme_registry_url` in settings; HTTPS or loopback HTTP); `Instalar`
  downloads the same-host `.zip.hex` package, validates and writes it, and
  audits `theme.install_remote`. Empty setting disables the marketplace.
- **Audit retention**: `/admin/audit` (`cms.users`) lists the last 100 actions
  and lets administrators save `audit_retention_days` (1..3650) and prune older
  rows with CSRF; both actions are audited.
- **Comments**: enable “Comentários” (On/Off) in `/admin/settings`; post pages
  then show approved comments and a form. New comments are stored pending and
  moderated at `/admin/comments` (`cms.write`): approve, move back to pending
  or delete (CSRF + audit). Comments are escaped and not cached. An optional
  “E-mail para notificar novos comentários” in `/admin/settings` sends a
  notification via the configured SMTP when a pending comment arrives
  (failures are logged; storage still succeeds). Optional “URL de moderação
  externa de comentários” + secret in `/admin/settings` POSTs new comments to
  an external JSON endpoint returning `{"action":"approve|spam|pending"}`;
  spam is stored hidden for admin review, errors fall back to pending.
- Contact messages arrive via public `/contact` and are moderated at
  `/admin/messages` (`cms.write`): the list shows name/e-mail/subject/body/time
  and status `new`/`read`, with mark read/unread/delete actions (CSRF + audit).
  Messages are stored in PostgreSQL; optional “E-mail para notificar mensagens
  de contato” in `/admin/settings` sends a notification via configured SMTP
  (failures logged, storage still succeeds).
- Internal analytics lives at `/admin/analytics` (`cms.read`), reading
  `data/analytics.log` (`SEEDPRESS_ANALYTICS_LOG` override): total/today
  views, anonymous daily visitors, errors, top paths and per-day counts, with
  `7 dias` / `30 dias` / `Tudo` filters, top UTM sources/referrers/campaigns
  per range, and JSON/CSV export links
  (`/admin/analytics/export?format=json|csv&range=...`). `/admin/settings`
  also edits optional outbound webhook hooks: `hook_url`, `hook_secret` and
  comma-separated `hook_events` (`contact.received`, `comment.pending`,
  `comment.approved`); events POST JSON with HMAC-SHA256 signature.
- **Privacy/cookies**: `/admin/settings` edits `privacy_text` (Markdown for
  `/privacy`/localized privacy pages; empty uses the localized default) and
  `cookie_notice_enabled` (`0|1`) / `cookie_notice_text` (optional public cookie
  banner, empty uses localized default). Labels/hints are localized; the
  banner is hidden in admin/login/reset pages and stores only the client-side
  `seedpress_cookie_ok=1` preference cookie.
- **Local plugins**: `plugins_enabled` in `/admin/settings` is a comma-separated
  allowlist of plugins compiled into the binary (`src/modules/plugins.sd`;
  currently `sample`). Plugins expose content, public HTML and audit event
  hooks; unknown/invalid names are rejected (`admin_err_plugins`). No dynamic
  plugin upload/loading.
  `/admin/settings` offers optional Plausible/Umami Cloud/GA4 snippet (off by default; GA4 uses
  a validated `G-...` ID and a local `/ga4-init.js`; enabling any loads a
  third-party script and requires consent/LGPD documentation). Administrators
  (`cms.settings`) can set `analytics_retention_days` (1..365) and click
  “Compactar log bruto agora”; summaries `.days`/`.paths` are preserved while
  old raw events are removed.
- Password reset email env: `SEEDPRESS_SMTP_HOST`, `SEEDPRESS_SMTP_PORT`
  (default 465), `SEEDPRESS_SMTP_USER` (optional), `SEEDPRESS_SMTP_PASSWORD`,
  `SEEDPRESS_SMTP_FROM`, `SEEDPRESS_SMTP_CA_FILE` (default `data/mail-ca.pem`);
  never commit these values.
- Backup/restore: `seed tools/backup.sd [OUT_DIR]` writes `db.dump`,
  optional `media.tar.gz` and `checksums.sha256`; `seed tools/restore.sd
  BACKUP_DIR [CONNINFO]` verifies checksums and restores DB + media;
  `seed tools/backup-drill.sd` exercises the full flow with a disposable
  PostgreSQL container. Use matching `pg_dump`/`pg_restore` versions in
  production (the script tolerates only the known PG18 `transaction_timeout`
  skew against PG16).
- Start the service with `seed tools/serve.sd` (port/config in
  `config/identity.env`) or run `tools/serve.sd` under supervision. In
  production use `COOKIE_SECURE=true` and `TRUSTED_PROXIES` behind the TLS
  proxy.

### OIDC (optional, inherited from the SeedWeb starter)

Copy `config/oidc.env.example` to a private file, configure provider, client,
secret and `redirect_uri`, and point `OIDC_CONFIG_FILE` in
`config/identity.env`. OIDC login only enters active accounts previously
linked by an operator via `tools/auth-link-identity.sd` (never matches by
email).

## 4.1 Demo credentials

The local demo in this workspace uses `admin@example.test` /
`seedpress-demo` and `editor@example.test` / `seedpress-demo`, with a
disposable PostgreSQL at `127.0.0.1:55432`. These credentials are for
laboratory use only; remove or change them in any real environment.
