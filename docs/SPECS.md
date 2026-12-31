# SeedPress — Technical Specification

Status: target specification for the 0.2+ evolution; the MVP `0.1.0` baseline
is described in `README.md` and `docs/CODEMAP.md`. Product requirements and
priorities are in `docs/PRD.md`; sequencing is in `docs/ROADMAP.md`.

Conventions: Linux x86-64, Seed + SeedWeb, PostgreSQL 16 (primary target),
loopback HTTP/1.1 behind a TLS reverse proxy, 32 request workers
(`AUTH_SERVER_MAX_WORKERS`), one PostgreSQL connection per request until
pooling is introduced. All application content is stored as Markdown; raw
HTML is never accepted from editors. All migration changes are forward-only
(new version); applied SQL is immutable.

## 1. Architecture and boundaries

- `src/main.sd`: server entry point; migrations, session/permission loading,
  route resolution, worker pool, response headers. Response headers must
  include `Cache-Control: no-store`, `X-Content-Type-Options: nosniff`,
  `X-Frame-Options: DENY`, `Referrer-Policy: strict-origin-when-cross-origin`
  and the CSP allowlist in `main.sd`.
- `src/modules/identity.sd`: local login/logout and optional OIDC (SeedWeb).
- `src/modules/operations.sd`: `/health/live`, `/health/ready`.
- `src/modules/platform.sd`: kernel platform module (mandatory): tenants,
  memberships, per-tenant module activation, scoped resource grants,
  `platform_authz_can`, tenant audit and `/admin/platform` control UI.
- `src/modules/cms.sd`: optional CMS module (first optional module):
  tenant-scoped pages/posts/settings, WYSIWYG/Markdown renderer, admin;
  routes/nav are hidden when `cms` is disabled for the active tenant.
- Implemented modules: core `content` (shared S3-only assets/reviews/locales),
  optional `cms` (CMS), `dns` (dns-auth control plane), `library`
  (books/documents/online reader) and `lms` (text-first courses, quizzes,
  progress, free certificates) — see §17 and `docs/LIBRARY-LMS-PLAN.md`.
  Each module is a separate file under `src/modules/`, owns routes, permissions,
  navigation, migrations and handlers, is registered in `WebModuleRegistry` and
  migrated in validated dependency order. Core modules (`identity`,
  `operations`, `platform`, `content`) are always enabled; optional modules are
  enabled per tenant via `seedpress_tenant_modules`.
- Reusable primitives live in `seed-libs` (with independent consumer/tests)
  and are consumed through the pinned git dependency in `seed.toml`
  (`v0.1.1`, locked in `seed.lock`, fetched into `src/deps/seedlibs/`).
  Application code must not edit `src/deps/seedlibs/` files.
- New packages required for this spec: extension of `analytics` package (P1),
  consolidation of safe Markdown rendering and media/cache/backup primitives
  in `seed-libs`.

## 2. Data model (current + planned)

Current tables (migration `cms-initial`, version 1 — immutable):
- `seedpress_pages(id BIGINT identity PK, slug TEXT UNIQUE NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL DEFAULT '', published INTEGER NOT NULL DEFAULT 1, created_at BIGINT, updated_at BIGINT)`
- `seedpress_posts(id, slug UNIQUE, title, excerpt, body, published, created_at, updated_at)`
- `seedpress_settings(key TEXT PK, value TEXT NOT NULL)`
  keys: `site_name`, `tagline`, `theme_color` (`#RRGGBB`), `hero_title`,
  `hero_text`, `footer_text`, `blog_title`.

Planned migration versions (new versions, never edit `cms-initial`):
- **Content lifecycle:** `published_at BIGINT NULL`, `deleted_at BIGINT NULL`,
  `created_by BIGINT NULL`, `updated_by BIGINT NULL` on pages/posts;
  `seedpress_revisions(id, content_type TEXT, content_id BIGINT, title TEXT,
  excerpt TEXT, body TEXT, created_by BIGINT, created_at BIGINT)` with index
  `(content_type, content_id, created_at DESC)`; optional
  `seedpress_redirects(from_path TEXT PK, to_path TEXT, status INTEGER DEFAULT 301)`.
- **Taxonomies:** `seedpress_categories(id, slug UNIQUE, name, description)`,
  `seedpress_tags(id, slug UNIQUE, name)`,
  `seedpress_post_categories(post_id, category_id, PK)`,
  `seedpress_post_tags(post_id, tag_id, PK)`.
- **Menus:** `seedpress_menus(id, key UNIQUE, name)`,
  `seedpress_menu_items(id, menu_id, label, path, position, parent_id NULL)`.
- **Media:** `seedpress_media(id, filename, stored_name UNIQUE, mime, bytes,
  width INT NULL, height INT NULL, alt TEXT DEFAULT '', created_by, created_at)`;
  local storage path configured by `MEDIA_DIR` (default `data/media`) or an
  S3-compatible bucket configured by `SEEDPRESS_MEDIA_STORAGE=s3` and
  `SEEDPRESS_S3_*`; files served by route, never executed.
- **Analytics:** storage contract owned by `seed-libs/analytics` (append log or
  batched PostgreSQL table); app keeps optional content mapping
  (`content_type`, `content_id`) and dashboard.
- **Users/roles:** reuse SeedWeb tables `seedweb_users`, `seedweb_roles`,
  `seedweb_user_roles`, `seedweb_role_permissions`, `seedweb_sessions`;
  add app-level audit table `seedpress_audit_log(id, user_id, action,
  target_type, target_id, detail, created_at)`.

Validation limits: slug `[a-z0-9-]+`, max 80, no leading/trailing hyphen;
title ≤ 200 bytes; excerpt ≤ 500; body ≤ 100000 bytes; settings ≤ 500 bytes;
theme_color `#RRGGBB`. HTTP body limit must be raised deliberately when media
or larger Markdown forms are enabled; keep a single documented limit.

## 3. Routes, permissions and content lifecycle

Current public routes (no permission): `GET /`, `/blog`, `/blog/:slug`,
`/pages/:slug`, `/style.css`, `/admin-editor.js`.
Current admin routes:
- `GET /admin` — `cms.read`
- `GET/POST /admin/pages*`, `/admin/posts*` — `cms.write`
- `GET/POST /admin/settings` — `cms.settings`

Planned additions:
- Content lifecycle: `POST` delete/restore routes for pages/posts
  (`cms.write`), preview route `GET /preview/:type/:id?token=...` with
  short-lived signed token (noindex/no-store), `GET /admin/revisions` and
  restore route (`cms.write`), `publish_at` scheduling evaluated per request or
  by explicit publish job; public queries filter `deleted_at IS NULL AND
  published = 1 AND (published_at IS NULL OR published_at <= now)`.
- Taxonomies/menus: public `/category/:slug`, `/tag/:slug`, `/search?q=...`;
  admin CRUD routes `cms.write` (menus/taxonomies), search uses parameterized
  full-text (`to_tsquery` over generated `tsvector` columns, migration
  `cms-search-index-v22`) with a bounded token allowlist, prefix matching
  and result limit; no raw SQL. `/search` is public and published-only;
  `/admin/search` is authenticated (`cms.read`) and covers every status.
- Media: `POST /admin/media` (multipart or bounded upload), `GET /media/:name`
  public with safe filename mapping, `POST /admin/media/:id` alt text; upload
  requires `cms.write` + CSRF. Reject unknown MIME, executables/scripts, SVG by
  default; cap bytes and dimensions; store under configured non-webroot or
  controlled directory with random stored names; serve `Content-Type` from
  stored MIME + `nosniff`, no directory listing, no path traversal.
- Users/RBAC: `GET /admin/users`, `POST /admin/users`, `POST /admin/users/:id/role`,
  `POST /admin/users/:id/deactivate`, `POST /admin/users/:id/sessions/revoke`
  — permission `cms.users` (grant admin only); admin UI must require CSRF and
  never expose password hashes. Password reset uses one-time hashed token with
  short TTL (≤ 30 min), single use, sent via SMTP; login never reveals whether
  an email exists.
- SEO: `GET /sitemap.xml`, `GET /robots.txt`; per-content `meta_title`,
  `meta_description`, `og_image`, canonical; JSON-LD generated server-side with
  escaped values. Permalinks configurable in settings; slug change creates a
  301 redirect entry transactionally.
- Admin dashboard: `GET /admin` includes content counts, recent activity and
  analytics summary; optional `/admin/analytics` with date range.

All state-changing routes must validate: registry permission, signed-in
session (where protected), form/content-type, CSRF (`seedweb_csrf` cookie +
submitted token matching session `csrf_hash`), input validation, and must use
parameterized SQL.

## 4. Editor, Markdown and rendering contract

