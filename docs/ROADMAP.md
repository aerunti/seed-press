# SeedPress — Roadmap

Status snapshot: 2026-12-22. Original/default content and UI are English
(`default_locale=en`, pt-BR original seeded translations and es catalog
available; unprefixed routes auto-detect from `Accept-Language` or
`seedpress_lang` cookie, and `/admin` uses the same locale as the public site). Implementation progress: public HTML cache +
pruning, PostgreSQL connection pooling (3822 req/s cached, 1333 req/s dynamic
search p95 13 ms) and shared-memory template/i18n caching with generation
invalidation; the 0.2 P0 feature set (content lifecycle, media,
taxonomies/search/menu, contact form + admin moderation inbox,
users/RBAC/reset-link + SMTP forgot-password tested end-to-end with local TLS
SMTP, SEO, theme, backup/restore/export, JSON/WXR/Markdown import, smoke
tests), i18n (public UI/content, pt-BR/en, locale routing) and internal
analytics/audit are implemented and verified by
`tools/smoke-test.sd`, `tools/smtp-test.sd`, `tools/backup-drill.sd` and
`tools/load-test.sd`; analytics filters/export/retention/compaction/UTM+
referrer, external snippet, moderated comments, 2FA TOTP/recovery/admin reset,
audit retention, local theme package activation/upload, admin UI
pt-BR/en/es catalog, in-process local plugin API, RSS feed, privacy/cookie
helpers, PR-based theme marketplace and outbound event webhooks verified.
Platform foundation implemented 2026-12-18: mandatory platform module,
tenant id from day one, per-tenant optional modules (`cms` extracted/gated),
tenant-scoped CMS data/settings/themes/plugins/analytics, scoped resource
grants, `platform_authz_can`, `/admin/platform`, shared page access and
platform isolation matrix (`tools/platform-test.sd`, expanded smoke,
backup/smtp/load gates). Phase 6 hardening implemented 2026-12-18:
per-tenant quotas/rate limits, full invitation flow, per-tenant audit
retention, multi-tenant volume backup drill and SQLite/LMDB control API
coverage (`tools/platform-test.sd`, `tools/dns-test.sd`, smoke/backup gates).
External security audit remains a manual owner/user gate; business modules
beyond CMS/DNS, additional locales and production validation remain future
work.

Product requirements: `docs/PRD.md`. Technical
contracts: `docs/SPECS.md`. Security state: `docs/SECURITY.md`.

Assumptions: self-hosted institutional/blog CMS, single server, PostgreSQL,
Seed/SeedWeb, loopback HTTP behind TLS proxy; niche positioning (secure,
simple, auditable) rather than WordPress feature/plugin parity. Priorities:
P0 = blockers to be a credible CMS option; P1 = frequent adoption features;
P2 = later/only with validated demand.

## Shipped — MVP 0.1.0 (verified 2026-12-16)

- [x] SeedWeb-generated project with Seed/SeedWeb vendored snapshot,
  PostgreSQL migrations and ledger.
- [x] Institutional site template with seeded briefing content (pages
  Sobre/About, Serviços/Services, Contato/Contact + welcome post; default
  seeded content is in Portuguese) and theme settings in DB.
- [x] Pages and blog stored in PostgreSQL (`seedpress_pages`,
  `seedpress_posts`, `seedpress_settings`).
- [x] Dependency-free WYSIWYG editor (`templates/admin_editor.js`) saving
  Markdown; safe server-side Markdown renderer (escape + URL allowlist).
- [x] Local auth (Argon2id, revocable sessions, CSRF, login rate limit),
  RBAC roles `admin` (`cms.read/write/settings`) and `editor`
  (`cms.read/write`, denied settings), optional OIDC from SeedWeb starter.
- [x] Polished shared layout for public pages, login and admin; `/admin`
  redirects guests to `/login`.
- [x] Bootstrapped admin/editor helper with password length 12..1024 bytes from
  stdin.
