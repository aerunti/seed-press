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

- Build: `bash tools/build.sh` (uses `SEED_LANG` or the sibling checkout
  `../../seed-lang`).
- Migrations: `bash tools/migrate.sh` (applies identity + the `cms` module
  version 1 migration, creates the tables and the default briefing content).

## 2. Create the first admin user

Bootstrap reads the password from stdin (never from an argument) and requires
**12..1024 bytes**:

```sh
read -rs -p "Admin password: " ADMIN_PASSWORD; echo
printf '%s\n' "$ADMIN_PASSWORD" | \
  bash tools/auth-bootstrap.sh admin@example.test "Administrator" admin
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
  bash tools/auth-bootstrap.sh editor@example.test "Editor" editor
unset EDITOR_PASSWORD
```

## 3. Roles and permissions (RBAC)

| Role | Permissions | Can |
|---|---|---|
| `admin` | `cms.read`, `cms.write`, `cms.settings` | Access `/admin`, create/edit pages and posts, change settings at `/admin/settings` |
| `editor` | `cms.read`, `cms.write` | Access `/admin`, create/edit pages and posts; receives `403` on `/admin/settings` (GET and POST) |

Permissions are checked in `WebModuleRegistry` on every request; bootstrap
assigns the role to the user. There is no user/role management UI in this MVP:
to grant or remove a role in an existing database, use administrative SQL
directly (tables `seedweb_users`, `seedweb_user_roles`, `seedweb_roles`,
`seedweb_role_permissions`) or create another account with the desired role via
bootstrap. Idempotent example to make a user an `editor`:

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

## 4. Login and operations

- `GET /login` shows the form in the site layout; `POST /login` requires CSRF
  (`seedweb_csrf` cookie + `csrf` field), applies per-IP login throttling and
  creates an 8-hour revocable session.
- Unauthenticated access to `/admin*` redirects `303` to `/login`.
- `POST /logout` requires CSRF and ends the session; it then redirects to `/`.
- **i18n**: English is the default original language. Settings
  `default_locale`, `supported_locales` and `admin_locale` accept `en`,
  `pt-BR`, `es` (defaults `en`, `en,pt-BR,es`, `en`). Prefixed
  `/pt-br/...`/`/es/...`/`/en/...` routes pin the language; unprefixed routes
  auto-detect from `Accept-Language` (or `seedpress_lang` cookie) and fall back
  to English. Seeded content and settings are English with 301 redirects from
  old Portuguese slugs; original Portuguese content is seeded as pt-BR
  translations.
  `admin_locale` selects the admin panel language (`pt-BR`, `en` or `es`;
  catalog `i18n/<locale>.tsv`, all `admin_*.html` templates and admin
  validation/error messages via `admin_err_*` keys). Public locales include
  `es` (Spanish catalog, `/es/...` routes, ES content-translation tab,
  language switcher when `es` is listed in `supported_locales`).
  Public routes are also available under `/pt-br/...` and `/en/...`; the content
  edit form exposes PT-BR/EN links to edit translations (stored in translation
  tables) and preview them. UI catalogs live in `i18n/<locale>.tsv` and are
  cached in process memory; any admin mutation invalidates the template/i18n
  cache (restart also does).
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
  and served at `/media/<stored-name>`; the admin form uses `admin_media.js`
  to hex-encode the file for the urlencoded POST.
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
  `templates/` overrides; activate with the button (CSRF, audited, caches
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
- Backup/restore: `bash tools/backup.sh [OUT_DIR]` writes `db.dump`,
  optional `media.tar.gz` and `checksums.sha256`; `bash tools/restore.sh
  BACKUP_DIR [CONNINFO]` verifies checksums and restores DB + media;
  `bash tools/backup-drill.sh` exercises the full flow with a disposable
  PostgreSQL container. Use matching `pg_dump`/`pg_restore` versions in
  production (the script tolerates only the known PG18 `transaction_timeout`
  skew against PG16).
- Start the service with `bash tools/auth-server.sh` (port/config in
  `config/identity.env`) or run `tools/auth-server.sh` under supervision. In
  production use `COOKIE_SECURE=true` and `TRUSTED_PROXIES` behind the TLS
  proxy.

### OIDC (optional, inherited from the SeedWeb starter)

Copy `config/oidc.env.example` to a private file, configure provider, client,
secret and `redirect_uri`, and point `OIDC_CONFIG_FILE` in
`config/identity.env`. OIDC login only enters active accounts previously
linked by an operator via `tools/auth-link-identity.sh` (never matches by
email).

## 4.1 Demo credentials

The local demo in this workspace uses `admin@example.test` /
`seedpress-demo` and `editor@example.test` / `seedpress-demo`, with a
disposable PostgreSQL at `127.0.0.1:55432`. These credentials are for
laboratory use only; remove or change them in any real environment.