- Editor remains dependency-free `contenteditable` WYSIWYG
  (`templates/admin_editor.js`) or a vetted replacement; it must build DOM
  with `textContent`/created elements, never `innerHTML` for untrusted text,
  and serialize to Markdown matching the server parser.
- Server `cms_markdown_html` (the vendored seed-libs `markdown` package,
  `md_render_hard_breaks`) must:
  - escape `& < > " '` in all literal text and code;
  - allow inline code, strong, emphasis, links and images; URLs only with
    `http://`, `https://`, `mailto:`, `/`, `#`; reject quotes, angle brackets,
    spaces/control chars; links carry `rel="noopener"`;
  - support headings `#`..`######`, unordered/ordered lists, blockquotes,
    horizontal rules, fenced code, pipe tables, paragraphs and `<br>`;
  - never pass raw HTML through; unsupported syntax renders as escaped text;
  - bound inline recursion (`MD_INLINE_MAX_DEPTH`) and keep output linear in
    the input; the caller caps the body (`CMS_BODY_MAX`) because truncating
    HTML mid-tag is worse than the bounded expansion.
- Markdown is stored verbatim in `body`; revisions store previous title,
  excerpt, body snapshot on every save (bounded retention configurable).
- Media insertion in Markdown uses a controlled form (`![alt](/media/<name>)`)
  and the renderer must validate image URLs through the same allowlist and
  attribute escaping; images are rendered with `loading="lazy"` and bounded
  dimensions.

## 5. Users, RBAC, email and sessions

- Roles/permissions:
  - `admin`: `cms.read`, `cms.write`, `cms.settings`, `cms.users` (new),
    optionally `cms.analytics`.
  - `editor`: `cms.read`, `cms.write`; denied settings/users.
  - Future viewer/author roles only by explicit product decision.
- Bootstrap (`examples/auth_server/bootstrap.sd`) creates roles idempotently,
  enforces password length 12..1024 bytes read from stdin, never accepts a
  password argument, and never grants roles by email or OIDC claims.
- SMTP configuration stays in environment/file with restrictive permissions
  (not committed); configuration keys for host/port/user/password/from/TLS.
  Password reset tokens are random ≥ 256 bits, stored hashed, expire ≤ 30 min,
  consumed atomically; responses are generic to avoid account enumeration.
- Sessions remain opaque, hashed in DB, revocable, 8 h TTL (configurable),
  `HttpOnly`, `SameSite=Lax`, `Secure` when `COOKIE_SECURE=true`.
- Audit log records admin login/logout, content create/update/delete/restore,
  media upload/delete, settings/user/role changes with user id and timestamp;
  audit UI/admin route requires `cms.read`/`cms.users`; never log secrets or
  raw passwords.

## 6. Analytics specification (P1, seed-libs first)

Ownership:
- `seed-libs/analytics` provides: event record/append, concurrency-safe
  backend interface, aggregation (day, path/content, status, referrer/UTM),
  privacy hashing, bot/filter rules, retention/compaction, JSON/CSV export,
  unit/consumer examples.
- SeedPress provides: server-side event hook in request pipeline, mapping to
  content id/type, `/admin/analytics` dashboard/templates, settings for
  retention/external snippet; no generic aggregation logic duplicated in app.

Event fields: timestamp/day bucket, method, route/handler, status bucket,
content_type/content_id (optional), path (normalized, no query with sensitive
params), referrer host (bounded), UTM fields (bounded), anonymous visitor key
= HMAC/SHA-256(secret, day | ip | user-agent) truncated; raw IP/UA are not
stored. Never record authenticated user ids in analytics.

Exclusions: `/admin*`, `/login`, `/logout`, `/health/*`, `/style.css`,
`/admin-editor.js`, static/media? (configurable), bots by UA heuristic,
requests with status 0; sample/config cap. Retention default 90 days, daily
aggregation and purge.

Concurrency/performance: must be safe with 32 spawned workers. Preferred
approach: append compact line to a log file with `O_APPEND`/single write per
request, periodically aggregate/compact into PostgreSQL (or batch inserts);
no shared in-memory mutable counters across workers. Load test gate: after
implementation, compare `tools/load-test.sd 32 250 /` against the baseline
(~800 req/s, p95 ~50 ms) and document the delta; failure to stay within agreed
budget (e.g., ≤ 10% p95 regression and no error-rate increase) blocks merge.

External integration: optional settings key to inject a provider snippet
(Plausible/Umami/GA4) only after explicit admin configuration; disabled by
default; docs cover consent/LGPD and CSP adjustments.

## 7. Operations, backup, import/export and performance

- Backup/restore: document and script `pg_dump` + media directory archive,
  restore drill with exact content check and tamper detection; export content
  as Markdown+JSON archive including metadata/taxonomies/menus/settings;
  import validates sizes/types and never executes SQL from archive.
- WordPress importer (P1): parse WXR XML offline/CLI; map posts/pages,
  categories/tags, authors, dates, slugs, Markdown conversion; dry-run report
  and explicit confirmation; no media fetch over network in first version.
- Performance: P0/P1 introduces connection pooling or persistent DB connection
  per worker and page/content cache invalidated on write; templates loaded
  once per process/worker rather than per request. Add cache headers for
  public static/content where safe; keep `no-store` for admin/login. Load
  gates run on a fixed reference host and record raw artifacts; targets in
  `docs/PRD.md` (≥2× baseline initial, then 5–10k req/s with cache/edge).
- Deployment: systemd/service supervision, reverse proxy TLS (`COOKIE_SECURE=true`,
  explicit `TRUSTED_PROXIES`), migrations explicit before deploy, health
  checks, log rotation, backup retention; production validation gate remains.

## 8. Security and verification gates

Required invariants:
- RBAC route registry + signed-in check + CSRF on all mutation routes;
- output escaping/template autoescape and safe Markdown allowlist; no raw
  HTML; admin JS DOM-safe;
- parameterized SQL only; path handling confined to configured media dir;
  upload MIME/size validation; no secrets in logs/argv/repo;
- security headers and CSP kept; cookie flags; login throttling; generic
  auth errors;
- bootstrap password length 12..1024; mutation/audit tests for each new
  feature; smoke test extended for RBAC/CSRF/XSS/upload path traversal/slug
  redirects; manual/browser check for editor round-trip;
- external security audit and production-scale validation are release gates
  (tracked in `docs/SECURITY.md`/roadmap), not optional.

## 9. Acceptance and testing contract

- `seed tools/build.sd` (seed_project verify/check/build + helpers) and
  `seed tools/smoke-test.sd` must pass.
- Every new route/permission has positive and negative tests (guest 303 to
  login, wrong role 403, invalid CSRF 403, invalid input 400/422, valid flow
  success and DB persistence).
- Migrations have ledger checksum; tests use disposable PostgreSQL and never
  mutate production data.
- Load test artifact updated on performance-affecting changes; no unmeasured
  claims in docs.
- Documentation updated in the same change: `README.md`, `seedpress.md`,
  `AGENTS.md`, `docs/CODEMAP.md`, `docs/ADMIN.md`, `docs/SECURITY.md`,
  `docs/ROADMAP.md`.

## 10. Open technical decisions

1. Analytics storage backend: file append + aggregate vs PostgreSQL batch
   table (decide after load measurement).
2. Media storage abstraction local vs S3-compatible in 0.2.
3. Comments: none vs native moderated vs external embed.
4. Theme/extension package format and hook API surface.
5. Pooling implementation (`postgres` package vs worker-held connection) and
   cache invalidation across workers.
6. CI policy for SeedPress and release/tag approval workflow.

## 11. Implementation status additions (2026-12-17)

Implemented deviations/details from the target above:

- Preview is an authenticated admin route `GET /admin/preview?type=page|post&id=N`
  requiring `cms.write` (no public signed-token route yet); it renders
  unpublished content with `noindex, nofollow` and a preview banner.
- Media upload uses urlencoded hex form data (`filedata`) submitted by
  `templates/admin_media.js` so binary content never enters Seed's
  UTF-8-validated string slices; the server decodes hex into bytes, validates
  magic bytes (PNG/JPEG/GIF/WebP/AVIF/PDF; raster images are re-encoded to
  AVIF by `avifenc`/`SEEDPRESS_AVIF_ENCODER` when it is available and the
  result is valid and smaller), caps at 500 KB, stores random names
  under `MEDIA_DIR` (default `data/media`) and serves via `/media/:name`.
  Featured image selection exists on posts (`featured_media_id`).
- Slugs/taxonomies: categories/tags are managed at `/admin/taxonomies` and
  assigned to posts as comma-separated names; existing taxonomy names are
  matched case-insensitively before slug creation (accent transliteration for
  common Portuguese characters).