- [x] Internal security review fixes: CSP/frame/referrer headers, Markdown XSS
  protections, CSRF/RBAC tests, generic login errors, admin redirect.
- [x] Documentation: `README.md`, `AGENTS.md`, `seedpress.md` (AI skill),
  `docs/ADMIN.md`, `docs/SECURITY.md`, `docs/CODEMAP.md`,
  `docs/LOAD_TEST.md`, `docs/PRD.md`, `docs/SPECS.md`, `docs/ROADMAP.md`.
- [x] Reproducible `tools/smoke-test.sd` (22-case-like functional security
  flow with disposable PostgreSQL) and `tools/load-test.sd` baseline:
  **801.7 req/s**, p50/p95/p99 38/50/59 ms, 0 errors, peak RSS 67 MiB on the
  lab host (32 clients/workers, DB-backed `/`); wrk c20 cross-check 789 req/s.
- [x] GitHub repository `aerunti/seed-press` and showcase entry on
  `seed-lang.com` (EN/PT).

## Now / next — 0.2 "Credible CMS" (P0 blockers)

Exit criteria: a non-developer can install, create admin, publish page/post
with media, organize/search, preview/schedule, manage users, configure
SEO/theme, back up and export without editing code; smoke + load tests green;
security review updated; docs/PRD/SPECS in sync.

### Content lifecycle
- [x] Delete/trash + restore for pages/posts (soft delete `deleted_at`);
  published-only public queries exclude trashed/unpublished.
- [x] Draft preview route with authenticated `cms.write` access (`noindex`,
  `no-store`); signed-token public preview deferred.
- [x] Revision snapshots on save + admin revision list/restore (bounded
  retention list; automatic pruning still a future task).
- [x] Scheduled publishing (`publish_at`) and display of status in admin.
- [x] Author/timestamps tracking and slug edit with automatic 301 redirect.

### Media library (P0; reusable core in seed-libs where generic)
- [x] Media migration/table + local `MEDIA_DIR` storage (or S3-compatible
  `SEEDPRESS_S3_*` object storage) with random stored names, magic-byte MIME/size validation and no executables/SVG by default.
- [x] Admin upload/list/delete, alt text, featured image selection.
- [x] Public `/media/:name` serving with safe Content-Type, `nosniff`, no
  traversal/directory listing, CSP `img-src` update.
- [x] Editor image insertion via Markdown `![alt](/media/name)` and renderer
  support with validated URL/attributes.
- [ ] Promote generic media/storage helpers to `seed-libs` + consumer example,
  then vendor into SeedWeb/SeedPress (remove app-only generic code).

### Organization and discovery
- [x] Categories/tags schema + admin CRUD + post assignment; public archives
  `/category/:slug`, `/tag/:slug`.
- [x] Search `/search?q=` (bounded, parameterized) over title/excerpt/body.
- [x] Full-text search (2026-12-22): generated `tsvector` columns + GIN
  indexes on pages/posts and their translations (migration
  `cms-search-index-v22`), ranked prefix queries for the public `/search`
  (published only) and a separate authenticated `/admin/search`
  (`cms.read`) that covers every content status.
- [x] Menu management in admin (coupled to layout nav); configurable
  permalinks (site URL/canonical; arbitrary permalink patterns deferred).

### Admin usability and users/RBAC
- [x] Users/roles admin UI: list/create, deactivate, role assignment, revoke
  sessions; new permission `cms.users` (admin only). E-mail invites deferred.
- [x] SMTP configuration (env secrets, not committed; implicit TLS via vendored
  `smtp`/`tls`/`x509`) + password reset with one-time hashed token TTL ≤ 30 min,
  generic `/forgot-password` responses; admin copyable link remains as fallback.
  End-to-end verified against a local implicit-TLS SMTP test server with
  self-signed CA (`tools/smtp-test.sd`).
- [x] Admin dashboard counts; friendlier validation/error states.
- [ ] Recent activity feed and richer editor (tables/simple blocks).

