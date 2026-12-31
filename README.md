# SeedPress

SeedPress is a basic CMS built on Seed + SeedWeb: an institutional site
template with predefined layout/content (a briefing), a blog, pages, local
authentication with RBAC, a media library, editorial workflow and per-site
theme settings. All articles, pages, media metadata and settings are stored in
PostgreSQL; public content is stored as Markdown. It is meant as a starting
point for users to adapt — edit the templates and settings, keep or replace the
seeded content.

Status: 0.2 work in progress (MVP `0.1.0` plus 0.2 P0 features). Linux
x86-64, PostgreSQL, loopback HTTP behind a TLS reverse proxy.

## Features

- **Public institutional site**: `/` home, `/pages/:slug` pages, `/blog` and
  `/blog/:slug` posts, `/search`, `/category/:slug`, `/tag/:slug`,
  `/sitemap.xml`, `/robots.txt`, `/favicon.svg`, `/style.css`.
- **JSON API v1** (`/api/v1`, bearer tokens): list/read/create/update/trash
  pages and posts. Tokens are created with `tools/api-token.sd` (create/
  list/revoke), stored only as SHA-256 digests, carry `read` or
  `read,write` scopes and their tenant; the API never uses cookies or CSRF
  and the tenant comes from the token row.
- **Search**: PostgreSQL full-text search (`simple` configuration, no
  stemming, accent-sensitive) with prefix matching, ranked by `ts_rank`,
  over pages/posts and their locale translations (generated `tsvector`
  columns + GIN indexes, migration `cms-search-index-v22`). The public
  `/search?q=` sees published, non-deleted, non-scheduled content only;
  `/admin/search?q=` is a separate authenticated route (`cms.read`) that
  searches every status (draft, scheduled, published, trash) and links to
  the editor. A query with no usable token returns no results.
- **Database content**: `seedpress_pages`, `seedpress_posts`,
  `seedpress_settings`, categories/tags, menu items, revisions, redirects,
  media metadata, audit log, password-reset tokens. Migrations `cms-initial`
  (v1) and `cms-content-v2` (v2) are forward-only with the shared checksum
  ledger.
- **Content lifecycle**: draft/published checkbox, scheduled `publish_at`,
  trash (`deleted_at`) + restore, authenticated preview (`/admin/preview`),
  revision snapshots with restore, author/updated tracking and automatic 301
  redirect when a slug changes.
- **Admin panel** (`/admin`): page/post CRUD, media library, categories/tags,
  menu management, users/roles, site settings, analytics and JSON export.
- **WYSIWYG + Markdown**: dependency-free `contenteditable` editor
  (`templates/admin_editor.js`) converts edited HTML to Markdown stored in the
  database. Public rendering uses a small safe Markdown subset (headings,
  bold/italic, inline code, links, images, lists, quotes, fenced code, pipe
  tables, paragraphs); raw HTML is never passed through and URLs use an
  allowlist.
- **Media library**: PNG/JPEG/GIF/WebP/AVIF/PDF up to 500 KB, magic-byte
  validation, random stored names, `/media/:name` serving, alt text and post
  featured image. Raster uploads (PNG/JPEG/WebP) are re-encoded to AVIF when
  `avifenc` (or `SEEDPRESS_AVIF_ENCODER`) is available and the result is valid
  and smaller; GIF (animation), PDF and AVIF uploads are stored as-is. The same
  re-encoding applies to library/LMS/content image assets (server-side store
  before the upload; presigned uploads are normalized right after, bounded to
  2 MiB, with mime/size/digest updated). Install the encoder on a host with
  `seed tools/install-deps.sd` (or `--check` to report).
  Storage is local `data/media` by default (`MEDIA_DIR` override) or
  S3-compatible object storage with `SEEDPRESS_MEDIA_STORAGE=s3` and the
  `SEEDPRESS_S3_*` environment variables (AWS S3/MinIO; pure-Seed SigV4
  client from `seed-libs/s3`; HTTPS with CA file from `SEEDPRESS_S3_CA_FILE`, plain HTTP
  only for loopback tests; access/secret keys can be env values or `_FILE`
  paths). The admin UI/validation is unchanged; objects are written/read/
  deleted under `SEEDPRESS_S3_PREFIX` (default `media/`).
