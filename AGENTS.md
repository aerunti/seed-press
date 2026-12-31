# AGENTS.md

Read this file before working on SeedPress.

## Skill and sources of truth

- `seedpress.md` is this project's LLM skill (architecture, routes/RBAC, data,
  WYSIWYG/Markdown, build/tests and security invariants). Read it before
  implementing or reviewing code.
- `docs/PRD.md` defines vision, audience, P0/P1/P2 priorities, analytics and
  the reuse policy.
- `docs/SPECS.md` describes the target technical contracts (data, routes,
  media, SEO, analytics, security).
- `docs/ROADMAP.md` records the release sequence, `seed-libs` workstream and
  gates.
- `docs/ADMIN.md` explains admin/editor account creation, roles and operations.
- `docs/SECURITY.md` records the security review, fixes and residual risks.
- `docs/CODEMAP.md` maps files, tables, routes and permissions.
- `docs/LOAD_TEST.md` records the load test and how to repeat it.
- `README.md` is the project entry point.

## Guidelines

- Portuguese is the default UI language; code identifiers, technical comments
  and code key names are in English.
- i18n is a core requirement: UI catalogs live in `i18n/<locale>.tsv`
  (`pt-BR`, `en`; public templates use `{{t_key}}`), and page/post translations
  live in the translation tables with `/en` and `/pt-br` route prefixes.
  Keep both locale UI and content editing working when adding fields/routes;
  admin UI strings are still pt-BR pending catalog migration.
- Public content (pages and posts) is Markdown in PostgreSQL; raw HTML is not
  accepted. The `cms_markdown_html` renderer escapes text and validates URLs;
  the visual editor (`templates/admin_editor.js`) only converts edited HTML
  into safe Markdown.
- Authentication/RBAC/CSRF use SeedWeb; keep route permissions, session
  validation, CSRF on every POST and the security headers in `src/main.sd`.
- Use parameterized SQL through `pgf_run`; never interpolate request input
  into SQL. Applied migrations are immutable: add a new version.
- Do not edit packages under `src/deps/seedlibs/`; reusable changes go to
  `seed-libs`/`seed-web`, then update the pinned tag/rev and re-resolve.
  `seed.toml` and `seed.lock` record the dependency; `src/deps/` is ignored.
- Do not commit real `config/identity.env`, `.pgpass`, passwords or `build/`
  artifacts. Do not use the demo credentials in production.
- Before finishing a change, run `seed tools/smoke-test.sd`, and `seed
  tools/backup-drill.sd` when touching backup/restore; if touching public
  routes, analytics or workers run `seed tools/load-test.sd` and record the
  delta. Update README, the skill, `docs/SECURITY.md`, `docs/CODEMAP.md` and
  `docs/ROADMAP.md` when the change affects them.
- Keep generic reusable features in `seed-libs` first (e.g. analytics append
  primitives) and app-specific CMS code here; do not add raw HTML passthrough
  or trust uploaded filenames/MIME from clients.
- Keep `cms_cache_prune()` with `cms_cache_bump()` and close every pooled DB
  connection at shutdown; a request borrows at most one connection from the
  main loop's idle pool and returns it (cache hits must not query the DB).
- Templates/i18n use the shared-memory slot cache; keep slot names bounded,
  bump via `cms_cache_bump()` on invalidating mutations, and fall back to disk
  on overflow. Never cache request-specific/user content in shared slots.
- Locales: public `pt-BR`/`en`/`es` (es public catalog + pt-BR fallback; `/es`
  routes + content translations); admin panel locale stays pt-BR/en. Add new
  locales in catalogs, route registration, locale helpers and content tabs.
- Admin UI strings live in `i18n/*.tsv` as `admin_ui_*` keys used via
  `t_admin_ui_*` in `admin_*.html`; handler validation messages use
  `admin_err_*` keys via `cms_admin_t`. There is one UI locale per request:
  `main.sd` resolves it (path prefix, `seedpress_lang` cookie,
  `Accept-Language`, `default_locale`) and stores it as the
  `seedpress.locale` Postgres session setting, so the public site and `/admin`
  always render the same language. Do not add a separate admin language
  setting. Keep error text escaped.
