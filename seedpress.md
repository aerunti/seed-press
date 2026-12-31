---
name: seedpress
description: Practical guide for AI agents working on SeedPress (Seed + SeedWeb CMS): architecture, data model, routes/RBAC, admin/WYSIWYG Markdown flow, media/SEO/users/analytics, customization, build/migrate/bootstrap/tests, and security rules.
---

# SeedPress AI agent skill

SeedPress is a basic CMS built on Seed + SeedWeb: an institutional site
template (predefined briefing/layout), pages and blog posts stored in
PostgreSQL as Markdown, an authenticated admin with RBAC, a media library,
editorial workflow, SEO and theme settings. It is an adaptable starting point,
not a hardened stable release.

Read this file, `docs/PRD.md`, `docs/SPECS.md`, `docs/ROADMAP.md` and
`docs/SECURITY.md` before changing code. Read `docs/ADMIN.md` for
account/bootstrap/backup operations and `docs/CODEMAP.md` for the file/route
map. For the planned generic content modules read `docs/LIBRARY-LMS-PLAN.md`
and `docs/REVIEWER-AGENT-PROMPT.md`.

## Project layout

- `src/main.sd` — server entry point: applies identity + CMS + platform
  migrations, opens one DB connection per request, resolves active tenant
  (membership/legacy/grant, fail-closed `seedpress_tenant` cookie), sets tenant
  GUC, loads tenant permissions, resolves routes via `WebModuleRegistry` with
  per-tenant module gating, dispatches to `cms_handle`/`platform_handle`, adds
  security headers (tenant-aware CSP, frame deny, referrer policy, nosniff,
  no-store) and records public pageviews via `cms_analytics_record`.
- `src/modules/html_escape.sd` — single HTML escaper used by CMS/platform/DNS
  UI code; do not add another copy.
- `src/modules/media_storage.sd` — media storage backend abstraction: local
  `MEDIA_DIR` default or S3-compatible `SEEDPRESS_S3_*` (`seed-libs/s3`
  SigV4 client); used by CMS media upload/serve/delete and backup/restore.
- `src/modules/dns.sd` — optional DNS module (tenant activation `dns`):
  loopback JSON control client for `dns-auth`, `seedpress_dns_zones`
  metadata migration, `/app/dns` zone/record UI, shared grant views
  `/shared/dns*`; env `SEEDPRESS_DNS_CONTROL_HOST` (loopback only),
  `SEEDPRESS_DNS_CONTROL_PORT`, `SEEDPRESS_DNS_CONTROL_TOKEN`. No shadow
  record table; all record operations go through dns-auth and are audited.
- `src/modules/platform.sd` — mandatory kernel platform module: tenants,
  memberships, per-tenant module activation, resource grants,
  `platform_authz_can`, tenant audit, request tenant resolution, route/nav
  module gating, `/admin/platform` UI and `/shared/cms/page/:id` route. Never
  bypass this module with ad-hoc role/tenant checks for new modules.
- Generic content modules (MVP implemented 2026-12-20; plan/limitations in
  `docs/LIBRARY-LMS-PLAN.md`, prompt in `docs/REVIEWER-AGENT-PROMPT.md`):
  core `src/modules/content.sd` (S3-only assets `seedpress_content_assets`,
  `seedpress_content_reviews`, upload sessions/parts + `/admin/content/uploads/*`
  multipart presigned flow, permission `content.upload`, presigned
  `/content-asset/:key`, locales en/pt-BR/es/zh-Hans, version lines 0.x/1.x),
  optional `src/modules/library.sd`
  (items/locales/chapters/assets/downloads, public `/library*`, admin
  `/admin/library*`, review-gated publish) and optional `src/modules/lms.sd`
  (text-first courses/sections/lessons, S3 media, single-choice quizzes,
  enrollments/progress/attempts, free verifiable certificates with S3 PDF,
  `/learn*`, `/certificates/:code`, `/admin/lms*`; no cohorts/playground).
  Publication requires an `approve` review in `seedpress_content_reviews`
  matching the computed content hash; admin review routes record verdicts, the
  LLM API runner is external/pluggable (`tools/content-review.sd` provides
  list/packet/record with hash-checked verdicts). First consumer:
  `../seed-lang.com/`.