- Users/RBAC adds permission `cms.users` (admin only) for `/admin/users`
  create/role/status/session-revoke/reset-link actions with last-admin and
  self-deactivation guards. Reset links are generated by an admin and shown
  once; `/forgot-password` also emails a link via SMTP (implicit TLS, env
  config + PEM CA) with generic responses.
- Analytics uses the vendored `seed-libs/analytics` package with a new
  `analytics_append_event` stateless append helper; events are line-appended
  to `SEEDPRESS_ANALYTICS_LOG` (default `data/analytics.log`) by the server
  after public GET responses; `/admin/analytics` aggregates via
  `analytics_open`/`analytics_paths_sort`. External snippet settings and
  retention/compaction scheduling are not implemented yet.
- Backup/restore are shell scripts (`tools/backup.sd`, `tools/restore.sd`,
  `tools/backup-drill.sd`) using `pg_dump`/`pg_restore` plus media tar with
  SHA-256 checksums; content export is `GET /admin/export` JSON.
- Content import at `/admin/import` (`cms.write` + CSRF): SeedPress JSON export
  or WordPress WXR up to 500 KB/2000 items; validates slugs/lengths/URLs/JSON
  depth, converts WXR HTML to Markdown (strips script/style, no network media
  fetch), dry-run report first, explicit `confirm=1` to write, upsert by slug,
  audit entry `content.import`; Markdown front-matter import
  (`markdown-post`/`markdown-page`) supported too.
- Password reset email: `/forgot-password` creates a hashed single-use 30-min
  token and sends it via vendored `smtp`/`tls`/`x509` (implicit TLS, default
  port 465) when `SEEDPRESS_SMTP_HOST/PASSWORD/FROM` and a PEM CA are present;
  generic response always; admin-generated copyable link remains.
- Performance: public HTML cache raises anonymous GET throughput to ~3.8k
  req/s (p95 11 ms) on the lab host; the accept loop keeps a PostgreSQL
  connection pool (up to 32 idle handles, liveness probe/reconnect) reused by
  per-request tasks, improving dynamic DB-backed search 497→1338 req/s
  (p95 37→13 ms); template/i18n catalog in-memory caching for dynamic requests
  remains pending.
- Cache pruning: `cms_cache_bump()` rewrites the generation token and removes
  all `.html` files in `SEEDPRESS_CACHE_DIR` (default `data/cache`).
- Shared template/i18n cache: `cms_shared_cache_init()` allocates a 2 MiB
  shared page via vendored `src/sync` and publishes its address to request
  tasks; 32 fixed slots of 48 KiB cache templates and `i18n/*.tsv` with
  length/generation metadata and a lock for writes. Reads copy slot bytes into
  a string; generation mismatch or missing slot reloads from disk
  (`SEEDPRESS_TEMPLATE_DIR`/`SEEDPRESS_I18N_DIR` overrides allow isolated
  tests); entries larger than the slot fall back to disk. `cms_cache_bump()`
  increments the shared generation, invalidating all slots on admin mutations;
  server restart starts a fresh page. File edits while running require a bump
  (admin mutation) or restart.
- Markdown import: `/admin/import` format `markdown-post`/`markdown-page`
  parses optional `---` front matter (`title`, `slug`, `type`, `status`,
  `excerpt`, `meta_title`, `meta_description`, `date`, `categories`, `tags`) or
  derives the title/slug from a leading `# Heading`.

### i18n addition (v3, implemented 2026-12-17)

- Migration `cms-i18n-v3` adds `seedpress_page_translations(page_id, locale,
  title, body, meta_title, meta_description, updated_at)` and
  `seedpress_post_translations(post_id, locale, title, excerpt, body,
  meta_title, meta_description, updated_at)`, plus settings `default_locale`
  (`pt-BR` default) and `supported_locales` (`pt-BR,en`).
- Public routes exist unprefixed (default locale) and prefixed `/pt-br/...`
  and `/en/...` for home/blog/post/page/search/category/tag. Handlers derive
  locale from the path prefix, load `i18n/<locale>.tsv` UI catalog (with
  pt-BR fallback), choose translated title/body/meta when present, fall back to
  default content otherwise, and localize canonical/OG/sitemap URLs and slug
  301 redirects. Layout renders language-switcher links using the unprefixed
  path converted to each supported locale.
- Admin content edit forms accept `?locale=pt-BR|en`; saving a non-default
  locale upserts the translation table only (slug/publication/taxonomies stay
  owned by default content). Admin settings validate default/supported locales.
  Public templates use `{{t_*}}` keys from the TSV catalogs; admin UI remains
  pt-BR for now.

### English default + automatic locale detection (v16, implemented 2026-12-17)

- Migration `cms-english-default-v16` updates seed default settings
  (`default_locale`, `admin_locale` → `en`; `supported_locales` →
  `en,pt-BR,es`), translates seeded settings/pages/post to English
  (`about`/`services`/`contact`/`welcome-to-seedpress`), inserts 301 redirects
  from old Portuguese slugs and seeds `pt-BR` translations for that content.
- `cms_ui_load` base fallback catalog is `en.tsv`; defaults/fallbacks in
  `cms_default_locale`, `cms_admin_locale`, `cms_base_context_locale` and
  `cms_supported_locales` are English/`en,pt-BR,es`.
- `cms_context_locale` precedence: path prefix (`/pt-br`, `/es`, `/en`) →
  `seedpress_lang` cookie (if valid+supported) → `Accept-Language` match
  (`pt`→pt-BR, `es`→es, `en`→en) → default locale. Public HTML cache key for
  unprefixed paths includes the sanitized `Accept-Language` tag; cookie/query
  requests bypass cache. Smoke verifies English default, pt-BR/es content+UI,
  Accept-Language detection and cache/prune.
- Default locale select supports `en`/`pt-BR`/`es`/`zh-Hans`; the admin UI
  catalog covers all keys. There is one UI locale per request (see
  `cms-unified-locale-v21` below); comment/contact form minimum fill time
  raised to 2 s.

### Third locale `es` (implemented 2026-12-17)

- `cms_locale_valid` allows `pt-BR`, `en`, `es`, `zh-Hans`;
  `default_locale` and `supported_locales` accept `es`. `cms_path_locale`/`strip_locale`/
  `locale_prefix`/cache eligibility handle `/es`; language links add
  `lang_es_url`/`has_es`/`lang_es_active` and layout renders ES switcher when
  supported.
- Routes registered for `/es`, `/es/blog`, `/es/blog/:slug`,
  `/es/blog/:slug/comments`, `/es/pages/:slug`, `/es/search`,
  `/es/category/:slug`, `/es/tag/:slug`, `/es/contact` (GET/POST). Admin
  content forms add `?locale=es` link (`locale_es_url/active`).
- `i18n/es.tsv` covers all 417 keys (public UI, admin_ui_*, admin_err_*,
  comments/status/range/editor labels); `cms_ui_load` overlays it over pt-BR.
  `admin_ui_es`/`lang_es` labels added to pt-BR/en; settings default-locale and
  admin-locale selects include `es`. Smoke verifies Spanish home/blog/contact,
  hreflang switcher, saved Spanish page translation and Spanish admin
  dashboard/settings/validation error.

### Theme ZIP upload/validation (implemented 2026-12-17)

- `/admin/themes` `action=upload` (`cms.settings` + CSRF) accepts hex-encoded
  stored ZIP (max 256 KB, ≤16 entries, ≤60 KB/entry, no encryption/data
  descriptors/duplicates/NUL) and validates slug `[a-z0-9-]{1,64}` (not
  `default`, must not exist). Entries allowed: `theme.toml` + `templates/<name>`
  for layout/home/page/post/blog/archive/search/login/forgot/reset/contact/
  login_2fa/style.css/editor+media JS/favicon; absolute/traversal/backslash or
  other paths rejected before writes. Manifest name/version/description bounds
  validated; writes via `fs_write_text`, audits `theme.upload`; then normal
  activation. `admin_theme_upload.js` encodes file to hex like media upload.
- Public HTML cache store skips post pages containing a comment form CSRF token
  (`name="post_id"`) so tokens/time proofs are never cached.

### External comment moderation API (v15, implemented 2026-12-17)

- Migration `cms-comment-moderation-v15` adds `comment_moderation_url` and
  `comment_moderation_secret` (URL validated http(s) ≤500, secret ≤200).
