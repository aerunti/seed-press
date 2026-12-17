# SeedPress code map

- `src/main.sd` — server entry point: `analytics-compact [days]` CLI mode,
  applies identity + CMS migrations,
  validates the module registry (identity, operations, cms), accepts
  connections in the main loop and spawns per-request tasks (max 32) that
  borrow a PostgreSQL connection from the idle pool (`auth_server_request_child`,
  liveness probe/reconnect, handles returned to pool; cache hits avoid DB),
  loads sessions/permissions per request, writes security headers and records
  public pageviews for internal analytics.
- `src/modules/cms.sd` — CMS module (including local theme package activation
  and template override reader, file-backed public HTML cache helpers and
  generation bump on admin mutations):
  - `cms_module_register`: module `cms` (depends on `identity`); permissions
    `cms.read`, `cms.write`, `cms.settings`, `cms.users`; public/admin routes.
  - `cms_migrations_register`: `cms-initial` (v1: pages/posts/settings/seeds)
    and `cms-content-v2` (v2: lifecycle columns, revisions, redirects,
    categories/tags/mappings, media, menu items, audit log, password resets,
    extra settings, admin `cms.users` grant).
  - Public renderers: home/blog/page/post, taxonomy archives
    (`/category/:slug`, `/tag/:slug`), search, media, sitemap, robots, favicon,
    login, forgot-password, password reset.
  - Password reset email transport: `cms_send_reset_email` via vendored
    `smtp`/`tls`/`x509` (env `SEEDPRESS_SMTP_*`, PEM CA file).
  - Safe Markdown subset renderer (`cms_markdown_html`), JSON-LD helpers,
    analytics event append/dashboard, JSON export, JSON/WXR/Markdown import
    (`cms_import_json`, `cms_import_wxr`, `cms_import_markdown`,
    `cms_admin_import*`).
  - Public HTML cache with `SEEDPRESS_CACHE_DIR` override and full `.html`
    prune on `cms_cache_bump()`.
  - Shared-memory template/i18n cache (`cms_shared_cache_init/read/bump`,
    fixed 32 × 24 KiB slots, generation invalidation) with
    `SEEDPRESS_TEMPLATE_DIR`/`SEEDPRESS_I18N_DIR` overrides.
  - Local theme packages (`theme_slug` setting, `themes/<slug>/theme.toml` +
    `templates/` overrides, `SEEDPRESS_THEMES_DIR` override, `/admin/themes`).
  - Admin handlers: content CRUD, preview, trash/restore, revisions/restore,
    media upload/alt/delete, taxonomies, menus, users/roles/sessions/reset
    links, settings/theme, analytics, export, import.
- `src/modules/identity.sd` — `/login` GET/POST, `/logout` POST, optional OIDC
  routes when configured.
- `src/modules/operations.sd` — `/health/live`, `/health/ready`.
- `src/analytics/` — vendored `seed-libs/analytics` package (raw log format,
  `analytics_append_event`, `analytics_rollup` retention compaction,
  `analytics_day_errors*`).
- `templates/` — customizable application source:
  - `i18n/pt-BR.tsv`, `i18n/en.tsv`, `i18n/es.tsv` — UI message catalogs
    loaded as `t_*` keys (es public catalog overlays pt-BR fallback).
  - public: `layout.html` (`<!--CONTENT-->`), `home.html`, `page.html`/`post.html`
    (`<!--BODY-->`), `blog.html`, `archive.html`, `search.html`, `login.html`,
    `forgot_password.html`, `reset_password.html`, `contact.html`,
    `login_2fa.html`, `favicon.svg`, `style.css`.
  - admin: `admin_dashboard.html`, `admin_page_form.html`,
    `admin_post_form.html`, `admin_settings.html`, `admin_media.html`,
    `admin_taxonomies.html`, `admin_menus.html`, `admin_users.html`,
    `admin_revisions.html`, `admin_analytics.html`, `admin_audit.html`,
    `admin_import.html`, `admin_messages.html`, `admin_comments.html`,
    `admin_security.html`, `admin_themes.html`, `admin_editor.js`,
    `admin_media.js`.
- `src/smtp/`, `src/tls/`, `src/x509/`, `src/mlkem/`, `src/mem/`, `src/ecdsa/`
  — vendored `seed-libs` TLS/SMTP dependencies used for reset email delivery.
- `src/sync/` — vendored `seed-libs/sync` shared memory/atomics used by the
  template/i18n shared cache and connection pool primitives.
- `examples/auth_server/bootstrap.sd` — account bootstrap and role setup
  (`admin`: read/write/settings/users; `editor`: read/write; password 12..1024
  bytes from stdin).
- `examples/auth_server/link_identity.sd` — explicit OIDC identity linking.
- `themes/` — local theme packages (`themes/default/theme.toml` bundled;
  active theme selected by `theme_slug`).
- `data/analytics.log` (+ `.days`, `.paths`, `.refs`) — analytics raw events,
  daily summaries, path counts and UTM/referrer rows (`SEEDPRESS_ANALYTICS_LOG`
  override).
- `data/cache/` — generated public HTML cache (ignored/gitignored); version
  token + hashed HTML entries (old `.html` entries pruned on bump).