### SEO and publishing
- [x] Per-content meta title/description, canonical, Open Graph/Twitter,
  favicon/social image settings.
- [x] `/sitemap.xml`, `/robots.txt`, JSON-LD (WebPage/Article), safe
  permalink/slug 301 redirects.

### Operations, theme and security
- [x] Backup/restore script + drill (PostgreSQL dump + media archive,
  checksums), `/admin/export` JSON content export; docs updated.
- [x] Content import (SeedPress JSON export + WordPress WXR + single Markdown
  with optional front matter) with validation, HTML→Markdown conversion,
  dry-run report and explicit confirmation (`/admin/import`).
- [x] Theme/brand settings extended: logo, favicon, social image, typography
  (system/serif/mono) and template override guide in README/CODEMAP.
- [x] Public anonymous HTML cache (file-backed, generation-invalidated and
  pruned on admin mutations; bypassed for cookies/query/admin/search/media) and
  raised HTTP body limit (1 MiB) documented; `SEEDPRESS_CACHE_DIR` override.
- [x] PostgreSQL connection pool in the accept loop: up to 32 idle connections
  reused across request tasks with liveness probe/reconnect and clean shutdown;
  dynamic DB-backed search 497→1338 req/s, p95 37→13 ms (see
  `docs/LOAD_TEST.md`).
- [x] Shared-memory template/i18n catalog cache across request tasks
  (`src/sync` shared page, fixed slots, generation invalidation on admin
  mutation, overflow fallback to disk, dir overrides); smoke regression proves
  cached read and invalidation. Dynamic throughput stayed ~1333 req/s (p95
  13 ms) because DB/route work dominates; see `docs/LOAD_TEST.md`.
- [ ] External security audit commission/fix high/critical findings; release
  policy approval; production-like validation (proxy/TLS/backup/restore).
- [x] Extended `tools/smoke-test.sd` for every new P0 flow
  (authz/CSRF/media/upload rejection/slug redirect/preview/revisions/
  schedule/taxonomies/users/reset/analytics/export).

## 0.3 "Ready to operate" (P1)

Exit criteria: import path from WordPress/Markdown, measurable performance
improvement, internal analytics shipped through seed-libs, operational
tooling/documentation validated; external audit complete before stable tag.

### Reusable seed-libs workstream (do before app wiring)
- [x] Extended `seed-libs/analytics` with `analytics_append_event` (stateless
  concurrent worker append), added independent test coverage and vendored the
  package into SeedPress (`VENDORED`, `seed.lock`).
- [x] Retention/compaction rollup (`analytics_rollup`), day-error readers,
  JSON/CSV export, dashboard retention setting and CLI/wrapper compaction
  (`build/seedpress analytics-compact`). Local `seed-libs` commits `bf78aff`/follow-up
  include tests; push to `seed-libs` remote awaits user approval.
- [ ] Add the analytics package to the separate SeedWeb vendor list (outside
  this repository).
- [x] Consolidate safe Markdown renderer in `seed-libs/markdown` (escape +
  URL allowlist parity + tests); replace `cms_markdown_html` duplication in
  SeedPress (done 2026-12-21: vendored `markdown`, local renderer removed).
- [ ] Generic cache/pooling helpers and backup/export primitives evaluated in
  `seed-libs` first; only app-specific glue stays in SeedPress.

### Analytics (internal first)
- [x] Server-side event recording for public page/post views (no third-party
  cookies), excluding admin/login/health/assets/bots; anonymous daily visitor
  hash, no raw IP/UA storage.
- [x] Admin `/admin/analytics` dashboard: total/today views, visitors, errors,
  top paths and per-day counts.
- [x] 7d/30d/all dashboard filters, range metrics/day rows, JSON/CSV export,
  `analytics_retention_days` setting (1..365), dashboard compaction and
  `build/seedpress analytics-compact` / `analytics-compact` CLI preserving `.days`
  summaries; smoke covers filters/export/retention/compaction.