- `cms_comment_moderate` POSTs `{"event":"comment.moderate","time","data":
  {post_id,post_slug,post_title,author,email,body}}` with optional HMAC-SHA256
  `X-SeedPress-Signature` (3 s timeout, IPv4 HTTP/HTTPS like hooks). Parses
  bounded JSON response `{"action":"approve|spam|pending"}`: `approved` inserts
  directly approved, `spam` inserts status `spam` (hidden publicly, visible in
  `/admin/comments`), `pending`/non-2xx/timeout/malformed fail open to
  `pending`. Notification e-mail/webhook fire only for pending; auto-approved
  emits `comment.approved`. Smoke uses `tools/hook_test_server.sd /moderation`
  returning spam for SPAM bodies and verifies storage/visibility/delete.

### Contact SMTP notification (v14, implemented 2026-12-17)

- Migration `cms-contact-notify-v14` inserts setting `contact_notify_email=''`.
- `/admin/settings` edits it (validated e-mail ≤320); `cms_contact_store` sends
  a plain/HTML notification via `cms_send_mail` (name/email/subject/body
  escaped, `/admin/messages` link) after storing a contact message; SMTP
  failures are logged and never fail storage. `tools/smtp-test.sd` verifies
  reset + comment + contact notifications end-to-end. No retry queue.

### Outbound runtime event webhooks (v13, implemented 2026-12-17)

- Migration `cms-hooks-v13` inserts settings `hook_url=''`, `hook_secret=''`,
  `hook_events='contact.received,comment.pending,comment.approved'`.
- `cms_hook_emit(conn,event,data_json)` posts JSON
  `{"event","time","data"}` to `hook_url` (http/https, IPv4 resolution,
  `http_request_ipv4` / `http_tls_request_ipv4_with_ca`, 3 s timeout) with
  `Content-Type: application/json`, `User-Agent`, `X-SeedPress-Event` and
  optional `X-SeedPress-Signature: sha256=<HMAC-SHA256(secret,body)>`.
  Events emitted: `contact.received` (contact store), `comment.pending`
  (comment store), `comment.approved` (admin approve). Event allowlist is
  matched; failures are logged only and never block the originating request.
- `/admin/settings` edits URL/secret/events with URL validation (`http(s)`
  parse, ≤500), secret/events bounds; smoke runs `tools/hook_test_server.sd`
  and verifies contact/comment delivery and signature.

### In-process local plugin API (v17, implemented 2026-12-17)

- Migration `cms-plugins-v17` inserts setting `plugins_enabled=''`.
- Plugins are Seed modules compiled into the SeedPress binary (no dynamic
  loading, upload or archive extraction); hook implementations live in
  `src/modules/plugins.sd`. Adding a plugin means adding its known name and
  wiring its filter/action into the hook chains, then enabling it per site.
- `plugins_enabled` is a comma-separated allowlist of known plugin names
  (currently `sample`), displayed/edited in `/admin/settings` per tenant;
  validation rejects malformed/unknown names with packaged `admin_err_plugins`.
  Reads go through the tenant-scoped settings table (`plugins_enabled_raw`) and
  invalid stored values fail closed (empty).
- Hook points: `plugins_filter_content(conn, kind, slug, body)` filters default and
  translated page/post Markdown before persistence; `plugins_filter_public_html(
  conn, path, html)` filters rendered HTML before write and cache store (cache
  invalidated by admin settings save redirect); `plugins_on_event(conn, event,
  target_type, target_id, detail)` observes/mutates audit event detail.
- Built-in `sample` plugin: replaces `[SAMPLE_PLUGIN]` with
  `*Sample plugin active*` in content, injects
  `<meta name="seedpress-plugin-sample" content="1">` into non-admin public
  HTML `<head>`, appends ` [plugin-sample]` to audit details. Smoke verifies
  enable/toggle-off, invalid config rejection, content rewrite, public HTML
  injection, audit event hook and cache invalidation.

### RSS feed + privacy/cookie/LGPD helpers (v18, implemented 2026-12-17)

- Migration `cms-privacy-feed-v18` inserts settings `privacy_text=''`,
  `cookie_notice_enabled='0'`, `cookie_notice_text=''`.
- `GET /feed.xml` and locale paths `/en/feed.xml`, `/pt-br/feed.xml`,
  `/es/feed.xml` (`cms.feed`) return `application/rss+xml; charset=utf-8`
  RSS 2.0 with channel title/description from settings, localized link,
  language, lastBuildDate, atom self link, and up to 20 published posts
  (translated title/excerpt fallback, localized item links/guid, RFC-822 UTC
  dates). All dynamic XML values pass HTML/XML escaping. Layout head exposes
  `<link rel="alternate" type="application/rss+xml">`. Feed responses are
  dynamic (not HTML-cached).
- `GET /privacy` and locale paths (`cms.privacy`) render `privacy.html` with
  Markdown from `privacy_text` (escaped/no raw HTML, same renderer as pages);
  when empty, localized default `privacy_default_text` catalog copy is used.
  Canonical/OG/meta are localized; `/privacy` is public HTML-cache eligible.
- Optional cookie notice: when `cookie_notice_enabled=1`, the public layout
  (not admin/login/reset) renders a hidden banner with `cookie_notice_text`
  (or localized default `cookie_notice_default`) and loads local
  `/cookie-notice.js` (`cms.cookie.js`); the script shows the banner unless
  the non-HttpOnly preference cookie `seedpress_cookie_ok=1` exists and sets it
  for 180 days with `SameSite=Lax` (plus `Secure` under HTTPS). No third-party
  script or server-side tracking depends on it.
- `/admin/settings` edits `privacy_text` (≤20000), `cookie_notice_enabled`
  (`0|1`) and `cookie_notice_text` (≤500) with validation
  (`admin_err_privacy`); labels/hints localized in en/pt-BR/es. Smoke verifies
  default/localized/custom privacy pages, feeds, layout links, cookie banner
  and script, admin field translation and absence of the banner in admin.

### Theme marketplace registry (v19, implemented 2026-12-17)

- Registry repository: `https://github.com/aerunti/seedpress-themes`
  (themes submitted by pull request). Layout: `registry.json` (`version: 1`,
  `themes: [{slug,name,version,description,zip}]`),
  `themes/<slug>.zip.hex` (lowercase hex of a stored/uncompressed ZIP; the
  `.zip.hex` text transport avoids binary HTTP in SeedPress), contributor
  tools `tools/package_theme.sd` (builds a compliant stored ZIP from a source
  directory) and `tools/validate.sd` (manifest/allowlist/size/URL/duplicate
  validation), plus PR template. `registry.json` starts empty; first theme is
  added by PR.
- Migration `cms-theme-registry-v19` inserts setting `theme_registry_url`
  default `https://raw.githubusercontent.com/aerunti/seedpress-themes/main/registry.json`.
  `/admin/settings` edits it (`admin_err_theme_registry_url`); empty disables
  the marketplace; HTTPS required except loopback (`127.0.0.1`/`localhost`)
  HTTP for local tests.
- `GET /admin/themes?marketplace=1` (`cms.settings`) fetches the JSON registry
  (GET, 3 s timeout, ≤100000 bytes, system CA roots), validates up to 50
  entries (slug `[a-z0-9-]{1,64}` not `default`, name ≤120, version ≤40,
  description ≤500, zip URL HTTPS/loopback and **same host+scheme** as
  registry), deduplicates slugs and renders `admin_themes_marketplace.html`
  (localized en/pt-BR/es labels; registry errors shown on-page, page status
  422 on error).
- `POST /admin/themes` `action=install_remote` requires CSRF + `cms.settings`;
  it re-fetches the registry, looks up the slug, downloads the package (hex,
  ≤524288 chars), validates it through the same `cms_theme_zip_read` +
  manifest/allowlist path as local upload, refuses existing slugs, writes
  `themes/<slug>/`, audits `theme.install_remote` and redirects. Activation is
  the existing separate `action=activate`. Smoke starts a local HTTP registry,
  verifies rejection of non-loopback HTTP registry URL, marketplace listing,
  remote install/audit/list/activation/rendering and restores default theme.
- RSS feed and privacy/cookie/LGPD helpers are implemented as v18 above.

### GA4 snippet + comment notification (v12, implemented 2026-12-17)

- Migration `cms-ga4-notify-v12` inserts setting `comment_notify_email=''`.
- External analytics provider `ga4` accepts validated `G-...` ID only; layout
  renders fixed `https://www.googletagmanager.com/gtag/js?id=<id>` plus local
  `/ga4-init.js?id=<id>` (served by `cms_public_ga4_js` only when provider is
  ga4; ID validated/escaped; no inline script). CSP adds
  googletagmanager.google-analytics origins only when GA4 is active.