- `tools/` — Seed tool scripts (`build.sd`, `serve.sd`, `migrate.sd`,
  `auth-bootstrap.sd`, `auth-link-identity.sd`, `smoke-test.sd`, `smtp-test.sd`,
  `load-test.sd`, `load_client.sd`, `hook_test_server.sd`,
  `smtp_test_server.sd`, `static_test_server.sd`, `backup.sd`, `restore.sd`,
  `backup-drill.sd`, `support/identity_config.sd`, `support/backup_lib.sd`);
  `analytics-compact` is a `build/seedpress` subcommand.
- `src/<package>/` — vendored SeedWeb/seed-libs snapshot (`seed.lock`,
  `VENDORED`); do not edit application logic there.

## Data

| Table | Purpose |
|---|---|
| `seedpress_pages` | page content/Markdown + slug, published, `published_at`, `deleted_at`, meta title/description/OG image, author/timestamps |
| `seedpress_posts` | post content/excerpt/Markdown + same fields + `featured_media_id` |
| `seedpress_settings` | key/value site settings (brand, SEO defaults, font, site URL) |
| `seedpress_revisions` | snapshots created before content updates/restores |
| `seedpress_redirects` | old path → new path 301 redirects after slug changes |
| `seedpress_categories`, `seedpress_tags`, `seedpress_post_categories`, `seedpress_post_tags` | post taxonomies |
| `seedpress_media` | uploaded file metadata (`stored_name` unique, MIME, bytes, alt) |
| `seedpress_menu_items` | main navigation items (label, path, position) |
| `seedpress_audit_log` | admin action audit rows (user, action, target, time) |
| `seedpress_password_resets` | one-time hashed password reset tokens (30 min) |
| `seedpress_contact_messages` | public contact form messages (name/email/subject/body, status new/read, hashed client key, timestamps; migration `cms-contact-v4`) |
| settings | `contact_notify_email` (optional SMTP contact notification), `hook_*` runtime webhook settings, `comment_moderation_url/secret` (v13/v14/v15) |
| `seedpress_comments` | moderated post comments (post_id, author/body, pending/approved, hashed client key, timestamps; migration `cms-comments-v11`) |
| `seedpress_user_totp` | per-user TOTP secret + confirmed flag (migration `cms-security-v6`) |
| `seedpress_login_challenges` | hashed short-lived 2FA login challenges with attempt counter (5 min, max 5) |
| `seedpress_user_recovery_codes` | hashed single-use 2FA recovery codes (migration `cms-recovery-v8`) |
| `seedpress_page_translations` / `seedpress_post_translations` | per-locale translated title/body/excerpt/meta rows (migration `cms-i18n-v3`) |

## Routes and permissions

| Method + path | Handler | Permission |
|---|---|---|
| `GET /`, `/blog`, `/blog/:slug`, `/pages/:slug`, `/search`, `/category/:slug`, `/tag/:slug` | public CMS (default locale) | none |
| `GET /en`, `/en/blog`, `/en/blog/:slug`, `/en/pages/:slug`, `/en/search`, `/en/category/:slug`, `/en/tag/:slug` (and `/pt-br/...`) | same handlers with locale prefix | none |
| `GET /media/:name`, `/style.css`, `/admin-editor.js`, `/admin-media.js`, `/admin-theme-upload.js`, `/ga4-init.js`, `/favicon.svg`, `/sitemap.xml`, `/robots.txt` | public assets | none |
| `GET/POST /login`, `GET/POST /login/2fa`, `POST /logout` | identity (2FA challenge handled in `main.sd` + `cms_login_2fa_page`) | public / signed-in + CSRF |
| `GET/POST /forgot-password` | request reset email (generic response) | public |
| `GET/POST /contact`, `/en/contact`, `/pt-br/contact` | public contact form + CSRF/antispam (handled in `main.sd` with `cms_contact_*`) | public (CSRF cookie) |
| `POST /blog/:slug/comments` (and `/en/...`, `/pt-br/...`) | public comment submit (handled in `main.sd` with `cms_comment_store`) | public (CSRF cookie) |
| `GET/POST /reset-password` | one-time token reset | public (capability token) |
| `GET /health/live`, `/health/ready` | operations | none |
| `GET /admin` | dashboard | `cms.read` |
| `GET/POST /admin/pages*`, `/admin/posts*` (incl. delete/restore, preview, revisions) | content lifecycle | `cms.write` |
| `GET /admin/media`, `POST /admin/media*` (upload/alt/delete) | media | `cms.write` |
| `GET/POST /admin/taxonomies`, `/admin/menus` | organization/navigation | `cms.write` |
| `GET/POST /admin/settings` | brand/theme/SEO settings | `cms.settings` |
| `GET/POST /admin/themes` | local theme package list/activate | `cms.settings` |
| `GET /admin/analytics`, `/admin/analytics/export`, `/admin/export` | stats/range views/JSON-CSV export | `cms.read` |
| `POST /admin/analytics` | save retention days / compact raw log | `cms.settings` (CSRF) |
| `GET/POST /admin/import` | JSON/WXR/Markdown content import (dry-run + confirm) | `cms.write` |
| `GET/POST /admin/messages` | contact messages inbox (read/unread/delete) | `cms.write` |
| `GET/POST /admin/comments` | moderated comments inbox (approve/pending/delete) | `cms.write` |
| `GET/POST /admin/users` | users, roles, status, sessions, reset links | `cms.users` |
| `GET/POST /admin/audit` | audit log, retention setting and prune | `cms.users` |
| `GET/POST /admin/security` | own-account TOTP enrollment/confirm/disable | `cms.read` |