- **Auth + RBAC** from SeedWeb: local password login (Argon2id), revocable
  sessions, CSRF protection, optional OIDC, login rate limit, optional TOTP 2FA
  (`/admin/security`, RFC 6238 with short-lived login challenge), security
  headers (CSP, frame deny, referrer policy). Routes/permissions:
  - `admin` role: `cms.read`, `cms.write`, `cms.settings`, `cms.users`,
    `platform.tenants.read`, `platform.tenants.manage`, `platform.grants.manage`.
    Global `/admin/users` (all `seedweb_users`, roles, 2FA resets, reset
    links) additionally requires platform authority over tenant `1`, so a
    tenant admin cannot manage accounts of another tenant.
  - `editor` role: `cms.read`, `cms.write` (settings/users return 403).
  - `viewer` role: `cms.read` (external/shared read-only account).
- **DNS module** (`src/modules/dns.sd`, optional per tenant): talks only to
  the loopback bearer-authenticated JSON control API of `dns-auth`
  (`SEEDPRESS_DNS_CONTROL_HOST` loopback, `SEEDPRESS_DNS_CONTROL_PORT`,
  `SEEDPRESS_DNS_CONTROL_TOKEN`); no shadow record table. `seedpress_dns_zones`
  stores tenant/origin/backend/serial/DNSSEC/status metadata; `/app/dns` lists
  zones, registers existing writable `dns-auth` zones and adds/replaces/deletes
  RRsets with SOA persistence, cache clear and DNSSEC metadata; `/shared/dns`
  and `/shared/dns/:origin` expose explicit read/write grants only for the
  granted zone. Permissions: `dns.zone.read`, `dns.zone.write`,
  `dns.record.read`, `dns.record.write`, `dns.dnssec.manage`,
  `dns.keys.manage`. Gated by per-tenant `dns` activation and audited.
- **Generic content modules** (`content`, `library`, `lms`): S3-only content
  assets and presigned serving, generic library for books/PDFs/EPUBs/guides
  (online reader, downloads, locales, version lines), generic LMS for
  text-first courses/lessons with optional S3 media, quizzes, progress and
  free verifiable certificates; all publication is gated by recorded editorial
  review hashes; tenant-scoped with FORCE RLS.
- **Platform modules, tenancy and scoped RBAC**: the mandatory kernel module
  `platform` (`src/modules/platform.sd`) provides tenants (default tenant `1`
  keeps single-site behavior), tenant memberships with roles, per-tenant
  optional module activation (`cms` is the first optional module; core modules
  `identity`, `operations`, `platform` are always active), explicit resource
  grants with optional expiry and tenant-aware audit. Effective authorization
  combines active user, accessible tenant (`/admin/platform` tenant switch
  cookie), enabled tenant module, tenant role permissions and `platform_authz_can`
  resource grants. `/admin/platform` lets tenant admins create organizations,
  switch tenant, add/remove members (internal/external/guest), enable/disable
  `cms` and grant/revoke `cms.page`/`dns.zone` access; `/shared/cms/page/:id`
  serves a granted page to an external user without tenant membership and
  audits cross-tenant reads under the owner tenant. CMS data is tenant-scoped
  in PostgreSQL (`tenant_id`, composite tenant indexes, explicit predicates and
  FORCE RLS defense-in-depth); settings, themes, plugins, public cache CSP and
  template selection are tenant-aware. Disabling `cms` hides its routes/nav
  with 404 while preserving data. The platform test covers the isolation/RBAC
  matrix; DNS module/control-plane integration remains the next phase in
  `docs/PLATFORM-MODULES-MULTITENANT-PLAN.md`.