- `cms_send_mail` factors SMTP implicit-TLS sending for reset and notifications.
  When `comment_notify_email` is configured in settings (validated e-mail),
  `cms_comment_store` sends a plain/HTML notification (post title/slug,
  author/email/body escaped, `/admin/comments` link) after inserting the
  pending comment; SMTP errors are logged and never fail comment storage.
  `tools/smtp-test.sd` verifies reset + comment notification emails end-to-end.
  No retry queue; external comment integrations still pending.

### Optional moderated comments (v11, implemented 2026-12-17)

- Migration `cms-comments-v11` adds `seedpress_comments(id, post_id,
  author_name, author_email, body, status pending/approved, ip_hash,
  created_at, approved_at)` with post/status index and setting
  `comments_enabled=0` (off by default).
- When enabled, `cms_public_post` loads approved comments and renders the
  localized comment form with generated double-submit cookie
  `seedweb_comment_csrf` (CmsReply emits Set-Cookie), signed `started`/`proof`,
  hidden post_id and honeypot `website`. `POST /blog/:slug/comments` (and
  `/en/...`, `/pt-br/...`) is handled in `main.sd` (`comment.submit`):
  urlencoded + CSRF + proof, honeypot fake success, 2s..24h fill-time check,
  validation (name ≤100, optional valid email ≤320, body 1..3000), per-IP-hash
  rate limit 5/hour via `cms_comment_store`, redirects back with
  `?comment=ok|invalid|rate`. Comments are stored `pending`; only approved
  rows are rendered (body escaped).
- `/admin/comments` (`cms.write`) lists last 100 comments and supports
  approve/pending/delete (CSRF + audit `comment.approve/pending/delete`);
  settings select toggles `comments_enabled` (0/1). Public comment routes are
  dynamic (not cached). No comment e-mail notification/external integration.

### Admin UI catalog translation (v10, implemented 2026-12-17)

- Migration `cms-admin-locale-v10` adds setting `admin_locale` (default
  `pt-BR`, allowed `pt-BR`/`en`), editable on `/admin/settings`.
- `cms_base_admin_context` loads the site context and overlays the admin locale
  catalog (`i18n/<admin_locale>.tsv`) so admin pages/layout use `t_admin_ui_*`
  keys; public pages keep the site locale.
- All `templates/admin_*.html` static text/labels/placeholders use
  `admin_ui_*` keys (222 keys in `i18n/pt-BR.tsv` and `i18n/en.tsv`); dashboard
  statuses and analytics range labels use `admin_status_*`/`admin_range_*`;
  editor URL alerts use `data-msg-*` attributes populated from
  `admin_editor_*` keys. `web_template` context key limit raised 256→1024→4096 with sorted context snapshots (O(n log n) duplicate check, binary-search lookups, loops beyond 1024 items)
  (seed-libs + vendored copy). Smoke switches `admin_locale=en` and verifies
  English dashboard/settings/analytics/security/messages/import/themes/audit/
  page form.
- Admin handler validation/error literals use `admin_err_*` TSV keys via
  `cms_admin_t(conn,key)` inside admin functions with a connection (validation,
  2FA, taxonomy, settings, media, import errors); smoke checks `Invalid
  retention (use 1..3650 days)`. Later milestones added `es` and `zh-Hans`.

### Unified UI locale (v21, implemented 2026-12-22)

- `main.sd` resolves one locale per request with `cms_context_locale`
  (path prefix → `seedpress_lang` cookie → `Accept-Language` →
  `default_locale`) and stores it on the Postgres session with
  `set_config('seedpress.locale', ...)`, the same request-scoped pattern as
  `seedpress.tenant_id`.
- `cms_admin_locale` reads that session value, so `cms_base_admin_context` and
  `cms_admin_t` render the admin panel in the same language as the public site
  (header active language included). Migration `cms-unified-locale-v21`
  deletes the `admin_locale` setting and `/admin/settings` no longer shows an
  admin-language selector.
- Locale-prefixed public HTML responses set the `seedpress_lang` cookie
  (`Path=/; HttpOnly; SameSite=Lax; Max-Age=1 year`) so the chosen language
  survives into `/admin`, which has no locale prefix.

### UTM/referrer + external snippet addition (v9, implemented 2026-12-17)

- Migration `cms-external-analytics-v9` adds settings `analytics_provider`
  (`off` default, `plausible`/`umami`) and `analytics_provider_id` (validated
  `[A-Za-z0-9._-]{1,100}`, required when enabled). Settings page edits both;
  `cms_external_analytics_init` syncs process env provider/id/CSP origin at
  startup and settings save.
- Layout renders `<script defer>` for Plausible (`https://plausible.io/js/script.js`
  + `data-domain`) or Umami Cloud (`https://cloud.umami.is/script.js` +
  `data-website-id`) only when enabled; `cms_security_csp()` adds only that
  origin to `script-src`/`connect-src` (including cached HTML responses).
  Third-party scripts/cookies require operator consent/LGPD docs; default off.
- `cms_analytics_record` appends `<log>.refs` lines `day,status,source,medium,
  campaign,referrer_host,country,region,city,city_pt_br,latitude_tenths,
  longitude_tenths` from UTM query params, Referer
  host (sanitized/truncated; no raw IP/full URL) and, when
  `SEEDPRESS_GEOIP_DB` points at a MaxMind DB, the coarse location of the
  transient client address (the address itself is never stored; country/
  region/city only, older 6-field lines still parse). `source` falls back to
  referrer host or `direct`. `/admin/analytics` shows top sources/referrers/
  campaigns/locations per range; JSON export includes arrays `sources`,
  `referrers`, `campaigns`, `locations`; compaction drops `.refs` lines older
  than cutoff.
- `/admin/analytics/map.svg?range=7|30|all` (`cms.read`) renders the world map
  as server-side SVG: `templates/world-map.svg` (Natural Earth public domain,
  generated by `tools/world-map-svg.sd`) filled per country from the `.refs`
  country field, with a circle per city at its tenths-of-a-degree coordinates
  (top 200). No JS, no external tiles or fonts; the page embeds it with an
  `<img>` under the locations panel.

### 2FA recovery codes + admin reset addition (v8, implemented 2026-12-17)

- Migration `cms-recovery-v8` adds `seedpress_user_recovery_codes(user_id,
  code_hash PK(user_id, code_hash), used_at, created_at)`.
- Confirming 2FA generates 8 random codes (`XXXXX-XXXXX`, 10 hex chars),
  stores only `sha256(user_id|recovery|normalized)`, and renders them once.
  `action=regenerate` requires a valid current TOTP code and replaces them;
  disable deletes TOTP/challenges/recovery codes.
- Login challenge verification accepts TOTP or an unused recovery code; a
  valid recovery code is marked `used_at`, audited `totp.recovery_used`, and
  consumes the challenge; same attempt limit applies.
- `/admin/users` adds `action=reset_2fa` for another user (`cms.users` + CSRF,
  audited `totp.admin_reset`), deleting TOTP/challenges/recovery codes; resetting
  one's own user must go through `/admin/security` with a current code.

### Local themes addition (v7, implemented 2026-12-17)

- Migration `cms-theme-v7` inserts setting `theme_slug=default`.
- Theme package directory `themes/<slug>/` (override `SEEDPRESS_THEMES_DIR`):
  required `theme.toml` (`name`, `version`, `description` string fields) and
  optional `templates/<name>` files overriding base templates/assets
  (`layout.html`, `home.html`, `page.html`, `post.html`, `blog.html`,
  `style.css`, `admin_editor.js`, etc.).
- Server startup loads `theme_slug` into process env
  `SEEDPRESS_ACTIVE_THEME`; `cms_read_template` checks the active theme
  override first, then the shared-memory/base template cache. Theme assets
  (`style.css`, editor/media JS) use the same override reader. Theme slug is
  allowlisted `[a-z0-9-]{1,64}` (no path traversal).
- `/admin/themes` (`cms.settings`) lists `default` plus valid local packages and
  activates one (`action=activate`, CSRF, audit `theme.activate`, cache bump).
  Invalid/nonexistent slugs return 422. ZIP upload/validation is implemented
  below; PR-based marketplace registry installs in v19 above.

### 2FA + audit retention addition (v6, implemented 2026-12-17)

- Migration `cms-security-v6` adds `seedpress_user_totp(user_id PK, secret,
  confirmed, created_at, confirmed_at)`, `seedpress_login_challenges(token_hash
  PK, user_id, expires_at, attempts, created_at)` and setting
  `audit_retention_days=90`.
- TOTP helpers in `cms.sd`: base32 encode/decode, HMAC-SHA1, RFC 6238 6-digit
  codes with 30 s step and ±1 window (`cms_totp_new_secret`, `cms_totp_verify`).
- `/admin/security` (`cms.read`, own account): begin generates pending secret
  and shows secret + `otpauth://` URI; confirm verifies code and sets
  confirmed; cancel removes pending; disable requires a valid current code and
  deletes the secret/challenges. Actions audited (`totp.begin/confirm/cancel/
  enabled/disabled`).