- `src/modules/cms.sd` — optional CMS module (routes/nav hidden when `cms` is
  disabled for the active tenant):
  - `cms_module_register`: module `cms` (depends on `identity`); permissions
    `cms.read`, `cms.write`, `cms.settings`, `cms.users`; public/admin routes.
  - `cms_migrations_register`: v1..v19 plus `cms-tenant-rls-v20` (tenant_id
    columns/composite tenant unique indexes/settings PK/`seedpress_tenant_id()`
    helper + FORCE RLS defense). Never edit applied migration SQL; add newer
    versions. All CMS queries carry explicit tenant predicates; settings,
    themes, plugins, analytics CSP and template selection are tenant-scoped.
  - Public: home/blog/page/post, archive/search, media, sitemap, robots,
    favicon, login, password reset; safe `cms_markdown_html`; JSON-LD; analytics
    dashboard; JSON export.
  - Admin: content CRUD, preview, trash/restore, revisions/restore, media
    upload/alt/delete, taxonomies, menus, users/roles/sessions/reset links,
    settings/theme, analytics, export.
- `src/deps/seedlibs/analytics/` — `seed-libs/analytics` package (raw log format and
  stateless `analytics_append_event` helper).
- `src/deps/seedlibs/geoip/` — `seed-libs/geoip` package (bounded MaxMind DB reader
  for optional analytics locations via `SEEDPRESS_GEOIP_DB`; localized city
  names when the database carries them).
- `templates/world-map.svg` + `tools/world-map-svg.sd` — the analytics world
  map asset (Natural Earth public domain) and the Seed generator that rebuilds
  it; `/admin/analytics/map.svg` fills countries and city dots with no JS or
  external tiles.
- `src/modules/identity.sd` — `/login`, `/logout`, optional OIDC routes.
- `src/modules/operations.sd` — `/health/live`, `/health/ready`.
- Platform tables (migrations `platform-tenancy-membership` v1,
  `platform-audit-tenant-defaults` v2): `seedpress_tenants` (default id `1`),
  `seedpress_tenant_members`, `seedpress_tenant_modules`,
  `seedpress_resource_grants`, tenant columns on `seedpress_audit_log`.
- `templates/` — customizable application source:
  - public: `layout.html` (`<!--CONTENT-->`), `home.html`, `page.html`/
    `post.html` (`<!--BODY-->`), `blog.html`, `archive.html`, `search.html`,
    `login.html`, `reset_password.html`, `favicon.svg`, `style.css`.
  - admin: `admin_dashboard.html`, `admin_page_form.html`,
    `admin_post_form.html`, `admin_settings.html`, `admin_media.html`,
    `admin_taxonomies.html`, `admin_menus.html`, `admin_users.html`,
    `admin_revisions.html`, `admin_analytics.html`, `admin_audit.html`,
    `admin_import.html`, `admin_editor.js`, `admin_media.js`.
- `tools/` — Seed tool scripts: `build.sd`, `serve.sd`, `migrate.sd`,
  `auth-bootstrap.sd`, `auth-link-identity.sd`, `smoke-test.sd`,
  `content-review.sd` (list/packet/record review queue helper), `smtp-test.sd`,
  `load-test.sd`, `load_client.sd`, `hook_test_server.sd`,
  `smtp_test_server.sd`, `static_test_server.sd`, `backup.sd`, `restore.sd`,
  `backup-drill.sd`, `support/identity_config.sd`, `support/backup_lib.sd`.
- `examples/auth_server/bootstrap.sd` — creates users/roles
  (`admin`/`editor`/`viewer`), enforces password length 12..1024 bytes from
  stdin.
- `src/deps/seedlibs/` — pinned `seed-libs v0.1.1` git dependency (`seed.lock`;
  fetched by `seed pkg resolve`, ignored by git). Do not edit it in place; put
  reusable changes in seed-libs/seed-web first, then update the pinned tag/rev.

## Data model

- `seedpress_pages`: `id`, unique `slug`, `title`, `body` (Markdown),
  `published`, `published_at` (nullable schedule), `deleted_at` (trash),
  `created_by`/`updated_by`, `meta_title`, `meta_description`, `og_image`,
  `created_at`/`updated_at`.