- **Comments (optional, moderated)**: disabled by default; enable in
  `/admin/settings`. Post pages show approved comments and a CSRF/antispam-
  protected form; submissions stay pending until approved/removed at
  `/admin/comments` (`cms.write`, audited). Optional e-mail notification via
  SMTP (`comment_notify_email` in settings); contact form has optional
  `contact_notify_email` too. Optional external comment moderation webhook
  (`comment_moderation_url/secret`, JSON `{"action":"approve|spam|pending"}`).
- **Contact form**: public `/contact` (localized `/en/contact`, `/pt-br/contact`)
  with double-submit CSRF cookie, honeypot, signed minimum fill time (≥2 s),
  length/email validation, per-IP hash rate limit (5/hour, no raw IP stored) and
  stored messages moderated at `/admin/messages` (`cms.write`, mark read/unread/
  delete). Optional e-mail notification via `contact_notify_email` (SMTP).
- **Users/password**: `/admin/users` create users, change roles, deactivate
  (last-admin/self guards), revoke sessions and generate a single-use 30-minute
  password-reset link (`/reset-password?token=...`). A public
  `/forgot-password` form sends the reset link by SMTP when
  `SEEDPRESS_SMTP_HOST`, `SEEDPRESS_SMTP_PASSWORD` and `SEEDPRESS_SMTP_FROM`
  are configured (port `SEEDPRESS_SMTP_PORT`, default 465; optional
  `SEEDPRESS_SMTP_USER`; root CA `SEEDPRESS_SMTP_CA_FILE`, default
  `data/mail-ca.pem`) and always returns a generic response. Admins can still
  copy a generated link once from `/admin/users`.
- **Nonce-free HTML escaping + safety**: templates escape dynamic values;
  Markdown escapes text and validates URLs; admin upload parses hex data and
  checks magic bytes; all writes are CSRF-protected and parameterized SQL.
- **SEO**: per-content meta title/description/OG image, canonical, Open
  Graph/Twitter tags, favicon/site logo/social defaults, JSON-LD for pages and
  articles, sitemap, robots and localized RSS 2.0 feed (`/feed.xml`,
  `/pt-br/feed.xml`, `/es/feed.xml`, `/zh-hans/feed.xml`).
- **Privacy/cookie/LGPD helpers**: localized `/privacy` page rendered from
  editable Markdown (`privacy_text`, localized default notice) and an optional
  cookie notice banner (`cookie_notice_enabled`/`cookie_notice_text`, local
  `/cookie-notice.js`, client-side preference cookie).
- **i18n**: English is the default original language (`default_locale=en`);
  catalogs `i18n/{en,pt-BR,es,zh-Hans}.tsv` cover public and admin UI for all
  four locales. Public pages and `/admin` share one request locale
  (path prefix, then `seedpress_lang` cookie, then `Accept-Language`, then
  `default_locale`), so the language chosen on the site also applies to the
  admin panel. Admin templates and editor/upload scripts take their labels and
  prompts from the catalogs; locale editing supports `en`, `pt-BR`, `es` and
  `zh-Hans`. Prefixed routes `/pt-br/...`, `/es/...`, `/zh-hans/...` and
  `/en/...` pin a language (and store it in the cookie);
  unprefixed routes auto-detect from `Accept-Language` (or the cookie) and
  fall back to English.
  (default locale stays unprefixed), content translation tables
  (`seedpress_page_translations`, `seedpress_post_translations`), locale
  editing links in the admin content form, localized lists/archives/search and
  sitemap entries, and a language switcher in the public layout.
- **Audit log**: admin actions in `seedpress_audit_log` with `/admin/audit`
  (`cms.users`), configurable retention days and manual prune.