- Login: after password auth, if confirmed TOTP exists, creates a hashed
  challenge token (5 min TTL), sets HttpOnly `seedweb_2fa` cookie and redirects
  `/login/2fa`; GET renders localized form; POST requires double-submit CSRF,
  verifies TOTP via challenge join with active user, increments attempts on
  wrong codes (max 5 then invalidates), and only then creates the session.
  No recovery codes or admin reset flow yet.
- Audit retention: `/admin/audit` form saves `audit_retention_days` (1..3650)
  and prunes rows older than retention (`cms.users` + CSRF, audited
  `audit.retention`/`audit.prune`).

### Analytics filters/export/retention addition (v5, implemented 2026-12-17)

- Migration `cms-settings-v5` inserts setting `analytics_retention_days=30`
  (validated 1..365).
- `seed-libs/analytics` adds `analytics_day_errors_at`,
  `analytics_day_errors`, and `analytics_rollup(a, keep_from_day)` which
  rewrites deduplicated `.days` summaries for all non-newest days, saves
  `.paths`, and compacts raw lines older than `keep_from_day` (summaries kept
  forever).
- `/admin/analytics?range=7|30|all` (default 30) computes range views/errors/
  summed day-visitors and filtered day rows; top paths remain cumulative
  history. `/admin/analytics/export?format=json|csv&range=...` returns range
  JSON (days + paths) or CSV (`day,views,errors,visitors`).
- `POST /admin/analytics` (`cms.settings` + CSRF) saves retention days or
  compacts now; audited (`analytics.retention`, `analytics.compact`).
  `build/seedpress analytics-compact [days]` and `build/seedpress analytics-compact`
  run the same rollup for cron/systemd.
- Not implemented: referrer/UTM fields, external snippet setting.

### Contact form addition (v4, implemented 2026-12-17)

- Migration `cms-contact-v4` adds `seedpress_contact_messages(id, name,
  email, subject, body, status, ip_hash, created_at, read_at)` with indexes on
  `created_at` and `(ip_hash, created_at)`.
- Public routes `GET/POST /contact`, `/en/contact`, `/pt-br/contact`
  (handlers `contact`/`contact.submit` in `main.sd`): GET sets a double-submit
  `seedweb_contact_csrf` cookie and renders a localized form with hidden
  `started` + `proof = sha256(token | started | seedpress-contact)`. POST
  requires urlencoded form, valid double-submit CSRF, matching proof; rejects
  fill times < 1 s or > 86400 s (422); honeypot `website` field returns the
  success redirect without writing; validates name (≤100), email (valid, ≤320),
  subject (≤200), body (1..5000); per client-key hash rate limit of 5 messages/
  hour; stores only SHA-256(ip hash key) (never raw IP); success redirects 303
  to `/contact?sent=1`. Contact routes are excluded from public HTML cache.
- Admin `/admin/messages` (`cms.write`) lists last 100 messages and supports
  mark read/unread/delete with CSRF + audit (`contact.read`, `contact.delete`);
  dashboard link added. No e-mail notification or comment system yet.

### Public HTML cache + DB pool addition (implemented 2026-12-17)

`auth_server_client_worker` calls `cms_public_cache_serve` before opening
PostgreSQL for GET requests. Cache eligible = anonymous (no Cookie header),
no query string, public content paths (home/blog/post/page/category/tag and
locale-prefixed content variants only; admin/login/search/media/contact/assets
bypass). Cache key =
SHA-256(`request.target | data/cache/version`); body stored at
`data/cache/<key>.html` under `SEEDPRESS_CACHE_DIR` (default `data/cache`);
generation token rewritten by `cms_cache_bump()` on every `cms_redirect`
(admin mutations), which also removes old `.html` files. Cache misses render
normally and store on status 200 text/html. Cached hits still emit security
headers, analytics record and request log.

DB pool: the main accept loop keeps an idle list of up to 32 PostgreSQL
connections borrowed by per-request tasks (`auth_server_request_child`); each
dynamic request probes the handle (`SELECT 1`) and reconnects once on failure,
returning the handle to the pool; cache hits return the handle untouched.
Connections close on shutdown. Template/i18n catalog in-memory caching for
dynamic requests remains pending.

## 12. Platform modules, tenancy and scoped RBAC (implemented 2026-12-18)

- **Tenant model**: `seedpress_tenants` (default seed id `1`, slug `default`),
  `seedpress_tenant_members(tenant_id, user_id, role_key, member_kind
  internal|external|guest, status active|invited|disabled)`,
  `seedpress_tenant_modules(tenant_id, module_key, enabled, config)`,
  `seedpress_resource_grants(id, owner_tenant_id, resource_type,
  resource_id, grantee_tenant_id NULL, grantee_user_id NULL, role_key,
  expires_at NULL, created_by, created_at)` and tenant columns on
  `seedpress_audit_log` (`tenant_id`, `actor_tenant_id`,
  `resource_tenant_id`). Platform migrations are forward-only:
  `platform-tenancy-membership` (v1) and `platform-audit-tenant-defaults` (v2).
- **Tenant context**: requests resolve the active tenant from the signed-in
  user's accessible tenants (membership, legacy default-tenant role, or
  unexpired grant) with default preference for membership/legacy tenant `1`;
  explicit `seedpress_tenant=<id>` cookie must name an accessible tenant and
  malformed/duplicate cookies fail closed (`403`). The resolved tenant is set
  as PostgreSQL session GUC `seedpress.tenant_id`
  (`platform_set_session_tenant`) for explicit predicates and FORCE RLS
  defense-in-depth; single-tenant deployments keep tenant `1` invisibly.
- **Authorization**: `platform_user_permissions` computes effective
  permissions per tenant (membership roles; default tenant also unions legacy
  `seedweb_user_roles`), rejects inactive users. `platform_authz_can(conn,
  user_id, tenant_id, permission_key, resource_type, resource_id)` combines
  active user, accessible tenant, tenant role/legacy permission, and an
  unexpired resource grant with the referenced role permission; handlers must
  use central checks instead of bare role/tenant checks. Grants do not widen
  sibling resources; revoking/expiring or disabling the owning module denies.
- **Module gating**: `platform_registry_request_resolve` and
  `platform_navigation_authorized` apply per-tenant module enablement to
  routes/navigation (disabled optional module returns `404`/hidden nav);
  `/admin/platform` is owned by core `platform`. `platform_module_set`
  validates known optional modules (`cms`), rejects core/unknown modules and
  checks dependencies; enabling is an idempotent upsert and disabling
  preserves data.
- **CMS extraction/isolation**: `cms-tenant-rls-v20` adds `tenant_id` to
  tenant-owned CMS tables with tenant composite unique indexes (slug/settings/
  redirects/categories/tags/media), `seedpress_tenant_id()` helper and FORCE
  RLS policies; all CMS SQL carries explicit tenant predicates as well so
  superuser and non-superuser roles both isolate. CMS settings, active theme,
  plugins, analytics CSP and template selection are per-tenant; the public
  HTML cache remains for cookie-less default-tenant GETs and stores a CSP
  sidecar; cross-tenant public/admin pages are denied (tested with superuser
  and non-superuser roles).
- **Shared resources and UI**: `/admin/platform` (`platform.tenants.read`)
  provides tenant switch/create, member add/remove (internal/external/guest,
  roles from `seedweb_roles`), `cms` enable/disable and grant add/revoke
  (`platform.tenants.manage`/`platform.grants.manage`), all CSRF-protected and
  audited under the affected tenant. `GET /shared/cms/page/:id` (signed-in,
  no membership required) resolves only an explicit unexpired grant, checks
  `platform_authz_can` and owner module enablement, renders the published
  page in owner-tenant context, and audits cross-tenant reads under owner
  tenant (`cms.page.shared_read`). System roles: `admin`, `editor`, `viewer`
  (`viewer` has `cms.read`); bootstrap and platform migration create/ensure
  them.
- **Tests**: `tools/platform-test.sd` spins disposable PostgreSQL, migrates,
  creates a non-superuser runtime role and runs `tests/platform_test.sd`
  covering tenants/modules/route+nav gating/permissions/grants/expiry/revoke/
  cookie/inactive-user/RLS/audit. `tools/smoke-test.sd` covers platform UI
  routes, tenant CMS page isolation (even with superuser DB role), module
  disable/enable preserving data, grant UI and shared page allow/revoke;
  backup drill verifies restore with tenant schema/policies.


## 13. DNS module and dns-auth control API (implemented 2026-12-18)