- `seedpress_posts`: same as pages plus `excerpt` and `featured_media_id`.
- `seedpress_settings`: `key` PK, `value`; keys: `site_name`, `tagline`,
  `site_url`, `theme_color` (`#RRGGBB`), `font_family` (`system`/`serif`/
  `mono`), `logo_url`, `favicon_url`, `social_image`, `hero_title`,
  `hero_text`, `footer_text`, `blog_title`, `default_locale` (`pt-BR`),
  `supported_locales` (`pt-BR,en`).
- Supporting tables: `seedpress_revisions`, `seedpress_redirects`,
  `seedpress_categories`/`seedpress_tags` + `seedpress_post_categories`/
  `seedpress_post_tags`, `seedpress_media`, `seedpress_menu_items`,
  `seedpress_audit_log`, `seedpress_password_resets`.

Slugs: lowercase `a-z`, `0-9`, hyphen; max 80; no leading/trailing hyphen.
Limits in `cms.sd`: title 200 bytes, excerpt 500, body 100000, setting 500.
All SQL data operations use `pgf_run` with `$n` parameters; never interpolate
request data into SQL.

## Routes and permissions

| Route | Handler | Permission |
|---|---|---|
| `GET /`, `/blog`, `/blog/:slug`, `/pages/:slug`, `/search`, `/category/:slug`, `/tag/:slug` | public CMS (default locale) | none |
| `GET /en...` and `/pt-br...` variants (home/blog/post/page/search/category/tag) | same handlers with path locale | none |
| `GET /media/:name`, `/style.css`, `/admin-editor.js`, `/admin-media.js`, `/favicon.svg`, `/sitemap.xml`, `/robots.txt` | public assets | none |
| `GET/POST /login`, `POST /logout` | identity | public / signed-in + CSRF |
| `GET/POST /reset-password` | one-time token reset | public capability token |
| `GET/POST /admin/pages*`, `/admin/posts*` (incl. delete/restore, preview, revisions) | lifecycle | `cms.write` |
| `GET /admin/media`, `POST /admin/media*` (upload/alt/delete) | media | `cms.write` |
| `GET/POST /admin/taxonomies`, `/admin/menus` | taxonomies/nav | `cms.write` |
| `GET/POST /admin/settings` | brand/theme/SEO | `cms.settings` |
| `GET /admin`, `/admin/analytics`, `/admin/export` | dashboard/stats/export | `cms.read` |
| `GET/POST /admin/users` | users/roles/status/sessions/reset links | `cms.users` (admin only) |
| `GET /health/live`, `/health/ready` | operations | none |

Roles: `admin` = CMS read/write/settings/users + platform tenants/grants;
`editor` = CMS read/write (settings/users return 403); `viewer` = CMS read
(read-only/external). Tenant membership roles determine permissions for
tenants other than default `1`; default tenant keeps legacy global roles.
Protected routes redirect guests `303` to `/login`. Tenant/module/grant
decisions go through `platform_user_permissions`/`platform_authz_can`; tenant
CMS isolation is enforced by explicit predicates + FORCE RLS. Admin POST handlers validate registry permission, signed-in session,
`application/x-www-form-urlencoded` content-type, CSRF cookie + submitted token.
`/reset-password` uses the unguessable single-use token as capability; keep
tokens secret/short-lived. Login has persistent per-IP throttling.

## Content editing, media and analytics

1. WYSIWYG editor (`templates/admin_editor.js`): `contenteditable` toolbar
   (B, I, H2, H3, paragraph, lists, quote, link, image, clear) that converts
   edited HTML to Markdown in hidden `textarea#body-input[name=body]`.
2. Server stores Markdown in `body`/`excerpt`. Public pages call
   `cms_markdown_html(body)` (the `markdown` package from seed-libs,
   hard-break mode), which escapes literal text/labels and allows only
   `http://`, `https://`, `mailto:`, `/`, `#` URLs (no quotes/angle/space) and
   outputs headings, bold/italic, inline code, links/images, lists, quotes,
   pipe tables, code fences, paragraphs; raw HTML never passes through.