- [x] Referrer host and UTM source/medium/campaign capture to
  `<analytics.log>.refs`; dashboard top sources/referrers/campaigns for
  7d/30d/all and JSON export; compaction trims `.refs`. UTM medium is stored
  in `.refs` but not shown as a separate dashboard table yet.
- [x] Optional external snippet setting for **Plausible/Umami** (disabled by
  default, validated ID/domain, layout script only when enabled, CSP allows
  only the selected provider origin; consent/LGPD documented).
- [x] GA4 snippet option: provider `ga4` with validated `G-...` ID, fixed
  googletagmanager `gtag/js` script + local `/ga4-init.js` (no inline script),
  CSP allows only googletagmanager/google-analytics origins when enabled;
  smoke verifies snippet, init JS and CSP.
- [x] Load gate measured after analytics: 725.8 req/s, p95 56 ms vs baseline
  801.7 req/s/p95 50 ms (delta documented in `docs/LOAD_TEST.md`; error gate ok).
- [x] Optional GeoIP locations: new `seed-libs/geoip` MaxMind DB reader
  (country/region/city/postal, locale-aware city names, IPv4/IPv6,
  synthetic-fixture tests), vendored into SeedPress; `.refs` gains
  country/region/city (en + pt-BR) and the dashboard/JSON export list top
  locations when `SEEDPRESS_GEOIP_DB` is set (no address stored).
- [x] Server-side SVG world map on `/admin/analytics` (`map.svg`, no JS or
  external tiles): Natural Earth public-domain asset generated by
  `tools/world-map-svg.sd`, country fills and city dots (tenths-of-a-degree
  coordinates) from the `.refs` fields per range.

### Operations and interop
- [x] JSON API v1 (2026-12-22): bearer tokens stored as digests with
  scopes/expiry/revocation (`seedpress_api_tokens`, `tools/api-token.sd`),
  CRUD for pages and posts under `/api/v1`, tenant from the token, cache
  invalidation on writes, 120 requests/minute per token
  (`seedpress_api_rate_limits`).
- [x] WordPress WXR importer (posts/pages/categories/tags/dates/slugs →
  Markdown, dry-run report, explicit confirmation; no network media fetch) +
  SeedPress JSON export import (`/admin/import`).
- [x] Markdown front-matter import (`/admin/import` format Markdown post/page;
  `title`, `slug`, `type`, `status`, `excerpt`, `meta_*`, `date`,
  `categories`, `tags`; heading title fallback when no front matter).
- [x] Contact form with antispam (double-submit CSRF, honeypot, signed minimum
  fill time, email/length validation, per-IP hash rate limit 5/hour, no raw IP),
  PostgreSQL storage (migration `cms-contact-v4`) and admin moderation inbox
  `/admin/messages` (`cms.write`: mark read/unread/delete); localized
  `/contact`, `/en/contact`, `/pt-br/contact`; smoke covers happy path,
  honeypot, time trap, invalid email, rate limit, CSRF, moderation.
- [x] Optional moderated comments (native): setting `comments_enabled` (default
  off), public comment form on post pages with CSRF/honeypot/time trap/rate
  limit/validation, pending storage in `seedpress_comments` (migration
  `cms-comments-v11`), admin moderation inbox `/admin/comments`
  (`cms.write`: approve/pending/delete, audited), approved comments escaped
  publicly; smoke covers the flow. Optional comment notification e-mail uses
  the configured SMTP (`comment_notify_email`, `tools/smtp-test.sd`); optional
  contact notification uses `contact_notify_email` (migration
  `cms-contact-notify-v14`, `tools/smtp-test.sd`).
- [x] External comment moderation API (generic webhook): settings
  `comment_moderation_url`/`comment_moderation_secret` (migration
  `cms-comment-moderation-v15`), POST JSON `comment.moderate` with optional
  HMAC-SHA256 signature, response `action=approve|spam|pending` controls stored
  status (spam hidden; errors fail open to pending); smoke verifies spam
  handling. Vendor-specific Akismet/Disqus clients are not bundled — use a
  small adapter endpoint if needed.