- `dns-auth` (`seed-apps/seed-dns`) exposes loopback-only
  `admin_listen 127.x.x.x <port>` plus `admin_token <16..512 printable>`;
  `/api/v1/zones`, `/api/v1/zones/<origin>/records` (GET/POST RRset
  add/replace/delete), `/api/v1/cache/clear`, `/api/v1/reload` require
  `Authorization: Bearer <token>`; `/metrics` remains unauthenticated on the
  loopback port. Mutations allow A/AAAA/NS/CNAME/PTR/MX/TXT/SRV/CAA/DS,
  protect SOA/generated DNSSEC/ANY and CNAME conflicts, bump SOA serial,
  persist to file/SQLite/LMDB backend, clear packet cache and signal workers
  or send NOTIFY.
- SeedPress `src/modules/dns.sd` (optional module `dns`, depends on
  `platform`/`identity`) migration `dns-zones-metadata` v1 creates
  `seedpress_dns_zones(id, tenant_id, origin UNIQUE, backend_kind, backend_ref,
  serial, dnssec_signed, dnssec_nsec3, status, created_by, created_at,
  updated_at)` and grants DNS role permissions (admin all; editor
  zone/record read + record write; viewer zone/record read). Permissions:
  `dns.zone.read`, `dns.zone.write`, `dns.record.read`, `dns.record.write`,
  `dns.dnssec.manage`, `dns.keys.manage`. No record shadow store; every record
  operation calls the dns-auth control API using `SEEDPRESS_DNS_CONTROL_HOST`
  (loopback only), `SEEDPRESS_DNS_CONTROL_PORT` and
  `SEEDPRESS_DNS_CONTROL_TOKEN`.
- UI/routes: `/app/dns` (tenant list/register existing writable zone),
  `/app/dns/zone?origin=...` (live records, add/replace/delete RRset, clear
  cache, DNSSEC/status metadata), `/shared/dns` + `/shared/dns/:origin` and
  `POST /shared/dns/record` for explicit resource grants. Routes require
  tenant `dns` activation; shared routes require owner tenant `dns` enabled,
  active metadata status, unexpired grant and `platform_authz_can`; sibling
  zones return 404; read/write scope follows the grant role permission.
  Mutations and shared reads are audited under the owner tenant with actor
  tenant recorded (`dns.zone.*`, `dns.record.*`). Disabling `dns` hides
  routes/shared views and preserves metadata.
- Tests: `seed-dns/tests/integration.sd` covers the control API (auth, list,
  add/persist/query) and SeedPress `tools/dns-test.sd` covers real `dns-auth`
  workers=2 + file persistence + full SeedPress DNS module/grants/module
  lifecycle; existing `smoke-test.sd`, `platform-test.sd`, `backup-drill.sd`,
  `smtp-test.sd` remain regression gates.


## 14. Phase 6 quotas, invitations and retention (implemented 2026-12-18)

- Platform migration v3 `platform-quotas-invitations` adds
  `seedpress_tenant_quotas(tenant_id PK, max_members, max_zones,
  max_records_per_zone, requests_per_minute, updated_at)`,
  `seedpress_tenant_rate_limits(tenant_id PK, minute_slot, counter)`,
  `seedpress_tenant_invitations(id, tenant_id, email, role_key, member_kind,
  token_hash UNIQUE, expires_at, created_by, created_at, accepted_at,
  accepted_by, revoked_at)` and `seedpress_platform_limits(key PK, value)`
  seeded with `max_tenants=100`.
- Quota APIs: `platform_quota_get/set`, `platform_global_limit_set`,
  `platform_rate_limit_allow`; runtime enforcement on tenant create, member
  add, invitation create/accept, DNS zone registration and RRset add/replace,
  plus main-loop 429 rate-limit response. `/admin/platform/quota` UI/audit.
- Invitation APIs: `platform_invite_create` (random 64-hex token, hash stored,
  7-day TTL, member quota and active-member checks), `platform_invite_lookup`,
  `platform_invite_accept` (e-mail match, expiry/revocation/replay checks,
  transactional membership activation + accepted mark), `platform_invite_revoke`.
  Routes `/admin/platform/invite`, `/admin/platform/invite/revoke`,
  `/invite/:token` GET/POST; UI shows one-time link, pending list and revoke;
  audit actions `invite.create`, `invite.accept`, `invite.revoke`.
- Retention/backup: `platform_audit_prune` per tenant used by `/admin/audit`;
  `tools/backup-drill.sd` verifies multi-tenant volume (54 pages across two
  tenants, tenant setting, audit rows, DNS metadata) through dump/wipe/restore;
  `seed-dns/tests/integration.sd` covers SQLite + LMDB control API mutation
  persistence; `tools/dns-test.sd` covers DNS quotas/rate limit end-to-end.
- External security audit is recorded as a manual owner approval gate, not
  automated.


### Generic versioned `docs` module (MVP implemented 2026-12-20)

- Optional module `docs` (depends on platform, identity, content, CMS);
  migration `docs-schema` v1 creates `seedpress_docs_pages` with FORCE RLS and
  tenant policy (`version_line` `0.x`/`1.x`, `locale` `en`/`pt-BR`/`es`/`zh-Hans`,
  unique `(tenant_id, version_line, locale, slug)`, title/summary/Markdown body,
  order/source metadata, status `draft`/`published`/`archived`,
  `updated_for_release`, meta fields, timestamps/published_at). Permissions:
  `docs.read`, `docs.manage`, `docs.publish`.
- Public routes `GET /docs`, `/docs/:version`, `/docs/:version/:slug` plus
  `/pt-br/docs...`, `/es/docs...` and `/zh-hans/docs...`; invalid `/docs/:slug`
  values redirect 301 to `/docs/0.x/:slug` (locale prefix preserved), `/docs/`
  redirects via the global `seedpress_redirects` fallback. CMS locale routes
  include `/zh-hans` (`pages`, `blog`, `search`, `contact`, `privacy`,
  `feed.xml`, taxonomies) and theme UI catalogs override base `t_*` strings
  from `templates/i18n/<locale>.tsv`. Publishing a docs group requires
  non-empty `en`, `pt-BR`, `es` and `zh-Hans` rows and publishes all sibling
  locales together. Published pages render with the active
  CMS theme via `cms_public_document_reply` (locale links, canonical/OG,
  JSON-LD, `cms_markdown_html`) and fall back to `en` content when a translation
  is missing. The CMS sitemap includes published docs pages per version/locale.
- Admin `GET /admin/docs` (list/edit), `POST /admin/docs/save` (CSRF, draft or
  preserve status, audit) and `POST /admin/docs/publish` (CSRF, all-locale
  completeness check, group status change, audit). Generic CMS public redirect lookup (`cms_public_redirect_reply`) is
  applied by the server on unmatched GET/HEAD 404s with locale prefix support.
- Gate: `tests/content_test.sd` covers route permission gating, CSRF denial,
  draft-hidden → publish-public, Markdown rendering, legacy redirect and RLS
  isolation. First consumer is the seed-lang.com portal MVP; its gate is
  `../seed-lang.com/tools/portal-test.sd` (legacy import, theme package, docs
  routes, redirects, sitemap/feed and HTTP checks).

## 15. S3-compatible media storage (implemented 2026-12-18)

- `src/modules/media_storage.sd` abstracts media put/get/delete/list-backup:
  default local `MEDIA_DIR` (`data/media`), or S3-compatible AWS SigV4 through
  vendored `src/s3` (`seed-libs/s3`, binary-safe HTTP body slicing fixed
  upstream) when `SEEDPRESS_MEDIA_STORAGE=s3`.
- Environment contract: `SEEDPRESS_S3_ENDPOINT` (host[:port] or http/https
  URL, no path), `SEEDPRESS_S3_REGION` (default `us-east-1`),
  `SEEDPRESS_S3_BUCKET`, `SEEDPRESS_S3_ACCESS_KEY`/`..._SECRET_KEY` or `_FILE`
  single-line files, `SEEDPRESS_S3_PATH_STYLE` (default 1),
  `SEEDPRESS_S3_TLS` (default 1; `0` only allowed for loopback endpoints),
  `SEEDPRESS_S3_CA_FILE` (default `data/s3-ca.pem`, PEM trust anchor for
  HTTPS), `SEEDPRESS_S3_PREFIX` (default `media/`, sanitized). Missing/invalid
  config, bucket or credentials makes upload/serve/delete fail closed
  (`503`); no secrets are stored in PostgreSQL or admin UI.
- Object key is `prefix + stored_name`; uploads keep existing magic-byte/size
  validation and `/media/:name` continues DB/tenant lookup + stored MIME.
  Delete removes the S3 object after the DB row; if DB insert fails after PUT
  the object is deleted best-effort (local cleanup too). Backup/restore:
  `tools/backup.sd` lists/downloads all objects under the prefix into
  `media.tar.gz`; `tools/restore.sd` extracts and re-uploads them in S3 mode.
  Switching modes does not migrate existing local files automatically.