3. Media: admin form posts urlencoded hex (`filedata`) built by
   `admin_media.js`; server decodes hex, validates magic bytes (PNG/JPEG/GIF/
   WebP/PDF; SVG/executables rejected), caps at 500 KB, stores random names in
   `MEDIA_DIR` (default `data/media`) or an S3-compatible bucket when
   `SEEDPRESS_MEDIA_STORAGE=s3` (`SEEDPRESS_S3_ENDPOINT/REGION/BUCKET`,
   `ACCESS_KEY`/`SECRET_KEY` or `_FILE`, `PATH_STYLE`, `TLS`, `CA_FILE`,
   `PREFIX`; HTTPS default, plaintext loopback only), inserts `seedpress_media`,
   serves `/media/<stored-name>` with stored MIME. Buckets must exist/private;
   no local shadow records. Backup/restore snapshots/reloads S3 objects in S3
   mode. Alt text and featured image on posts are supported.
4. Backup/export: `GET /admin/export` JSON; `tools/backup.sd` (pg_dump custom
   + media tar + checksums), `tools/restore.sd`, `tools/backup-drill.sd`.
5. Content import: `/admin/import` (`cms.write` + CSRF) accepts SeedPress JSON
   or WordPress WXR, validates/dry-runs first and writes on `confirm=1`; upsert
   by slug, HTML→Markdown conversion strips scripts/styles, no remote media.
   `/forgot-password` creates a hashed 30-min token and sends via
   `cms_send_reset_email` (SMTP implicit TLS, env `SEEDPRESS_SMTP_*` + PEM CA,
   default `data/mail-ca.pem`); generic response always.
6. Contact: `GET/POST /contact` (+ `/en/contact`, `/pt-br/contact`) handled in
   `main.sd`; double-submit `seedweb_contact_csrf` cookie + signed `started`/
   `proof`, honeypot `website`, per-IP-hash rate limit (5/hour, no raw IP),
   validation, stored in `seedpress_contact_messages`; admin `/admin/messages`
   (`cms.write`) marks read/unread/deletes with audit. Excluded from HTML cache.
7. Public HTML cache + pool: `cms_public_cache_serve` runs before DB access in
   the request task for anonymous public GETs (no cookie/query) and serves
   `data/cache/<sha256(target|version)>.html` (`SEEDPRESS_CACHE_DIR` override);
   `cms_redirect` calls `cms_cache_bump()` on every admin mutation and prunes
   old `.html` files. Cookie/admin/search/media/query requests use the full DB
   path. The accept loop pools up to 32 PostgreSQL connections across request
   tasks (liveness probe/reconnect, closed on shutdown); dynamic search improved
   497→1338 req/s. Templates and `i18n/*.tsv` are cached in a 2 MiB shared
   memory page (`seed-libs/sync`, fixed 32×48 KiB slots, generation bumped by
   `cms_cache_bump()`, overflow falls back to disk; `SEEDPRESS_TEMPLATE_DIR`/
   `SEEDPRESS_I18N_DIR` override sources). `/admin/import` also accepts
   Markdown with optional front matter; `tools/smtp-test.sd` verifies SMTP reset
   over implicit TLS end-to-end.
8. Event webhooks (v13): `hook_url`/`hook_secret`/`hook_events`; JSON POST
   events (`contact.received`, `comment.pending`, `comment.approved`) with
   optional HMAC-SHA256 signature, 3 s timeout, failures logged only. Local
   in-process plugins (v17): `plugins_enabled` allowlist setting; compiled-in
   hooks in `src/modules/plugins.sd` for content filter, public HTML filter
   and audit event detail; `sample` plugin verified by smoke. RSS feed
   (`/feed.xml` + locale prefixes) and localized `/privacy`/cookie-notice
   helpers (v18) and PR-based theme marketplace (v19, `aerunti/seedpress-themes`
   registry + `/admin/themes?marketplace=1`) added.
9. Comments (v11): optional moderated comments (`comments_enabled=0` default);
   post form CSRF cookie/proof/honeypot/rate limit; pending rows approved/
   deleted at `/admin/comments` (`cms.write`, audited).
10. Admin UI i18n (v10): `admin_locale` setting (pt-BR/en); all `admin_*.html`
   templates use `t_admin_ui_*` keys from `i18n/*.tsv`, statuses/ranges keys
   and editor alerts via `data-msg-*`; `cms_base_admin_context` overlays the
   admin catalog on site context. Admin validation/error messages use
   `admin_err_*` keys via `cms_admin_t`.
