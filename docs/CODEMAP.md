# SeedPress code map

- `src/main.sd` — server entry point: `analytics-compact [days]` CLI mode,
  applies identity + CMS + platform migrations, validates the module registry
  (identity, operations, cms, platform, dns, content, library, lms), accepts
  connections in the main loop
  and spawns per-request tasks (max 32) that borrow a PostgreSQL connection
  from the idle pool (`auth_server_request_child`, liveness probe/reconnect,
  handles returned to pool; cache hits avoid DB), resolves the active tenant
  (session membership/legacy/grant, `seedpress_tenant` cookie fail-closed),
  sets the PostgreSQL tenant GUC, loads tenant-scoped permissions, gates
  routes/navigation by tenant module activation and writes security headers
  (including tenant analytics CSP) and request analytics.
- `src/modules/html_escape.sd` — single HTML text escaper shared by CMS,
  platform and DNS modules.
- `src/modules/media_convert.sd` — optional AVIF re-encoding of raster
  images through the external `avifenc` (resolved via PATH); used by CMS media
  and the content/library/LMS asset paths.
- `src/modules/media_storage.sd` — media storage abstraction: local
  `MEDIA_DIR` default, S3-compatible SigV4 backend via `seed-libs/s3`
  (`src/deps/seedlibs/s3`; `SEEDPRESS_MEDIA_STORAGE=s3`, `SEEDPRESS_S3_*` env), object get/put/delete
  and backup/restore helpers. CMS upload/serve/delete use this instead of
  direct filesystem paths. `cms.sd` also sniffs AVIF and re-encodes raster
  uploads through the optional `avifenc` subprocess before storing them.
- `src/modules/dns.sd` — optional DNS module: dns-auth control API client
  (`SEEDPRESS_DNS_CONTROL_*` env), `dns` migrations (`dns-zones-metadata` v1:
  `seedpress_dns_zones` metadata + role permission grants), `/app/dns` UI and
  `/shared/dns*` grant handlers; no record shadow table.
- `src/modules/platform.sd` — mandatory kernel platform module (tenancy,
  memberships, per-tenant module activation, resource grants, `platform_authz_can`,
  tenant audit, request tenant resolution, route/navigation module gating,
  `/admin/platform` UI and `/shared/cms/page/:id` route declaration; migrations
  `platform-tenancy-membership` v1 and `platform-audit-tenant-defaults` v2).
- `src/modules/cms.sd` — optional CMS module (including tenant-scoped data,
  local theme package activation and template override reader, file-backed
  public HTML cache helpers with CSP sidecar and generation bump on admin
  mutations):
  - `cms_module_register`: module `cms` (depends on `identity`); permissions
    `cms.read`, `cms.write`, `cms.settings`, `cms.users`; public/admin routes.
  - `cms_migrations_register`: v1..v19 (initial content through theme
    marketplace) plus `cms-tenant-rls-v20` (tenant_id columns, tenant
    composite unique indexes/settings PK, `seedpress_tenant_id()` helper and
    FORCE RLS policies) and `cms-unified-locale-v21` (drops the separate
    `admin_locale` setting; one request locale in `seedpress.locale`); explicit
    tenant predicates on CMS queries and tenant-aware
    theme/plugin/analytics CSP/template behavior.
  - Public renderers: home/blog/page/post, taxonomy archives
    (`/category/:slug`, `/tag/:slug`), search, media, sitemap, robots, favicon,
    login, forgot-password, password reset; shared granted page
    (`cms_shared_page` for `/shared/cms/page/:id`).
  - Password reset email transport: `cms_send_reset_email` via seed-libs
    `smtp`/`tls`/`x509` (env `SEEDPRESS_SMTP_*`, PEM CA file).
  - Safe Markdown subset renderer (`cms_markdown_html`, delegating to the
    seed-libs `markdown` package), JSON-LD helpers,
    analytics event append/dashboard, JSON export, JSON/WXR/Markdown import
    (`cms_import_json`, `cms_import_wxr`, `cms_import_markdown`,
    `cms_admin_import*`).
  - Public HTML cache with `SEEDPRESS_CACHE_DIR` override and full `.html`
    prune on `cms_cache_bump()`.
  - Analytics files are per tenant (tenant 1 base path, others
    `<base>.t<id>`) and CLI compaction takes an optional tenant id.
  - Shared-memory template/i18n cache (`cms_shared_cache_init/read/bump`,
    fixed 32 × 48 KiB slots, generation invalidation) with
    `SEEDPRESS_TEMPLATE_DIR`/`SEEDPRESS_I18N_DIR` overrides.
  - Local theme packages (`theme_slug` setting, `themes/<slug>/theme.toml` +
    `templates/` overrides, `SEEDPRESS_THEMES_DIR` override, `/admin/themes`).
  - Admin handlers: content CRUD, preview, trash/restore, revisions/restore,
    media upload/alt/delete, taxonomies, menus, users/roles/sessions/reset
    links, settings/theme, analytics, export, import.