- [x] Content i18n: pt-BR/en public UI catalogs, locale-prefixed routes
  (`/en`, `/pt-br`), page/post translation tables + admin locale editing,
  localized lists/search/sitemap and language switcher.
- [x] One UI locale for site and admin (`cms-unified-locale-v21`): the
  request locale (path prefix → `seedpress_lang` cookie → `Accept-Language` →
  `default_locale`) is stored in the `seedpress.locale` Postgres session
  setting, so `/admin` renders the same language as the public site; the
  `admin_locale` setting and settings selector are removed and locale-prefixed
  pages set the `seedpress_lang` cookie. Smoke covers admin en/es/zh-Hans via
  `Accept-Language`.
- [x] Full admin UI template catalog translation via TSV (`admin_locale`
  setting migration `cms-admin-locale-v10`, pt-BR/en; 222 `t_admin_ui_*` keys
  across all `admin_*.html` templates, translated status/range labels and
  editor alert messages via data attributes; settings select; smoke switches
  to English and verifies dashboard/settings/analytics/security/messages/
  import/themes/audit/page form).
- [x] Admin handler validation/error messages moved to catalog (`admin_err_*`
  keys pt-BR/en, `cms_admin_t`, inserted in admin handlers) with smoke checking
  an English validation error. Remaining non-accented/static handler messages
  (if any) stay in code; see docs/SPECS.
- [x] English is the default original language: migrations v16 convert seeded
  content/settings to English (`cms-english-default-v16`, redirects old
  pt-BR slugs, seeds pt-BR translations), default `en` public/admin catalogs,
  `Accept-Language`/cookie auto-selection on unprefixed routes (cache key
  includes language variant), `/pt-br` and `/es` explicit choices.
- [x] Third locale `es`: `i18n/es.tsv` full catalog (public UI + admin UI
  keys + admin_err_* validation errors), `/es` routes (home/blog/post/
  comments/page/search/category/tag/contact), language switcher,
  `default_locale`/`supported_locales` accept `es`, admin
  content translation ES tab; smoke verifies Spanish public UI/content and
  Spanish admin dashboard/settings/validation errors.
- [ ] Additional locales beyond pt-BR/en/es.
- [x] Admin audit log storage + `/admin/audit` UI (last 100 actions).
- [x] Audit retention setting `audit_retention_days` (default 90, 1..3650) and
  manual prune in `/admin/audit` (`cms.users` + CSRF, audited).
- [x] Optional TOTP 2FA for CMS users (`/admin/security`): RFC 6238 6-digit/
  30 s/±1-step, secret enrollment/confirm/disable; login challenge stored
  hashed (5 min, max 5 attempts) with session only after code verification.
- [x] 2FA recovery codes (8 hashed single-use `XXXXX-XXXXX` codes shown once
  at confirm/regenerate; login accepts TOTP or recovery code) and admin reset
  of another user's 2FA in `/admin/users` (`cms.users` + CSRF, audited;
  self-service disable/regenerate requires current TOTP code).
- [x] RSS/feed, privacy/cookie/LGPD helpers, basic analytics export:
  `/feed.xml` (plus `/en|/pt-br|/es/feed.xml`, RSS 2.0 with escaped
  translated titles/excerpts for the 20 latest published posts, RFC-822 dates,
  self link and layout autodiscovery link); `/privacy` localized Markdown
  privacy/LGPD page (`privacy_text` setting or localized default catalog
  copy, canonical/meta); optional cookie notice banner
  (`cookie_notice_enabled`, `cookie_notice_text`, local `/cookie-notice.js`
  storing `seedpress_cookie_ok=1` client-side; hidden in admin/login); admin
  settings fields/validation; analytics JSON/CSV export was already
  implemented. Smoke verifies default/pt-BR/es feeds, layout links,
  default/custom privacy pages, cookie banner/script and admin fields.