11. Local themes (v7): `themes/<slug>/theme.toml` + `templates/` overrides;
   active `theme_slug` loaded at startup into env; `/admin/themes`
   (`cms.settings`) activates local themes (audited, cache bump); assets use
   `cms_read_template`; `SEEDPRESS_THEMES_DIR` override.
9. 2FA + audit retention (v6): `/admin/security` enrolls/confirms/disables
   TOTP (`seedpress_user_totp`); login with confirmed TOTP creates a hashed
   5-min challenge (`seedpress_login_challenges`, max 5 attempts) and redirects
   to `/login/2fa`; the session is issued only after code verification.
   `/admin/audit` saves `audit_retention_days` and prunes older rows
   (`cms.users` + CSRF). Recovery codes (8 hashed single-use, shown once) and
   admin reset of another user's 2FA in `/admin/users` (`cms-recovery-v8`).
13. Internal analytics: `cms_analytics_record` records public GET content views
   by appending one line via `analytics_append_event` to
   `SEEDPRESS_ANALYTICS_LOG` (default `data/analytics.log`); excludes
   admin/login/health/assets and common bot UAs; visitor key is a truncated
   SHA-256 of day + user-agent (no raw IP). Dashboard `/admin/analytics` reads
   via `analytics_open`/`analytics_paths_sort`, supports `range=7|30|all`,
   JSON/CSV export at `/admin/analytics/export`, retention setting
   (`analytics_retention_days`, migration `cms-settings-v5`), dashboard
   compaction and `build/seedpress analytics-compact [days]` /
   `build/seedpress analytics-compact` (`analytics_rollup` preserves `.days` summaries
   and drops old raw lines). UTM source/medium/campaign + referrer host are
   recorded to `.refs` and shown/exported (sources/referrers/campaigns);
   Plausible/Umami/GA4 optional snippet in settings (off by default, CSP
   origins only when enabled, GA4 local `/ga4-init.js`, consent/LGPD
   documented). Comment notification e-mail uses SMTP via `comment_notify_email`.

## Build, run, test

```sh
# PostgreSQL in config/identity.env; wrappers read password from ~/.pgpass (0600)
seed tools/build.sd          # seed_project verify/check/build + bootstrap/link helpers
seed tools/migrate.sd        # applies identity + cms migrations/seed
read -rs -p "Senha do admin: " PW; echo
printf '%s\n' "$PW" | seed tools/auth-bootstrap.sd admin@example.test Admin admin
seed tools/serve.sd    # default http://127.0.0.1:8081
seed tools/platform-test.sd   # tenancy / modules / grants isolation matrix
seed tools/dns-test.sd        # real dns-auth + DNS module + DNS quotas/rate limit
seed tools/s3-media-test.sd   # real MinIO + S3 media upload/delete/backup
# optional real S3 endpoint gate: export dedicated-bucket SEEDPRESS_S3_* env, then
seed tools/s3-endpoint-test.sd  # TLS + presigned PUT/GET + multipart + abort + cleanup
# Phase 6 DB tests run in tools/platform-test.sd (quotas/invites/rate/audit);
# smoke covers invitation UI/quota forms; backup-drill covers multi-tenant volume.
seed tools/smoke-test.sd     # disposable PostgreSQL; full P0/security flow
seed tools/load-test.sd 32 250 /   # throughput/latency to DB-backed home
seed tools/backup-drill.sd          # backup/restore drill
seed tools/backup.sd [OUT_DIR]
seed tools/restore.sd BACKUP_DIR [CONNINFO]
```

Password must be 12..1024 bytes from stdin. Set `site_url` in `/admin/settings`
to the public origin so canonical/OG/sitemap/reset links are correct. Current
verified baseline: smoke passes full P0/i18n/import/cache flow including
contact form (CSRF/honeypot/time trap/rate limit/moderation), analytics
filters/export/retention/compaction/UTM+referrer and external snippet/CSP,
2FA TOTP login challenge, audit
retention/prune and local theme activation/override, and template/i18n cache
invalidation; SMTP E2E
(`tools/smtp-test.sd`) passes; backup drill ok;
load with the public HTML cache + DB connection pool is **3822.3 req/s p95
11 ms** (0 errors, 18 MiB peak RSS) and dynamic search **1333.3 req/s p95
13 ms** (template/i18n shared cache neutral because DB/route work dominates;
delta/earlier runs documented in `docs/LOAD_TEST.md`).