- Contact/comment notification e-mails share `cms_send_mail` (implicit TLS +
  CA env); keep recipients validated, escape HTML, log failures without
  blocking storage, and keep SMTP secrets/CA out of templates/SQL.
- External comment moderation follows the same admin-configured URL/secret
  rules as webhooks; malformed/error responses fail open to pending (never
  auto-approve), spam stays hidden and only exact actions are accepted.
- Outbound webhooks are admin-configured (`cms.settings`): keep URL/secret/
  event validation, HMAC-SHA256 signature header, short timeout, failures
  logged without blocking; treat URL as SSRF surface and document HTTPS.
- External analytics: stays off by default; only allowlisted provider IDs and
  fixed origins in CSP; keep consent/LGPD docs current; never inject arbitrary
  script URLs. GA4 init must stay a local JS route with validated ID (no inline
  script). UTM/referrer storage keeps only sanitized components/host.
- Themes: only trusted local files under `SEEDPRESS_THEMES_DIR`; keep theme
  slug validation/path allowlist, ZIP upload limits/allowlist before writes,
  activation under `cms.settings` + CSRF and cache bump; never add archive
  extraction outside the validated stored-ZIP parser without a new review.
- Comments stay disabled by default; submissions are pending until approved,
  rendered escaped, never cached, and moderated under `cms.write` + CSRF.
- 2FA: never log TOTP secrets/codes/recovery codes; recovery codes are hashed,
  single-use and shown once; admin reset requires `cms.users` + CSRF and is
  audited. Challenges are hashed, single-use, 5 min,
  5 attempts max; session creation must stay after TOTP verification. Audit
  prune requires `cms.users` + CSRF and must keep audit details secret-free.
- Contact form writes use double-submit CSRF, honeypot, signed fill-time proof
  and per-IP-hash rate limit; never cache `/contact*` or store raw IPs; admin
  moderation requires `cms.write` + CSRF.
- Public anonymous GETs may be served from the file cache (`data/cache/`);
  keep `cms_cache_bump()` on every admin mutation path (currently through
  `cms_redirect`) and never serve cache for cookie/query/admin/search/media
  requests. Preserve i18n catalogs/translation routes when adding public
  pages.
- Do not create tags or publish releases without explicit review.
- Plugins: local in-process hooks live in `src/modules/plugins.sd`, compiled
  into the binary and enabled via validated `plugins_enabled` allowlist in
  `/admin/settings`; no dynamic plugin loading/upload. Hook points: content
  filter before page/post save, public HTML filter before send/cache, audit
  event detail hook.
- Privacy/RSS: `/privacy` renders `privacy_text` through escaped Markdown and
  falls back to localized catalog copy; `/feed.xml` (+locale prefixes) emits
  escaped RSS 2.0 for published posts; `cookie_notice_*` settings drive an
  optional local-script banner that only hides on the first-party preference
  cookie. Keep admin/login/reset free of the banner.
- Theme marketplace: registry repo `aerunti/seedpress-themes` (PR-based,
  `registry.json` + `themes/<slug>.zip.hex`); SeedPress admin uses
  `theme_registry_url` (HTTPS or loopback HTTP only), same-host package fetch,
  stored-ZIP allowlist validation and `theme.install_remote` audit. Keep
  registry/package fetches admin-only and bounded; never skip ZIP validation.
- Tooling: no new `.sh`/`.py` scripts (except `seed-lang/tools/install.sh`
  bootstrap); write Seed `.sd` tools under `tools/` using `seed-libs`
  `testkit`/`process`/`fs` helpers, invoked with `seed tools/<name>.sd`.

## Scripting standard: Seed, not `.sh`/`.py`

The workspace standard (`../../AGENTS.md`, `../../COLLABORATING.md`) applies
here: no new `.sh`/`.py` scripts; convert existing ones when touched and
update docs/callers. Use Seed `.sd` tools under `tools/` with `seed-libs`
`testkit`/`process`/`fs`/`text` helpers and argv-structured
process APIs; no `/bin/sh -c` or `python3 -c` wrappers. Only
`seed-lang/tools/install.sh` is a bootstrap exception. This improves
portability and exercises Seed in more real scenarios.