- **Outbound event hooks**: optional `hook_url`/`hook_secret`/`hook_events` in
  `/admin/settings` POST JSON events (`contact.received`, `comment.pending`,
  `comment.approved`) with `X-SeedPress-Event` and optional HMAC-SHA256
  signature (HTTP/HTTPS, 3 s timeout, failures logged only). In-process local
  plugin API (`plugins_enabled` allowlist; content, public HTML and audit event
  hooks in `src/modules/plugins.sd`) is implemented; PR-based theme marketplace
  registry (`aerunti/seedpress-themes`) is implemented.
- **Local themes**: `/admin/themes` (`cms.settings`) lists local packages under
  `themes/<slug>/` (`theme.toml` + optional `templates/` overrides), supports
  secure uncompressed ZIP upload/validation (`theme.toml` + allowlisted
  `templates/`, ≤256 KB, no traversal/duplicates/compression) and activation;
  actions are audited and invalidate caches.
  `SEEDPRESS_THEMES_DIR` overrides the themes directory. `/admin/themes?marketplace=1`
  lists themes from the PR-based registry repository
  `aerunti/seedpress-themes` (`theme_registry_url` in settings; HTTPS or
  loopback HTTP only) and installs same-host `.zip.hex` packages with
  `theme.install_remote` audit; local in-process plugins are compiled in via
  `plugins.sd` and enabled by name in `/admin/settings`.
- **Theme/customization**: site name, tagline, URL, `#RRGGBB` theme color,
  font family (`system`/`serif`/`mono`), logo URL, favicon URL, social image,
  hero/footer/blog text — plus editable templates under `templates/`.
- **Internal analytics** (`/admin/analytics`): server-side privacy-friendly
  view/visitor/error counters and top paths, aggregated from
  `data/analytics.log` (override `SEEDPRESS_ANALYTICS_LOG`) using the
  `seed-libs/analytics` raw log format; 7d/30d/all range filters, JSON/CSV
  export, UTM source/medium/campaign + referrer-host capture (dashboard shows
  top sources/referrers/campaigns; JSON export includes them), optional
  external snippet setting for Plausible/Umami/GA4 (disabled by default,
  allowlisted ID, GA4 local init script, CSP origins only when enabled),
  `analytics_retention_days` setting and
  raw-log compaction (`analytics_rollup`, dashboard button or
  `build/seedpress analytics-compact` for cron/systemd); excludes
  admin/login/health/assets and known bots; visitor hash is derived from day +
  user-agent, never raw IP.
- **Public HTML cache**: anonymous GET requests for public content routes are
  served from `data/cache/<hash>.html` without opening a PostgreSQL connection;
  the cache key includes a generation token bumped on every admin mutation
  (which also prunes old generation `.html` files), and requests with
  cookies/query/search/admin paths keep the DB path. `SEEDPRESS_CACHE_DIR`
  overrides the cache directory.
- **Connection pool**: the server main loop keeps up to 32 PostgreSQL
  connections idle and lends one to each request task (liveness probe +
  reconnect on failure; cache hits do not touch the DB). Dynamic DB-backed
  requests improved 497 → 1338 req/s (2.7x) in the lab test.
- **Template/i18n shared cache**: `seed-libs/sync` shared page (2 MiB) with
  fixed slots caches templates and `i18n/*.tsv` across request tasks; admin
  mutations bump the generation (`cms_cache_bump`) to invalidate; overflow
  falls back to disk. `SEEDPRESS_TEMPLATE_DIR`/`SEEDPRESS_I18N_DIR` override
  the source directories (used by the smoke regression).
- **Backup/restore/export/import**: `tools/backup.sd` (pg_dump custom dump +
  media archive + checksums), `tools/restore.sd`, `tools/backup-drill.sd`,
  `/admin/export` JSON content export, and `/admin/import` with JSON, WXR and
  Markdown front-matter validation, HTML→Markdown conversion, dry-run report
  and explicit confirmation (upsert by slug, no network media fetch).