- Gate: `tools/s3-media-test.sd` runs real MinIO (loopback), disposable
  PostgreSQL, SeedPress server in S3 mode, PNG+PDF upload/serve/delete,
  object verification, local-dir non-use, S3 backup/restore; `s3_test.sd`
  and seed-dns unaffected. Optional `tools/s3-endpoint-test.sd` targets a
  dedicated real S3-compatible bucket over HTTPS with exported
  `SEEDPRESS_S3_*`/`SEEDPRESS_S3_CA_FILE`, isolated `run-*` prefix and cleanup
  (PUT/GET/HEAD/Range/List, presigned PUT/GET, multipart init/part/complete/
  abort, wrong credentials). Buckets must exist and stay private; for HTTPS
  public endpoints `SEEDPRESS_S3_CA_FILE` must hold the issuing root PEM.


## 16. Tenancy/isolation fix round (2026-12-18)

- **Analytics per tenant:** `cms_analytics_path_for(tenant_id)` uses the
  historical base path for tenant 1 and `<base>.t<id>` for others; `.refs` and
  `.days` summaries follow. Dashboard/JSON/CSV/compaction read the active
  tenant only; CLI is `analytics-compact [days] [tenant_id]` (default 1).
- **Global user administration gate:** `/admin/users` and `/admin/users` POST
  still require `cms.users` but also `platform_authz_can(..., tenant 1,
  "platform.tenants.manage")`, since they modify global `seedweb_users`,
  roles, sessions, TOTP and reset links. Tenant membership management stays in
  `/admin/platform`.
- **Themes per tenant:** theme packages for tenant 1 remain in
  `SEEDPRESS_THEMES_DIR` (default `themes/`); tenant N uses
  `<base>/tenant-<id>/`. Activation remains the tenant-scoped `theme_slug`.
- **Shared CMS media:** `/shared/cms/page/:id` rewrites `<img src="/media/...">`
  in the rendered granted page to `data:<mime>;base64,...` (max 50 images,
  8 MiB total), so media does not resolve under the caller's own tenant. The
  page still renders in owner context and is audited.
- **DNS control API guards:** offline-signed zones (RRSIG/NSEC/NSEC3/
  NSEC3PARAM/DNSKEY present without `online_key`) refuse mutations with `409`
  to avoid stale DNSSEC; apex NS deletes are refused like SOA; SOA serial uses
  32-bit RFC 1982 wrap.
- **Dependency store limit:** the per-dependency `.sd` byte cap in
  `seed-libs/store` (and the seed-lang tool copy) is 8 MiB instead of 256 KiB,
  so large vendored packages (`http`) can be verified; `seed.lock` is
  regenerated by `seed pkg resolve`, not hand-edited.


## 17. Generic library and LMS modules (implemented MVP, 2026-12-20)

Status: F0 content foundation (including multipart uploads) + generic
`library` and `lms` MVP implemented; F4 portal public MVP slice implemented in
`../seed-lang.com/` (Seed theme, legacy content import, current-line docs);
F3 content pipeline and full F4 (KB/search/library/LMS UI) remain pending. Full plan/limitations:
`docs/LIBRARY-LMS-PLAN.md`; reviewer prompt/SLA:
`docs/REVIEWER-AGENT-PROMPT.md`. First consumers: `seed-lang.com`
(`../seed-lang.com/docs/PRD.md`) and `seed-course`.

- **Modules/dependencies:** core `content` (depends on `platform`, always
  active) owns `seedpress_content_assets`, `seedpress_content_reviews`,
  `seedpress_content_uploads`, `seedpress_content_upload_parts` (FORCE RLS,
  explicit tenant predicates), permission `content.upload`, route
  `GET /content-asset/:key` (presigned S3 redirect with visibility check) and
  multipart control routes `POST /admin/content/uploads/init|part-url|part-complete|complete|abort`,
  `GET /admin/content/uploads/:key`. Optional
  tenant modules `library` and `lms` depend on `platform`, `identity`,
  `content`; platform allowlist/dependency checks and `/admin/platform/module`
  include both; bootstrap grants their permissions.
- **S3-only content assets:** `seedpress_content_assets` stores `asset_key`,
  `s3_key`, MIME, bytes, SHA-256, kind, language, visibility, alt, license and
  creator; `content_asset_store` requires `SEEDPRESS_MEDIA_STORAGE=s3` and
  valid S3 config (fail closed), validates metadata/hex data, writes via
  `s3_put`, inserts metadata, cleans up on failure; presigned GET redirect uses
  SigV4 query signing (short TTL). Admin uploads support bounded hex forms,
  direct-to-S3 presigned PUT + completion and multipart sessions (migration
  `content-upload-sessions` v2; 8 MiB part size; presigned UploadPart URLs;
  contiguous part ETag validation; `CompleteMultipartUpload`; abort; status
  JSON for resume). Attach routes `/admin/library/asset/attach` and
  `/admin/lms/asset/attach` link a completed asset. Server-side
  checksum re-verification of very large objects, S3 lifecycle policy and
  media transcoding remain follow-ups; the vendored S3 copy exposes multipart
  control helpers from upstream seed-libs `af04d1e`.
- **Editorial review gate:** `seedpress_content_reviews` stores content
  type/id, locale, content hash, prompt/model, gates JSON, verdict, findings,
  needs_human, summary, duration, reviewed_at/by. `content_review_approved`
  requires latest verdict `approve`, `needs_human_review=0` and matching
  content hash. Library item hash covers metadata, locale fields, chapters and
  attached asset metadata; LMS course/lesson hashes cover metadata, locale
  text/exercises and attached quiz questions/options. Admin review endpoints
  record verdicts; `tools/content-review.sd` provides the list/packet/record
  contract (rejects stale content_hash, stores verdict JSON/prompt/model) for
  an external LLM agent runner (prompt/SLA in `docs/REVIEWER-AGENT-PROMPT.md`).
- **`library`:** tables `seedpress_library_items`, `_item_locales`, `_chapters`,
  `_item_assets`, `_downloads` (FORCE RLS); permissions
  `library.read/manage/publish`; public `/library`, `/library/:slug`,
  `/library/:slug/read`, `/library/:slug/chapter/:chapter`,
  `/library/:slug/download/:asset`; admin `/admin/library`,
  `/admin/library/item|chapter|asset|asset/presign|asset/complete|asset/attach|review|publish`; locales
  en/pt-BR/es/zh-Hans (fallback en), version lines `0.x`/`1.x`. Seed
  Book/SeedPress Book are ordinary book items. No separate editions table yet.
- **`lms`:** tables `seedpress_lms_courses`, `_course_locales`, `_sections`,
  `_lessons` (`body_markdown NOT NULL`), `_lesson_locales`, `_lesson_assets`,
  `_quizzes`, `_questions`, `_options`, `_enrollments`, `_progress`,
  `_attempts`, `_certificates` (FORCE RLS); permissions
  `lms.read/learn/author/admin`; public/learner `/learn`, `/learn/:course`,
  `/learn/:course/:lesson`, POST enroll/complete/quiz submit,
  `/learn/dashboard`, `/certificates/:code`; admin `/admin/lms`,
  `/admin/lms/course|section|lesson|quiz|question|asset|asset/presign|asset/complete|asset/attach|review|publish|certificate/revoke`.
  Lessons require non-empty Markdown text before publish; quizzes are
  single-choice with recorded attempts/passing score; completion requires all
  published lessons complete and all published quizzes passed; certificates
  are free, idempotent per enrollment, public code + immutable snapshots,
  revocable, with a minimal single-page PDF stored in S3. No cohorts, classes,
  payments or playground.
- **Gates:** `tools/content-test.sd` + `tests/content_test.sd` (disposable
  PostgreSQL with non-superuser role, fake loopback S3, FORCE RLS tenant
  isolation, review gate reject/approve, library/LMS public/admin flows, S3
  asset/presigned GET+PUT/complete, multipart init/part-url/part-complete/
  complete/status/abort/attach, certificate PDF verify/revoke,
  `tools/content-review.sd` list/packet/record, and real SeedPress HTTP server
  checks for public routes/content-asset redirect/certificate/disabled-module
  404); optional `tools/s3-endpoint-test.sd` validates the S3 client/presigned/
  multipart flow against a dedicated real HTTPS bucket (VersityGW 1.11.0
  passed). `tools/platform-test.sd` and `tools/smoke-test.sd` remain green.
  No `.sh`/`.py` tools.