- `src/modules/docs.sd` — optional version-aware documentation MVP: migration
  `docs-schema` (`seedpress_docs_pages`, FORCE RLS), permissions
  `docs.read`/`docs.manage`/`docs.publish`, public `/docs` and
  `/docs/:version[/:slug]` (+ `/pt-br`, `/es` variants, legacy `/docs/:slug`
  redirect), admin `/admin/docs` save/publish, theme-shell rendering through
  `cms_public_document_reply`.
- `src/modules/identity.sd` — `/login` GET/POST, `/logout` POST, locale-prefixed
  auth pages (`/en|/pt-br|/es|/zh-hans/login`), optional OIDC routes when
  configured.
- `src/modules/operations.sd` — `/health/live`, `/health/ready`.
- `src/deps/seedlibs/analytics/` — `seed-libs/analytics` package (raw log format,
  `analytics_append_event`, `analytics_rollup` retention compaction,
  `analytics_day_errors*`).
- `src/deps/seedlibs/geoip/` — `seed-libs/geoip` package: bounded MaxMind DB
  reader used for optional analytics locations (`SEEDPRESS_GEOIP_DB`);
  returns country/region/city/postal, never the address.
- `templates/` — customizable application source:
  - `i18n/pt-BR.tsv`, `i18n/en.tsv`, `i18n/es.tsv`, `i18n/zh-Hans.tsv` — UI message catalogs
    loaded as `t_*` keys (public/admin/library/LMS).
  - public: `layout.html` (`<!--CONTENT-->`), `home.html`, `page.html`/`post.html`
    (`<!--BODY-->`), `blog.html`, `archive.html`, `search.html`, `login.html`,
    `forgot_password.html`, `reset_password.html`, `contact.html`,
    `login_2fa.html`, `favicon.svg`, `style.css`.
  - admin: `admin_dashboard.html`, `admin_page_form.html`,
    `admin_post_form.html`, `admin_settings.html`, `admin_media.html`,
    `admin_taxonomies.html`, `admin_menus.html`, `admin_users.html`,
    `admin_revisions.html`, `admin_analytics.html`, `admin_search.html`,
    `admin_audit.html`,
    `admin_import.html`, `admin_messages.html`, `admin_comments.html`,
    `admin_security.html`, `admin_themes.html`, `admin_editor.js`,
    `admin_media.js`.
  - `world-map.svg` — analytics world map (equirectangular, one path per
    country class), generated from Natural Earth by `tools/world-map-svg.sd`;
    `/admin/analytics/map.svg` fills `<style id="geo-fills">` and
    `<g id="geo-points">` (city dots) per range.
- `src/deps/seedlibs/{smtp,tls,x509,mlkem,mem,ecdsa}/` — `seed-libs` TLS/SMTP
  dependencies used for reset email delivery.
- `src/deps/seedlibs/sync/` — `seed-libs/sync` shared memory/atomics used by the
  template/i18n shared cache and connection pool primitives.
- `examples/auth_server/bootstrap.sd` — account bootstrap and role setup
  (`admin`: CMS read/write/settings/users + platform/DNS/library/LMS
  permissions; `editor`: read/write + library manage + LMS learn/author;
  `viewer`: read-only; password 12..1024 bytes from stdin).
- `examples/auth_server/link_identity.sd` — explicit OIDC identity linking.
- `themes/` — local theme packages (`themes/default/theme.toml` bundled;
  active theme selected by `theme_slug`).
- `data/analytics.log` (+ `.days`, `.paths`, `.refs`) — analytics raw events,
  daily summaries, path counts and UTM/referrer rows (`SEEDPRESS_ANALYTICS_LOG`
  override).
- `data/cache/` — generated public HTML cache (ignored/gitignored); version
  token + hashed HTML entries (old `.html` entries pruned on bump).
