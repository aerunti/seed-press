# SeedPress — Roadmap

Status snapshot: 2026-12-17. Product requirements: `docs/PRD.md`. Technical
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
- [x] Reproducible `tools/smoke-test.sh` (22-case-like functional security
  flow with disposable PostgreSQL) and `tools/load-test.sh` baseline:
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
- [ ] Delete/trash + restore for pages/posts (soft delete `deleted_at`);
  published-only public queries exclude trashed/unpublished.
- [ ] Draft preview route with short-lived signed token (`noindex`, `no-store`).
- [ ] Revision snapshots on save + admin revision list/restore (bounded
  retention).
- [ ] Scheduled publishing (`publish_at`) and display of status in admin.
- [ ] Author/timestamps tracking and slug edit with automatic 301 redirect.

### Media library (P0; reusable core in seed-libs where generic)
- [ ] Media migration/table + local `MEDIA_DIR` storage with random stored
  names, MIME/size validation and no executables/SVG by default.
- [ ] Admin upload/list/delete, alt text, featured image selection.
- [ ] Public `/media/:name` serving with safe Content-Type, `nosniff`, no
  traversal/directory listing, CSP `img-src` update.
- [ ] Editor image insertion via Markdown `![alt](/media/name)` and renderer
  support with validated URL/attributes.
- [ ] Promote generic media/storage helpers to `seed-libs` + consumer example,
  then vendor into SeedWeb/SeedPress (remove app-only generic code).

### Organization and discovery
- [ ] Categories/tags schema + admin CRUD + post assignment; public archives
  `/category/:slug`, `/tag/:slug`.
- [ ] Search `/search?q=` (bounded, parameterized) over title/excerpt/body.
- [ ] Menu management in admin (coupled to layout nav); configurable
  permalinks.

### Admin usability and users/RBAC
- [ ] Users/roles admin UI: list/invite/create, deactivate, role assignment,
  revoke sessions; new permission `cms.users` (admin only).
- [ ] SMTP configuration (secret file/env, not committed) + password reset
  with one-time hashed token TTL ≤ 30 min, generic responses.
- [ ] Admin dashboard counts/recent activity; friendlier validation/error
  states; richer editor (tables/simple blocks) as needed.

### SEO and publishing
- [ ] Per-content meta title/description, canonical, Open Graph/Twitter,
  favicon/social image settings.
- [ ] `/sitemap.xml`, `/robots.txt`, JSON-LD (Organization/Article), safe
  permalink/slug redirects.

### Operations, theme and security
- [ ] Backup/restore script + drill (PostgreSQL dump + media archive), export
  Markdown/JSON archive, import validation; docs updated.
- [ ] Theme/brand settings extended: logo, favicon, social image, typography
  and layout options; documented template override guide.
- [ ] Connection pooling/persistent worker DB connection and template caching
  (see performance below); raise HTTP body limit coherently for uploads/form
  bodies and document it.
- [ ] External security audit commission/fix high/critical findings; release
  policy approval; production-like validation (proxy/TLS/backup/restore).
- [ ] Extend `tools/smoke-test.sh` for every new P0 flow (authz/CSRF/upload
  traversal/slug redirect/preview token).

## 0.3 "Ready to operate" (P1)

Exit criteria: import path from WordPress/Markdown, measurable performance
improvement, internal analytics shipped through seed-libs, operational
tooling/documentation validated; external audit complete before stable tag.

### Reusable seed-libs workstream (do before app wiring)
- [ ] Extend `seed-libs/analytics`: concurrency-safe record/aggregate backend,
  privacy hashing, bot/filter rules, retention/compaction, JSON/CSV export,
  independent example + tests. Add package to SeedWeb vendor list and
  SeedPress snapshot (`VENDORED`, `seed.lock`).
- [ ] Consolidate safe Markdown renderer in `seed-libs/markdown` (escape +
  URL allowlist parity + tests); replace `cms_markdown_html` duplication in
  SeedPress.
- [ ] Generic cache/pooling helpers and backup/export primitives evaluated in
  `seed-libs` first; only app-specific glue stays in SeedPress.

### Analytics (internal first)
- [ ] Server-side event recording for public page/post views (no third-party
  cookies), excluding admin/login/health/assets/bots; anonymous daily visitor
  hash, no raw IP/UA storage.
- [ ] Admin `/admin/analytics` dashboard: views today/7d/30d, visitors, top
  pages/posts, errors, referrers/UTM; retention setting; export.
- [ ] Optional external snippet setting (Plausible/Umami/GA4), disabled by
  default, with consent/LGPD docs and CSP note.
- [ ] Load gate: measure before/after with `tools/load-test.sh`; merge only if
  p95/error gates stay acceptable (document delta; target ≤10% p95 impact).

### Operations and interop
- [ ] WordPress WXR importer (posts/pages/categories/tags/dates/slugs →
  Markdown, dry-run report, explicit confirmation; no network media fetch in
  first version) + Markdown/JSON import.
- [ ] Contact form + antispam; optional comments (native moderated or external
  integration — decide from user feedback).
- [ ] Content i18n (translated pages/posts, locale switcher) if validated.
- [ ] Admin audit log UI + retention; optional 2FA for admin.
- [ ] RSS/feed, privacy/cookie/LGPD helpers, basic analytics export.
- [ ] Extension/theme package format + hook/API surface (local themes first,
  no marketplace).
- [ ] Operational docs: systemd/supervision, TLS proxy, backup retention,
  restore drill, upgrade procedure, metrics/logs; production-scale validation.

### Performance targets (reference host, documented in `docs/LOAD_TEST.md`)
- [ ] Achieve ≥2× baseline (≥1.6k req/s DB-backed home) with pooling/caching
  and p95 ≤ 50 ms under standard 32-client load.
- [ ] Publish cache/edge/proxy architecture path for 5–10k req/s single-server
  deployments with measured evidence; update PRD/SPECS if targets change.

## 0.5 "Platform" (P2 — only with validated demand)

- [ ] Theme packaging/distribution and public extension registry.
- [ ] Page builder visual / block editor advanced.
- [ ] Multisite, e-commerce, memberships/subscriptions, advanced newsletter.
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
- Media storage: local disk only vs S3-compatible abstraction in 0.2.
- Comments scope and i18n depth (validate with target users before building).
- Theme/extension package format and hook API surface.
- CI policy for SeedPress and security-audit cadence.
- Production-scale validation on target hardware/proxy/TLS/backup/upgrade.