- **Tests**: `tools/smoke-test.sd` (disposable PostgreSQL, full P0 flow +
  RBAC/CSRF/XSS/media/reset/analytics/import/cache + platform tenant/module/
  grant isolation), `tools/platform-test.sd` (disposable PostgreSQL with a
  non-superuser runtime role for tenancy/authz/grant matrix), `tools/load-test.sd`
  and `tools/smtp-test.sd` (self-signed implicit-TLS SMTP server → reset link →
  reset → login), `tools/dns-test.sd` (disposable PostgreSQL + real
  `dns-auth` with 2 workers, DNS control API, tenant module, record CRUD
  persistence, zone/record/rate quotas, scoped grants/shared views and module
  disable). `tools/backup-drill.sd` verifies backup/restore with a multi-tenant
  volume (54 pages across tenants, per-tenant settings, audit rows and DNS
  metadata); `seed-dns/tests/integration.sd` also exercises SQLite and LMDB
  control-API persistence.

## Generic content modules (`library`, `lms`)

Implemented generic modules (MVP 2026-12-20), reusable by any SeedPress site and
prerequisite for the `seed-lang.com` portal:

- **`content` core** (`src/modules/content.sd`): S3-only content assets
  (`seedpress_content_assets`, presigned GET redirect `/content-asset/:key`),
  editorial review records (`seedpress_content_reviews`), locales
  `en`/`pt-BR`/`es`/`zh-Hans`, version lines `0.x`/`1.x` and multipart upload
  sessions (`seedpress_content_uploads`/`_upload_parts`,
  `/admin/content/uploads/init|part-url|part-complete|complete|abort` and
  status/resume). Permission `content.upload` (admin/editor).
- **`library`** (`src/modules/library.sd`, optional per tenant): catalog,
  item/chapter reader, PDF/EPUB/other S3 assets, downloads metric, locales,
  version lines and review-gated publication; `/library`, item/read/chapter/
  download pages and `/admin/library` with item/chapter/asset/review/publish
  routes; public shell and pages use the four-locale catalogs via
  `?locale=`. Large files use presigned PUT + complete or the generic multipart
  session endpoints then `/admin/library/asset/attach`. Seed Book/SeedPress
  Book are ordinary `book` items.
- **`docs` optional module** (`src/modules/docs.sd`): minimal version-aware
  documentation (`0.x`/`1.x`, `en`/`pt-BR`/`es`/`zh-Hans`, Markdown, source
  metadata, FORCE RLS) with public `/docs`, `/docs/:version`,
  `/docs/:version/:slug` (and `/pt-br`, `/es`, `/zh-hans` variants), legacy
  `/docs/:slug` redirect, admin `/admin/docs` save/publish
  (`docs.manage`/`docs.publish`; publishing requires all four locale rows) and
  theme-shell rendering. The CMS supports `zh-Hans` public routes and theme
  packages can supply `templates/i18n/{en,pt-BR,es,zh-Hans}.tsv` UI overrides. The seed-lang.com portal MVP consumes it with
  `../seed-lang.com/tools/portal-test.sd`.
- **`lms`** (`src/modules/lms.sd`, optional per tenant): text-first courses and
  lessons (`body_markdown` required), optional S3 media, single-choice quizzes,
  enrollment/progress and **free verifiable certificates** (public code,
  revocable, PDF in S3); `/learn`, course/lesson/dashboard, quiz submit,
  localized public shell/pages via `?locale=`, `/certificates/:code` and
  `/admin/lms` authoring/routes (presigned PUT + complete or generic multipart
  uploads then `/admin/lms/asset/attach`); no cohorts/classes or playground.

Review agent helper: `seed tools/content-review.sd list CONNINFO [TENANT]`,
`packet CONNINFO TYPE ID LOCALE [TENANT] [OUT]` and
`record CONNINFO TYPE ID LOCALE VERDICT_JSON [TENANT]` build review packets and
record hash-checked verdicts for an external LLM agent runner.

Details/limitations: [`docs/LIBRARY-LMS-PLAN.md`](docs/LIBRARY-LMS-PLAN.md);
reviewer prompt/SLA: [`docs/REVIEWER-AGENT-PROMPT.md`](docs/REVIEWER-AGENT-PROMPT.md);
first consumer: [`../seed-lang.com/docs/PRD.md`](../seed-lang.com/docs/PRD.md).