- [x] Local theme package format + activation API: `themes/<slug>/theme.toml`
  manifest + optional `templates/` overrides, `/admin/themes` activate
  (`cms.settings` + CSRF, audited, cache bump), `SEEDPRESS_THEMES_DIR` override,
  template/assets override in `cms_read_template`; smoke verifies activation/
  override/rollback. Default manifest in `themes/default/theme.toml`.
- [x] Outbound runtime event hook API: settings `hook_url`/`hook_secret`/
  `hook_events` (`contact.received`, `comment.pending`, `comment.approved`),
  JSON POST with HMAC-SHA256 signature header, 3 s timeout, failures logged
  without blocking; smoke verifies local webhook receiver contact/comment
  events and signature. External integrations can subscribe via HTTP(S).
- [x] Theme upload/validation UI: `/admin/themes` accepts uncompressed ZIP
  theme packages (hex form data, max 256 KB, ≤16 entries, `theme.toml` +
  allowlisted `templates/` names only; rejects traversal/backslash/duplicates/
  NUL/compressed entries and existing slugs before writing); audit
  `theme.upload`; smoke verifies upload/activate/override and rejections.
- [x] In-process local plugin API: plugins are Seed modules compiled into the
  binary (`src/modules/plugins.sd`; no dynamic loading/extraction) enabled via
  validated `plugins_enabled` allowlist setting in `/admin/settings`; hook
  chains for content filter (page/post/translation Markdown before save),
  public HTML filter (before send/cache) and internal event detail (audit);
  sample plugin (`sample`) registered in all three hooks. Smoke verifies
  settings validation, content rewrite, HTML injection, audit event hook,
  toggle-off and cache invalidation.
- [x] Public theme registry/marketplace (PR-based): repository
  `aerunti/seedpress-themes` with `registry.json`, `themes/<slug>.zip.hex`
  stored-ZIP packages, `tools/package_theme.sd`, `tools/validate.sd` and PR
  template; submissions arrive by pull request. SeedPress setting
  `theme_registry_url` (default raw registry URL, HTTPS or loopback HTTP only)
  and `/admin/themes?marketplace=1` list validated entries; `install_remote`
  downloads the same-host package (≤524,288 hex chars = 256 KB zip), reuses
  the stored-ZIP allowlist validation, writes `themes/<slug>/` and audits
  `theme.install_remote`. Smoke runs a local registry server and verifies
  listing, invalid non-loopback HTTP rejection, install/audit/activation and
  local rendering.
- [x] Operational docs: systemd unit example, Caddy/nginx TLS proxy examples,
  health/metrics/logs guidance, backup retention policy and restore drill
  procedures in `docs/DEPLOYMENT.md` (`tools/backup-drill.sd` verified).
- [ ] Production-scale validation on target hardware/proxy/TLS/backup/upgrade
  (remains an approval gate).

### Performance targets (reference host, documented in `docs/LOAD_TEST.md`)
- [x] Achieve ≥2× baseline (≥1.6k req/s DB-backed home) with public HTML
  cache: **4147.2 req/s**, p95 11 ms, peak RSS 18 MiB (`docs/LOAD_TEST.md`).
- [ ] Publish cache/edge/proxy architecture path for 5–10k req/s single-server
  deployments with measured evidence; update PRD/SPECS if targets change.

## Platform modules / tenancy / scoped RBAC (implemented 2026-12-18)

Plan and contract: `docs/PLATFORM-MODULES-MULTITENANT-PLAN.md`.

- [x] Phase 1 — tenant/authz foundation: `seedpress_tenants` (default tenant
  `1`), `seedpress_tenant_members`, `seedpress_tenant_modules`,
  `seedpress_resource_grants`, tenant-aware audit columns/migrations,
  `platform_user_permissions`, `platform_authz_can`, tenant cookie resolution
  fail-closed and `tests/platform_test.sd` + `tools/platform-test.sd`
  (disposable PostgreSQL, non-superuser role).