- `tools/` — Seed tool scripts (`build.sd`, `serve.sd`, `migrate.sd`,
  `auth-bootstrap.sd`, `auth-link-identity.sd`, `smoke-test.sd`,
  `platform-test.sd`, `dns-test.sd`, `content-test.sd`,
  `content-review.sd` (list/packet/record review queue helper),
  `s3-media-test.sd`, `s3-endpoint-test.sd`, `smtp-test.sd`, `load-test.sd`, `load_client.sd`,
  `hook_test_server.sd`, `smtp_test_server.sd`, `static_test_server.sd`,
  `backup.sd`, `restore.sd`, `backup-drill.sd`, `world-map-svg.sd`,
  `support/identity_config.sd`, `support/backup_lib.sd`); `analytics-compact`
  is a `build/seedpress` subcommand. `tests/platform_test.sd` covers the tenant/authz matrix;
  `tests/content_test.sd` + `tools/content-test.sd` cover content assets/
  review gate/library/LMS + certificate/RLS + presigned uploads with a loopback
  fake S3, content-review tool, and HTTP public routes on a real server;
  `tools/s3-endpoint-test.sd` is the optional real HTTPS endpoint gate
  (presigned PUT/GET + multipart + abort + cleanup under an isolated prefix).
  The seed-lang.com portal MVP consumes this app from
  `../seed-lang.com/` (theme package, `tools/seed-lang-import.sd` and
  `tools/portal-test.sd`).
- `src/deps/seedlibs/` — pinned `seed-libs v0.1.1` git dependency (seed.lock;
  includes `s3` SigV4 client); src/deps/ is ignored and never edited in place.

## Data