## Quick start

PostgreSQL must be reachable with the settings in `config/identity.env`
(defaults: `127.0.0.1:5432`, database `seedpress`, user `seedpress`). The
wrappers expect no password in `PG_CONNINFO`; put credentials in the service
account `.pgpass` (mode `0600`):

```text
127.0.0.1:5432:seedpress:seedpress:YOUR_PASSWORD
```

Build, migrate, bootstrap an account, and start the server:

```sh
# optional: point to your Seed checkout if not at ../../seed-lang
# export SEED_LANG=/path/to/seed-lang
seed pkg resolve && seed pkg install   # fetch pinned seed-libs v0.1.1 once
seed tools/build.sd
seed tools/migrate.sd

read -rs -p "Senha do admin: " SEEDPRESS_ADMIN_PASSWORD; echo
# a senha deve ter 12..1024 bytes; o papel pode ser admin, editor ou viewer
printf '%s\n' "$SEEDPRESS_ADMIN_PASSWORD" | \
  seed tools/auth-bootstrap.sd admin@example.test Admin admin
unset SEEDPRESS_ADMIN_PASSWORD

seed tools/serve.sd
```

Open `http://127.0.0.1:8081/`: public home; `/admin` redirects guests to
`/login`; after sign-in `/admin` is the CMS panel. Set `site_url` in
`/admin/settings` to the public origin so canonical/OG/sitemap/reset links are
correct. Edit `config/identity.env` for port, database, cookie secure flag,
trusted proxy, body/header limits and OIDC. The default body limit is 1 MiB.

## Customization

- **Brand/settings** via `/admin/settings` (stored in `seedpress_settings`):
  site name, tagline, site URL, theme color, font family, logo, favicon,
  social image, hero, footer and blog title.
- **Layout/templates** in `templates/` — trusted application source; dynamic
  values are escaped by `web_template`. `layout.html` contains
  `<!--CONTENT-->` and the SEO/head placeholders; `page.html`/`post.html`
  contain `<!--BODY-->` for server-rendered Markdown. Admin templates include
  `admin_dashboard.html`, `admin_page_form.html`, `admin_post_form.html`,
  `admin_settings.html`, `admin_media.html`, `admin_taxonomies.html`,
  `admin_menus.html`, `admin_users.html`, `admin_revisions.html`,
  `admin_analytics.html`, plus `admin_editor.js`, `admin_media.js`, and
  `style.css`.
- **i18n catalogs**: `i18n/{en,pt-BR,es,zh-Hans}.tsv` (flat `key<TAB>text`,
  loaded per request; public templates use `{{t_key}}`). Theme packages may
  override UI strings through `templates/i18n/<locale>.tsv`.
- **Content** in `/admin`: Markdown in PostgreSQL, seeded with the default
  briefing content; edit translations via the PT-BR/EN links in the content
  form. Add a new migration version instead of editing applied seed SQL for
  existing deployments.

## Project map

- `src/modules/cms.sd` — optional CMS module: tenant-scoped schema migrations,
  public rendering, Markdown, admin CRUD/media/taxonomies/menus/users/analytics/
  export, validation, audit and shared-page handler.
- `src/modules/content.sd` — core content foundation: S3-only assets and
  presigned asset route, review records, locales/version-line helpers, HTML
  shell/CSRF helpers.
- `src/modules/library.sd` — optional library module: books/PDFs/guides,
  chapters/reader, S3 assets/downloads, admin and review-gated publish.
- `src/modules/lms.sd` — optional LMS module: text-first courses/lessons,
  S3 media, quizzes, enrollment/progress, free certificates, admin and
  review-gated publish.
- `src/modules/dns.sd` — optional DNS module: dns-auth control API client,
  tenant zone metadata/migrations, `/app/dns` UI and `/shared/dns` grant views.