## Platform modules / tenancy (2026-12-18)

- `src/modules/platform.sd` is the mandatory kernel for tenants, memberships,
  per-tenant module activation, resource grants and `platform_authz_can`; new
  modules/routes must use tenant-scoped permissions and module gating and
  must not bypass central checks with ad-hoc role or tenant queries.
- Tenant-owned tables carry non-null `tenant_id` (default tenant id `1`);
  every query must filter explicitly with `seedpress_tenant_id()` (FORCE RLS
  is defense-in-depth, not the primary mechanism). Keep CMS caches/settings/
  themes/plugins/analytics tenant-aware; public HTML cache stays cookie-less
  default-tenant only.
- Platform isolation gate: `seed tools/platform-test.sd` (disposable
  PostgreSQL + non-superuser runtime role) plus expanded `smoke-test.sd`,
  `backup-drill.sd`, `smtp-test.sd` and load test. DNS module/control API is
  still pending (`docs/PLATFORM-MODULES-MULTITENANT-PLAN.md` Phase 5).


## Phase 6 quotas, invitations, retention and manual audit gate (2026-12-18)

- Tenant quotas live in `seedpress_tenant_quotas` (defaults 100 members, 20
  zones, 500 records/zone, rate 0 disabled) plus
  `seedpress_platform_limits.max_tenants`; update them through
  `platform_quota_set`/`platform_global_limit_set` and enforce on member,
  invite/accept, DNS zone/record paths. Invitation tokens are shown once,
  stored only as SHA-256 hashes, single-use, 7-day expiry and audited.
- Keep `platform_audit_prune` tenant-filtered and `tools/backup-drill.sd`
  multi-tenant volume checks green; seed-dns `tests/integration.sd` covers
  SQLite/LMDB control API persistence.
- External security audit is a **manual user/owner gate** before a stable
  release (do not mark it automated or assume tests replace it).


## S3 media storage (2026-12-18)

- Media storage abstraction lives in `src/modules/media_storage.sd` (local
  default, S3-compatible when `SEEDPRESS_MEDIA_STORAGE=s3`, `seed-libs/s3`
  SigV4 client). Never bypass it with direct `MEDIA_DIR` reads/writes/deletes
  in app code; keep `tools/backup.sd`/`restore.sd` S3 mode in sync.
- S3 config is env-only (`SEEDPRESS_S3_ENDPOINT`, `REGION`, `BUCKET`,
  `ACCESS_KEY`/`SECRET_KEY` or `_FILE`, `PATH_STYLE`, `TLS`, `CA_FILE`,
  `PREFIX`); never log/store credentials or expose a public bucket URL.
  HTTPS default; HTTP only for loopback tests. Keep bucket private, existing
  magic-byte/500 KB validation and `/media/:name` DB/tenant lookup intact.
- Gate: `seed tools/s3-media-test.sd` (real MinIO) plus smoke/backup-drill;
  upstream reusable fixes go to `seed-libs`/`seed-web`, then update the pinned
  dependency tag/rev and re-resolve.


## Tenancy isolation round (2026-12-18)

- Analytics logs are per tenant (`<base>` for tenant 1, `<base>.t<id>` for
  others) and theme packages live under `themes/tenant-<id>/` for tenant != 1;
  keep both tenant-scoped and pass the active tenant explicitly.
- GeoIP locations are optional (`SEEDPRESS_GEOIP_DB`, MaxMind DB through
  `seed-libs/geoip`): the `.refs` line stores only country/region/city
  (English plus the pt-BR name when available), never the client address, and
  the database file is caller-provided (never committed). The handle is loaded
  once at startup and shared with workers; do not re-read the file per request.
- Global `/admin/users` (seedweb users/roles/2FA/reset links) requires
  platform authority over tenant 1 in addition to `cms.users`; tenant member
  management belongs to `/admin/platform`.