| Table | Purpose |
|---|---|
| `seedpress_tenants` | tenants (default id `1`/`default`): slug, name, kind, status |
| `seedpress_tenant_members` | tenant-scoped user roles/kind/status (invited/active/disabled) |
| `seedpress_tenant_modules` | per-tenant optional module activation (`cms`), config/enabled_by |
| `seedpress_resource_grants` | explicit cross-tenant resource grants (owner tenant, resource type/id, grantee user/tenant, role, expiry) |
| `seedpress_tenant_quotas` | per-tenant `max_members`, `max_zones`, `max_records_per_zone`, `requests_per_minute`, updated_at |
| `seedpress_tenant_rate_limits` | atomic fixed-minute request counter per tenant |
| `seedpress_tenant_invitations` | hashed single-use invite tokens, e-mail/role/kind, expiry, accepted/revoked timestamps |
| `seedpress_platform_limits` | global limits such as `max_tenants` (default 100) |
| `seedpress_docs_pages` | tenant-scoped versioned docs pages (version line, locale, slug, title/summary/Markdown, order/source metadata, status, release, meta) |
| `seedpress_content_uploads` / `seedpress_content_upload_parts` | multipart upload sessions (asset key/s3 key/upload id/part size/status/expiry/bytes/sha/creator) and recorded part numbers/ETags/bytes/sha (FORCE RLS) |
| `seedpress_content_assets` | tenant-scoped S3-only content assets: asset_key, s3_key, MIME, bytes, sha256, kind, language, visibility, alt, license, creator |
| `seedpress_content_reviews` | editorial review runs: content type/id, locale, content_hash, prompt/model, gates, verdict, confidence, findings, needs_human, duration, reviewer |
| `seedpress_library_items`, `_item_locales`, `_chapters`, `_item_assets`, `_downloads` | library items (book/pdf/guide/...), locale metadata, Markdown chapters, attached S3 assets, download metrics (FORCE RLS) |
| `seedpress_lms_courses`, `_course_locales`, `_sections`, `_lessons`, `_lesson_locales`, `_lesson_assets` | text-first courses/sections/lessons, locales, optional S3 media/attachment assets (FORCE RLS) |
| `seedpress_lms_quizzes`, `_questions`, `_options` | single-choice quizzes/questions/options (FORCE RLS) |
| `seedpress_lms_enrollments`, `_progress`, `_attempts`, `_certificates` | enrollment, lesson progress, quiz attempts, free verifiable certificates with S3 PDF (FORCE RLS) |
| `seedpress_dns_zones` | per-tenant DNS zone metadata (origin unique, backend kind/ref, serial, DNSSEC/NSEC3 flags, status, timestamps); records live only in dns-auth |
| `seedpress_pages` | tenant_id + page content/Markdown + slug unique per tenant, published, `published_at`, `deleted_at`, meta title/description/OG image, author/timestamps |
| `seedpress_posts` | post content/excerpt/Markdown + same fields + `featured_media_id` |
| `seedpress_settings` | tenant_id + key/value site settings (brand, SEO defaults, font, site URL) |
| `seedpress_revisions` | snapshots created before content updates/restores |
| `seedpress_redirects` | old path → new path 301 redirects after slug changes |
| `seedpress_categories`, `seedpress_tags`, `seedpress_post_categories`, `seedpress_post_tags` | post taxonomies |
| `seedpress_media` | uploaded file metadata (`stored_name` unique, MIME, bytes, alt) |
| `seedpress_menu_items` | main navigation items (label, path, position) |
| `seedpress_audit_log` | admin/control audit rows (user, tenant_id, actor_tenant_id, resource_tenant_id, action, target, detail, time) |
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
| `GET /admin/search?q=` | admin full-text search (all content statuses) | `cms.read` |
| `/api/v1/{pages,posts}` and `/:slug` (GET/POST/PUT/DELETE) | JSON API v1 | bearer token scopes |
| `GET /en`, `/en/blog`, `/en/blog/:slug`, `/en/pages/:slug`, `/en/search`, `/en/category/:slug`, `/en/tag/:slug` (and `/pt-br/...`) | same handlers with locale prefix | none |
| `GET /media/:name`, `/style.css`, `/admin-editor.js`, `/admin-media.js`, `/admin-theme-upload.js`, `/ga4-init.js`, `/favicon.svg`, `/sitemap.xml`, `/robots.txt` | public assets | none |
| `GET/POST /login`, `GET/POST /login/2fa`, `POST /logout` | identity (2FA challenge handled in `main.sd` + `cms_login_2fa_page`) | public / signed-in + CSRF |
| `GET/POST /en|/pt-br|/es|/zh-hans/login`, same for `/login/2fa` | identity with path locale (auth pages render in the path locale, else the request locale) | public |
| `GET/POST /forgot-password` (and locale prefixes) | request reset email (generic response) | public |
| `GET/POST /contact`, `/en/contact`, `/pt-br/contact` | public contact form + CSRF/antispam (handled in `main.sd` with `cms_contact_*`) | public (CSRF cookie) |
| `POST /blog/:slug/comments` (and `/en/...`, `/pt-br/...`) | public comment submit (handled in `main.sd` with `cms_comment_store`) | public (CSRF cookie) |
| `GET/POST /reset-password` (and locale prefixes) | one-time token reset | public (capability token) |
| `GET /library*`, `/library/:slug/read`, `/library/:slug/chapter/:chapter`, `/library/:slug/download/:asset` | library public catalog/item/read/chapter/download | none |
| `POST /admin/content/uploads/init|part-url|part-complete|complete|abort`, `GET /admin/content/uploads/:key` | generic multipart upload control/status | `content.upload` |
| `POST /admin/library/asset/attach`, `/admin/lms/asset/attach` | attach completed asset to library item / lesson | `library.manage` / `lms.admin` |
| `GET /docs`, `/docs/:version`, `/docs/:version/:slug` (+ `/pt-br`, `/es` variants) | versioned docs index/page with legacy `/docs/:slug` redirects | none (published pages only) |
| `GET /admin/docs`, `POST /admin/docs/save|publish` | docs admin list/edit/save/publish | `docs.manage` / `docs.publish` |
| `GET /content-asset/:key` | presigned S3 asset redirect (public/authenticated/private visibility check) | none (handler checks visibility) |
| `GET /admin/library`, `POST /admin/library/item|chapter|asset|asset/presign|asset/complete|asset/attach|review|publish` | library admin/author/upload/review/publish | `library.manage` / `library.publish` |
| `GET /learn`, `/learn/:course`, `/learn/:course/:lesson`, `/learn/dashboard`, `/certificates/:code` | LMS catalog/course/lesson/dashboard/certificate verify | none / `lms.learn` / none |
| `POST /learn/:course/enroll`, `/learn/:course/complete/:lesson`, `/learn/:course/quiz/:quiz` | LMS enrollment/progress/quiz | `lms.learn` |
| `GET /admin/lms`, `POST /admin/lms/course|section|lesson|quiz|question|asset|asset/presign|asset/complete|asset/attach|review|publish|certificate/revoke` | LMS admin/author/upload/review/publish/revoke | `lms.admin` |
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