- `src/modules/platform.sd` — kernel platform module: tenants/memberships,
  module activation, scoped resource grants, `platform_authz_can`, tenant
  resolution/audit and `/admin/platform` control UI.
- `src/deps/seedlibs/analytics/` — `seed-libs/analytics` package from the
  pinned dependency (raw log append + aggregation used by the analytics dashboard).
- `src/modules/identity.sd` — local login/logout routes (optional OIDC routes).
- `src/modules/operations.sd` — `/health/live` and `/health/ready`.
- `src/main.sd` — server loop, session/permission loading, route registry,
  migrations, worker pool (32 workers), security headers, analytics hook.
- `templates/` — customizable HTML/CSS/JS templates.
- `examples/auth_server/bootstrap.sd` — account bootstrap helper (`admin`/
  `editor`/`viewer`, password 12..1024 bytes); `tools/` — build, migrate,
  bootstrap, server, smoke/platform/load/smtp tests and backup/restore scripts.
- `src/deps/seedlibs/` — pinned `seed-libs v0.1.1` git dependency fetched by
  `seed pkg resolve` and recorded in `seed.lock` (ignored by git; `seed.lock` is
  committed). Do not edit application logic there.

## Tests, load and operations

```sh
seed tools/smoke-test.sd             # full functional/security flow
seed tools/platform-test.sd          # tenancy/modules/grants isolation matrix
seed tools/dns-test.sd               # real dns-auth + DNS module + quotas
# analytics-compact accepts an optional tenant: build/seedpress analytics-compact 30 2
seed tools/content-test.sd           # content/library/LMS + multipart S3 + RLS + HTTP + review tool
seed tools/s3-media-test.sd          # real MinIO + S3 media/backup integration
# optional real S3-compatible endpoint gate (dedicated bucket; source env with SEEDPRESS_S3_* first)
seed tools/s3-endpoint-test.sd
seed tools/load-test.sd 32 250 /     # 32 clients x 250 requests against /
seed tools/backup-drill.sd           # disposable PostgreSQL backup/restore
seed tools/backup.sd [OUT_DIR]       # database dump + media archive + checksums
seed tools/backup-offsite.sd         # copy the newest backup to another host (SSH)
seed tools/restore.sd BACKUP_DIR [CONNINFO]
```

Latest smoke: public/SEO/sitemap/robots, settings/theme, Markdown, slug 301,
preview, revisions, trash/restore, scheduled post, taxonomies/search/menu,
media upload/serving/featured image, users/RBAC/reset/guards, XSS/CSRF,
analytics dashboard, JSON/WXR import, JSON export and DB persistence.

Latest load on this host (Void Linux, 24 vCPU, 31 GiB, local Podman
PostgreSQL 16) with the public HTML cache and PostgreSQL connection pool:
**8000/8000 ok**, 0 bad/err, p50/p95/p99 **7/11/14 ms**, **3825.9 req/s**,
`wrk -t2 -c20 -d5s` **3921.33 req/s**, peak RSS 18 MiB (32 workers). Dynamic
DB-backed search improved from **497.2** to **1337.8 req/s** (p95 37→13 ms)
with pooled connections. Earlier baseline without cache was 801.7 req/s p95
50 ms (pre-P0) and 620.4 req/s p95 63 ms (with i18n/analytics); details and
deltas in [`docs/LOAD_TEST.md`](docs/LOAD_TEST.md). Lab loopback measurements
are not production capacity claims; the template/i18n shared cache is
process-local and invalidated on admin mutations/restart (template file edits
while running need an admin action or restart).

## Limitations (current)

- SMTP uses implicit TLS only (default port 465, via `seed-libs` `smtp`/`tls`
  packages; STARTTLS is not supported). No invite e-mail yet; if SMTP is not
  configured, reset links are still generated and shown once to an admin.
- Markdown subset has no raw HTML, footnotes or server-side image
  resizing; media uploads are limited to 500 KB and use hex-encoded form data
  via `admin_media.js`.