- [x] Phase 2 — optional module activation: core `identity`/`operations`/
  `platform` always active, optional `cms` with dependency/unknown-module
  validation, idempotent enable/disable preserving data and route/navigation
  gating (`platform_registry_request_resolve`,
  `platform_navigation_authorized`).
- [x] Phase 3 — CMS as optional tenant-scoped module: `cms-tenant-rls-v20`
  tenant columns/composite unique indexes/settings PK, explicit tenant
  predicates plus FORCE RLS defense-in-depth, tenant-aware settings/themes/
  plugins/analytics CSP/template cache, disabled module hides routes while
  preserving data; smoke/backup/smtp/load gates green.
- [x] Phase 4 — multi-tenant workspace and scoped RBAC UI: `/admin/platform`
  tenant create/switch, memberships (internal/external/guest), module toggle,
  resource grant/revoke, tenant-aware audit, `/shared/cms/page/:id` granted
  access with `platform_authz_can`, `admin`/`editor`/`viewer` roles; smoke
  verifies tenant page isolation even with superuser DB role and grant
  allow/revoke.
- [x] Phase 5 — DNS module/control API against `dns-auth`: loopback bearer
  JSON API (zones/records/RRset CRUD with SOA serial persist+reload, cache
  clear, reload), optional `dns` module with `seedpress_dns_zones` metadata,
  `/app/dns`, scoped `/shared/dns` grants, permissions and audit; verified by
  `seed-dns` integration and SeedPress `tools/dns-test.sd` against real
  `dns-auth` workers=2, file persistence, external read/write grants and
  module disable preserving data.
- [x] Phase 6 — per-tenant quotas/rate limits (members, zones, records,
  requests/min), full invitation flow with hashed single-use tokens and audit,
  per-tenant audit retention, multi-tenant volume backup/restore drill,
  SQLite/LMDB DNS control backend coverage.
- [ ] External security audit — **manual owner/user gate** before stable
  release (authorization/IDOR, cross-tenant caches/sessions, external portal
  permissions); cannot be closed by automated tests alone.

### Tenancy/isolation fix round (2026-12-18)

- [x] Per-tenant analytics files/retention/CLI, tenant-scoped theme package
  directories, global `/admin/users` gated by tenant-1 platform authority,
  shared-page media inlining, DNS control API signed-zone/apex-NS guards with
  negative tests, complete S3 backup pagination and an 8 MiB dependency-store
  cap so `seed pkg verify`/`tools/build.sd` pass with a generated `seed.lock`.
- [ ] Remaining follow-ups: per-request settings caching (theme/CSP/plugins),
  non-blocking DNS control reads, test port allocation races, splitting
  `platform.sd` HTTP UI from data/authz, external security audit (owner gate).

## Generic content modules: `library` + `lms` (MVP implemented 2026-12-20; before `seed-lang.com` portal)

Plan/PRD and acceptance: `docs/LIBRARY-LMS-PLAN.md`; reviewer prompt/SLA:
`docs/REVIEWER-AGENT-PROMPT.md`; first portal consumer:
`../seed-lang.com/docs/PRD.md`. Confirmed scope: S3-only media for library/LMS,
text-first lessons (video derived), locales `en`/`pt-BR`/`es`/`zh-Hans`,
version lines max `0.x`/`1.x`, free certificates, no cohorts, no playground.

- [x] **F0 — Content foundation (MVP):** core `content` module; shared S3
  content-asset service (presigned GET redirect, public/authenticated/private
  visibility, checksum, fake-S3 harness), version-line/locale helpers,
  `seedpress_content_reviews` + admin review records, fail-closed without S3.
  Follow-ups: server-side checksum re-verification of very large objects,
  S3 lifecycle/cleanup job for expired sessions, external LLM API runner
  (content-review list/packet/record helper implemented), bucket CORS for
  browser upload, server-side re-verification/lifecycle cleanup; presigned
  GET/PUT/multipart validated against fake S3 and a live VersityGW 1.11.0
  endpoint via `tools/s3-endpoint-test.sd` (MinIO/AWS sign-off optional).