## i18n

- English is the default original language (`default_locale=en`); catalogs
  `i18n/en.tsv`, `i18n/pt-BR.tsv`, `i18n/es.tsv`, `i18n/zh-Hans.tsv` (flat
  `key<TAB>text`, loaded as `t_<key>` context keys; public templates use
  `{{t_key}}`; admin templates use `t_admin_ui_*`). Public pages and `/admin`
  share one request locale: path prefix, then `seedpress_lang` cookie, then
  `Accept-Language`, then `default_locale`. `main.sd` stores it in the
  `seedpress.locale` Postgres session setting so admin helpers deep in the
  call stack (including `cms_admin_t`) resolve the same language.
- Locale routing: default locale is unprefixed; `/en/...` and `/pt-br/...`
  prefixes select locale (and set the `seedpress_lang` cookie) and handlers
  also emit localized canonical/OG/sitemap URLs/slug redirects.
  `default_locale` and `supported_locales` settings allowlist the locales.
- Content translations: `seedpress_page_translations` /
  `seedpress_post_translations`; admin edit forms accept `?locale=pt-BR|en`
  and show PT-BR/EN links; saving a non-default locale upserts only the
  translation (slug/publication/taxonomies stay on default content). Public
  pages/posts/lists/search/archives use translated fields when present and
  fall back to default content; layout has language switcher links.

## Customization

- Brand/theme via `/admin/settings` (stored in DB): name, tagline, site URL,
  theme color, font family, logo/favicon/social URLs, hero, footer, blog title.
- Templates/CSS/JS editable in `templates/`: `layout.html` inserts content at
  `<!--CONTENT-->`; `page.html`/`post.html` insert rendered Markdown at
  `<!--BODY-->`. Templates are trusted source; dynamic values are escaped by
  `web_template`. Never bypass escaping or add raw HTML passthrough.
- Seeded briefing content is in `cms-initial` migration inserts; for existing
  deployments add a new migration version instead of editing applied SQL.

## Security invariants (do not weaken)

- Keep RBAC route permissions, `cms_handle`'s signed-in check, CSRF on every
  admin/login/logout mutation, the `cms.users` last-admin/self-deactivation
  guards and the tenant-1 platform gate on global `/admin/users`.
- Keep security headers in `main.sd` (nosniff, frame deny, Referrer-Policy,
  CSP, no-store). Keep Markdown output escaped with URL allowlist; never use
  `innerHTML` with user content in JS.
- Media: keep magic-byte allowlist, 500 KB cap, random stored names, path-free
  serving lookup and `nosniff`; never trust client MIME/filename. Shared CMS
  pages inline referenced media as data URIs in owner context; themes are
  stored under per-tenant directories; analytics log files are per tenant.
- Never commit real `config/identity.env`, `.pgpass`, passwords, backups or
  `data/`; backup artifacts are sensitive. Use `.pgpass`/env, not argv, in
  production.
- Production: TLS reverse proxy with `COOKIE_SECURE=true` and explicit
  `TRUSTED_PROXIES`; remove demo credentials. External security audit and
  production-scale validation remain open gates.

## Known limitations / pending roadmap

Additional locales beyond en/pt-BR/es, media post-processing/malware scan,
external security audit and production validation. RSS feed,
privacy/cookie/LGPD helpers and the PR-based theme marketplace are implemented. Markdown subset has no raw HTML, footnotes or image
resizing. SMTP reset delivery is wired via env (`SEEDPRESS_SMTP_*`, implicit
TLS only, CA file) and verified end-to-end by `tools/smtp-test.sd`;
`/admin/import` supports JSON/WXR/Markdown front matter; reset links remain
copyable from `/admin/users` as fallback. Cache pruning, PostgreSQL connection
pooling and the shared-memory template/i18n cache (invalidated on admin
mutations/restart; template/i18n edits while running need a bump or restart)
are implemented (see the architecture notes above).