- Content import supports the SeedPress JSON export, WordPress WXR
  (posts/pages/categories/tags/dates/slugs → Markdown) and single Markdown
  documents with optional front matter (`title`, `slug`, `type`, `status`,
  `excerpt`, `meta_title`, `meta_description`, `date`, `categories`, `tags`);
  no external media download, 500 KB per import, dry-run + explicit
  confirmation. Full database restore is via `tools/restore.sd`/`pg_dump`.
- Theme marketplace is a pull-request registry repository
  (`aerunti/seedpress-themes`), not a hosted store with ratings/reviews;
  local theme packages with template overrides, ZIP upload/validation,
  compiled-in local plugin hooks, RSS feed, privacy/cookie helpers and
  outbound event webhooks exist. Public locales
  are en/pt-BR/es/zh-Hans with admin templates and validation errors
  translated for pt-BR/en/es; contact/comments are moderated in
  `/admin/messages` and `/admin/comments` and can notify via SMTP. 2FA includes 8 single-use hashed
  recovery codes and admin reset for another user in `/admin/users`; TOTP
  secrets are stored in the DB (restrict DB access/encryption at rest).
- Public HTML cache is file-backed (`data/cache/`); old `.html` files are
  pruned on admin mutations. Template/i18n files are cached in a process-local
  shared page that is invalidated on admin mutations/restart; template edits
  while running are not auto-detected without one. Production-scale validation,
  external security audit and release policy gates remain roadmap items.
- Public UI/content, admin UI and theme catalogs are available in en, pt-BR,
  es and zh-Hans. Locale route prefixes are registered for `/en`, `/pt-br`,
  `/es` and `/zh-hans`, and `/admin/settings` offers all four locales for the
  default and admin UI.
- Generic `library` and `lms` modules are implemented at MVP scope; limitations
  are listed in [`docs/LIBRARY-LMS-PLAN.md`](docs/LIBRARY-LMS-PLAN.md)
  (server-side checksum re-verification of very large objects and S3
  lifecycle cleanup recommendation, external LLM API runner is pluggable via
  the content-review tool, no learning paths/cohorts/playground, minimal
  certificate PDF, no editions table/AV scan).

## Documentation

- [`docs/PRD.md`](docs/PRD.md) — product requirements (vision, audience, P0/P1/P2, analytics, reuse policy).
- [`docs/SPECS.md`](docs/SPECS.md) — technical specification for the 0.2+ evolution.
- [`docs/ROADMAP.md`](docs/ROADMAP.md) — phased roadmap, seed-libs workstream and gates.
- [`docs/LIBRARY-LMS-PLAN.md`](docs/LIBRARY-LMS-PLAN.md) — PRD/plan and implemented MVP/limitations for the generic `content`, `library` and `lms` modules.
- [`docs/REVIEWER-AGENT-PROMPT.md`](docs/REVIEWER-AGENT-PROMPT.md) — editorial reviewer agent prompt and review SLA contract.
- [`AGENTS.md`](AGENTS.md) — rules for AI agents working on this project.
- [`seedpress.md`](seedpress.md) — LLM skill (architecture, routes/RBAC, Markdown/WYSIWYG, build, tests and security).
- [`docs/ADMIN.md`](docs/ADMIN.md) — admin/editor account creation, RBAC roles, reset, backup and operations.
- [`docs/SECURITY.md`](docs/SECURITY.md) — security review, fixes and residual risks.
- [`docs/CODEMAP.md`](docs/CODEMAP.md) — files, tables, routes and permissions.
- [`docs/LOAD_TEST.md`](docs/LOAD_TEST.md) — load test and throughput baseline.
- [`docs/DEPLOYMENT.md`](docs/DEPLOYMENT.md) — deployment, backup/restore and upgrade notes.

## License

MIT (`LICENSE`). External SeedWeb/seed-libs packages retain their upstream
notices.