- [x] **F1 — Generic `library` module (MVP):** migrations, catalog/reader/
  chapters/download, S3 assets, 4 locales, version lines, review/publish gate,
  RBAC/tenant/audit, downloads metric, fake-S3 + RLS tests. Follow-ups:
  editions table, seed/import/export, large direct uploads, Seed Book/
  SeedPress Book content fixtures after portal pipeline.
- [x] **F2 — Generic `lms` module (MVP):** courses/sections/text-first lessons
  (`body_markdown` required), optional S3 media, single-choice quizzes,
  enrollment/progress, free certificates with public verification/code and
  minimal PDF in S3 + revoke, admin UI, review gate, fake-S3 + RLS tests.
  Follow-ups: LLM reviewer runner, learning paths, optional library links,
  richer quiz/media types, `seed-course` import pipeline.
- [ ] **F3 — Content pipeline:** `seed-course` text-first import (Markdown,
  examples, exercises, anchors, `toolchain.lock`), clip/video-derived assets
  later, Seed Book/SeedPress Book content publication.
- [ ] **Remaining gates after MVP:** MinIO/AWS sign-off + browser CORS + server-side checksum/lifecycle/cleanup for large uploads (fake S3 + live VersityGW presigned/multipart + RLS/flow gates green),
  RBAC/CSRF/tenant isolation, module enable/disable preserving data and issued
  certificates, review gate audit, docs/README/AGENTS/seedpress.md updated.
- [x] **Portal public MVP slice (2026-12-20):** generic versioned `docs`
  module (`docs-schema`, public/admin routes, RLS, tests) and the
  `../seed-lang.com/` Seed theme + idempotent legacy importer + HTTP gate
  (`tools/portal-test.sd`) covering home/static pages/blog/privacy, en/pt-BR,
  `0.x` docs, legacy 301 redirects and sitemap/feed.
- [ ] **After these modules:** finish the `seed-lang.com` portal (KB, global
  search, library/LMS UI, full version selector, complete locales) in
  `../seed-lang.com/`.

## 0.5 "Platform" (P2 — only with validated demand)

- [ ] Page builder visual / block editor advanced.
- [ ] E-commerce, subscriptions/billing, advanced newsletter (use the
  platform module/tenant/grants contract).
- [ ] Full multilingual workflow, advanced content analytics, A/B testing.
- [ ] External security audit cadence and stable release/support policy.

## Cross-cutting gates (do not skip)

- **Reuse policy:** generic capability → `seed-libs` with independent
  consumer/tests → SeedWeb vendor flow → SeedPress. No new duplication in
  `cms.sd`.
- **Security:** every new route has RBAC/CSRF/validation/negative tests; XSS
  escape/allowlist, upload/path safeguards, secrets never in repo/argv/logs;
  security headers kept; `docs/SECURITY.md` updated. External security audit
  and production validation are mandatory before stable releases.
- **Migrations:** forward-only versions; never edit applied SQL; test
  upgrade/rollback/backup restore with disposable PostgreSQL.
- **Docs:** update `README.md`, `AGENTS.md`, `seedpress.md`, `docs/CODEMAP.md`,
  `docs/ADMIN.md`, `docs/SECURITY.md`, `docs/LOAD_TEST.md` and this roadmap in
  the same change.
- **No tags/releases** without explicit owner approval and audit gates.

## Open decisions / blockers

- License/contribution/release policy approval (owner).
- Media storage: local disk default + S3-compatible object storage
  (`SEEDPRESS_MEDIA_STORAGE=s3`, SigV4 client, MinIO integration gate)
  implemented; existing local objects are not auto-migrated on switch.
- Comments scope and i18n depth (validate with target users before building).
- Theme/extension package format and hook API surface.
- CI policy for SeedPress and security-audit cadence.
- Production-scale validation on target hardware/proxy/TLS/backup/upgrade.