- Shared CMS pages inline `/media/` images as data URIs in owner context.
- DNS control API mutations of offline-signed zones and apex NS deletes are
  refused; keep those guards and their integration tests.
- Use `src/modules/html_escape.sd`; do not add another HTML escaper.


## Generic library/LMS content modules (MVP implemented 2026-12-20)

- Scope/PRD, implemented MVP details and remaining limitations live in
  `docs/LIBRARY-LMS-PLAN.md`; reviewer prompt and SLA contract in
  `docs/REVIEWER-AGENT-PROMPT.md`. Core module `content` (`src/modules/content.sd`)
  owns shared S3-only assets/review tables/locales/version lines/asset route;
  optional modules `library` (`src/modules/library.sd`), `lms`
  (`src/modules/lms.sd`) and `docs` (`src/modules/docs.sd`, version-aware
  documentation pages with admin save/publish) consume them. Keep generic
  modules reusable before adding `seed-lang.com` portal specifics
  (`../seed-lang.com/docs/PRD.md`); the portal MVP lives in
  `../seed-lang.com/` (theme package, `tools/seed-lang-import.sd`,
  `tools/portal-test.sd`, `docs/SPECS.md`).
- `library`/`lms` media are **S3-only** (`seedpress_content_assets` via
  `content.sd`; presigned GET redirect, checksum, language, visibility,
  license); do not use local `MEDIA_DIR` as fallback or the CMS 500 KB upload
  path. Missing S3 config must fail closed. Dev/test uses MinIO or the fake
  loopback S3 in `tests/content_test.sd`; keep buckets private. Admin uploads
  support bounded hex forms, presigned PUT + completion and multipart sessions
  (`content_uploads`/`upload_parts`, `content.upload` permission, 8 MiB
  presigned UploadPart URLs, complete/abort/status, attach routes). S3 HEAD
  and contiguous part ETags are checked; client-declared size/SHA and lack of
  server-side re-verification of very large objects remain documented
  follow-ups (configure S3 lifecycle AbortIncompleteMultipartUpload).
- Text first: every LMS lesson requires canonical Markdown text + exercise/
  quiz; video/audio/subtitles/transcripts are optional derived S3 assets.
  Seed Book/SeedPress Book are ordinary `library` books, not special modules.
- Locales `en`, `pt-BR`, `es`, `zh-Hans` (fallback `en`); version lines
  maximum `0.x`/`1.x` with exact release metadata. LMS MVP has free
  certificates and public verification, no cohorts/classes/paid certs, no
  playground yet.
- Publication requires an `approve` review in `seedpress_content_reviews`
  matching the current content hash (plus automated gates); never approve the
  author's own diff; mandatory human escalation for security/legal/licensing/
  certification flags; sampled human audit and ≤15 min unpublish path. Admin
  review endpoints/helper record verdicts and `tools/content-review.sd`
  provides the list/packet/record queue contract for an external LLM agent
  runner (prompt/SLA in `docs/REVIEWER-AGENT-PROMPT.md`); the API call itself
  stays external/pluggable.
  Content hashes include library metadata/chapters/asset metadata and LMS
  course/lesson metadata/text/exercises + attached quiz questions/options —
  keep them in sync when adding publishable fields.
- Every route: RBAC + CSRF + validation + tenant isolation (explicit tenant
  predicates + FORCE RLS) + audit + negative tests. Optional module must be
  added to the platform allowlist/dependency checks and module UI. Tests:
  `seed tools/content-test.sd` (fake S3 + non-superuser RLS) plus
  platform-test/smoke-test; optional real S3-compatible endpoint gate is
  `seed tools/s3-endpoint-test.sd` with `SEEDPRESS_S3_*` exported from a
  dedicated-bucket secret file (isolated `tests/run-*` prefix, cleaned up).
  Certificates are free completion credentials with
  public code, immutable snapshots, S3 PDF and revoke audit; no cohorts,
  classes, payments or playground in this module. Docs (`README.md`, `PRD`,
  `SPECS`, `ROADMAP`, `CODEMAP`, this file, `seedpress.md`, `SECURITY.md`)
  update in the same change. No new `.sh`/`.py` scripts.
