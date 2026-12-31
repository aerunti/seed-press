# SeedPress — PRD

Status: product draft (2026-12-17)  
Product: SeedPress — basic CMS in Seed + SeedWeb  
Reference version: experimental MVP `0.1.0`  
Owner: SeedPress product owner

## 1. Vision and positioning

SeedPress is a self-hosted CMS for **institutional sites and blogs**, written
in pure Seed on top of SeedWeb, with content stored in PostgreSQL, a WYSIWYG
editor that persists Markdown, RBAC and simple operation on a single server.

Positioning: **"the secure, simple and auditable institutional CMS for teams
that do not want a WordPress with dozens of plugins."** It is not a WordPress
clone and should not compete on ecosystem parity in the short term. The
differentiator is a small, legible base, fail-closed security, Markdown
content, template/theme customization, documentation and an AI-agent skill.

## 2. Problem and audience

### Problem
- WordPress/Joomla/Drupal deliver breadth but bring plugin/theme complexity,
  maintenance, attack surface and hosting dependency.
- Static generators (Hugo, Eleventy) are fast and secure but do not offer an
  admin/editor for non-technical people or a database-backed publishing flow.
- Small organizations and agencies need an institutional site + blog that is
  easy to adapt, secure by default and operable by a small team.

### Initial audience
- Small and medium companies, agencies and internal teams maintaining
  institutional sites/blogs that want a self-hosted, low-maintenance CMS.
- Developers/consultants who want to adapt templates and branding without
  maintaining a PHP/plugin stack.
- Technical users and AI agents who need a documented, predictable base to
  generate/evolve the site.

### Scale assumptions (confirmed with the requester)
- Operation on **one server**, local/managed PostgreSQL and a SeedWeb process
  behind a TLS proxy.
- Aspirational target of **10–100k req/s** theoretical maximum on a single
  server; the current reproducible baseline is **~800 req/s** for a
  DB-backed home page on the lab host (32 workers, p95 ~50 ms), explicitly an
  MVP baseline and not a production promise.
- MVP customization = **configurable theme + editable templates in the
  project** (not a visual page builder).

## 3. Current state (MVP 0.1)

Implemented and verified locally:
- institutional site template with seeded briefing content (`Sobre`/About,
  `Serviços`/Services, `Contato`/Contact pages and a welcome post; the default
  seeded UI/content is in Portuguese as proper product content);
- pages and blog in PostgreSQL (`seedpress_pages`, `seedpress_posts`,
  `seedpress_settings`) with versioned migration;
- `/admin` with page/post CRUD, draft/published state and brand settings
  (name, tagline, `#RRGGBB` color, hero, footer, blog title);
- dependency-free WYSIWYG editor that saves **Markdown**; safe server-side
  rendering with escaping and URL allowlist;
- local authentication (Argon2id, revocable sessions, CSRF, login rate limit),
  `admin`/`editor` RBAC, optional OIDC inherited from the SeedWeb starter;
- public/admin templates, `style.css` and login in the standard layout;
- documentation (`README`, `AGENTS.md`, `seedpress.md` skill,
  `docs/ADMIN.md`, `docs/SECURITY.md`, `docs/CODEMAP.md`,
  `docs/LOAD_TEST.md`);
- `tools/smoke-test.sd` and `tools/load-test.sd`; smoke covers RBAC, CSRF,
  XSS, Markdown in the database and rendering;
- internal security review with CSP/frame/referrer headers and a minimum
  12-byte bootstrap password.

Known gaps: no media/uploads, no delete/trash/revisions/preview/scheduling,
no categories/tags/search/menus, no user/role UI or password reset, no
backup/export/import, no analytics, no connection cache/pooling, no email, no
external audit and no production validation.

### Implementation snapshot (2026-12-17)

Implemented and verified locally in the 0.2 P0 pass: public HTML cache
(4147 req/s, 5.2× the pre-P0 baseline), i18n (pt-BR/en public UI
catalogs, locale-prefixed routes `/en` and `/pt-br`, content translation
tables with admin locale editing, localized lists/search/sitemap and language
switcher), content trash/restore,
authenticated preview, revisions/restore, scheduled publishing, author/slug 301
redirects, media library (validated upload/list/alt/delete/featured image),
categories/tags + archives, search, menu management, users/roles/sessions/reset
links with `cms.users` guard rules, meta/OG/canonical/JSON-LD/sitemap/robots,
extended theme settings (site URL/logo/favicon/social/font), backup/restore
scripts + drill, JSON export, internal privacy-friendly analytics dashboard,
and extended smoke/load evidence. SMTP reset delivery (verified end-to-end with local TLS SMTP), content import
(JSON/WXR/Markdown front matter), cache pruning and PostgreSQL connection
pooling are now implemented too. The public contact form (CSRF/antispam/storage/moderation) is implemented too.
Analytics filters/export/retention/compaction are implemented too. Still
2FA TOTP and audit retention are implemented too. Local theme packages are
implemented too. Admin UI templates are translated pt-BR/en via TSV and optional moderated
comments are implemented, and admin validation/error messages use the TSV
catalog. Public locales are en/pt-BR/es with admin templates and validation
errors translated in all three. Local in-process plugin API (compiled-in hooks,
allowlisted `plugins_enabled` setting) is implemented. Still pending from this
PRD: additional locales beyond en/pt-BR/es, external security audit and
production validation. RSS feed, privacy/cookie/LGPD helpers and a simple
PR-based theme registry (`aerunti/seedpress-themes`) are implemented.

## 4. Competitive comparison (qualitative)

| Dimension | WordPress | Joomla/Drupal | Ghost | Static generators | SeedPress today |
|---|---|---|---|---|---|
| Ecosystem | Huge (themes/plugins/agencies) | Large/established | Medium, editorial/newsletter | Tools/themes, no admin | Almost nonexistent |
| Ease for non-technical users | Mature install and admin | Steeper curve | Very simple for blogs | Requires developer flow | Still requires a technical operator |
| Media/editor | Media library, blocks, revisions, scheduling | Complete | Editorial, media, scheduling | Files/repository | Markdown/WYSIWYG text only |
| Users/RBAC | Roles + plugins | Robust ACL | Basic roles | Not applicable | Basic RBAC, no UI |
| SEO/permalinks | Mature plugins/features | Features/plugins | Good for blogs | Depends on generator | Minimal; missing sitemap/OG/canonical |
| Operations | Updates, backup, importers | Installers/migrations | Simple deploy | Static deploy | Manual; no backup/import |
| Performance | Depends on cache/hosting | Depends on cache | Very light | Excellent | ~800 req/s lab; needs cache/pooling |
| Security | Frequent target (plugins/versions) | Large surface | Smaller surface | Excellent | Strong base; no external audit |
| Differentiator | Network/plugins | Flexibility/ACL | Editorial/newsletter | Speed/security | Simplicity, auditability, native Seed, AI skill |

Conclusion: SeedPress can be an option in the secure, auditable
institutional/blog niche; competing with the leaders requires closing the P0
blockers below and proving operations/security through an external audit.

## 5. Goals, non-goals and metrics

### Goals (12 months)
- Be chosen by small organizations/agencies for a self-hosted institutional
  site + blog on one server.
- Cover the full content lifecycle without plugins: create, edit (WYSIWYG →
  Markdown), media, review, schedule, publish, organize, search, measure and
  back up.
- Keep security by default and complete an external audit before stable
  releases.
- Reuse generic capabilities in `seed-libs` and keep only CMS-specific logic
  in SeedPress.

### Non-goals (initial horizon)
Advanced visual page builder, e-commerce, broad memberships/subscriptions and
broad feature parity with WordPress. Comments and external integrations are
optional/P1. (A modular tenant/module kernel with scoped resource grants is
implemented as the base for future business modules; see
`docs/PLATFORM-MODULES-MULTITENANT-PLAN.md`.)

### Success metrics
- **Activation:** a new user can build + migrate + bootstrap + publish their
  first page in < 15 min using the documentation.
- **Load:** do not regress the current baseline; after cache/pooling, initial
  target ≥ 2× baseline (~1.6k req/s) on the same host with p95 ≤ 50 ms under
  standard load; next target 5–10k req/s with documented cache/edge
  architecture.
- **Quality:** smoke and load tests green on every change; zero high/critical
  findings in the external audit before a stable release.
- **Operations:** backup/restore and upgrade rehearsed with test data.
- **Content:** 100% of public content persisted/versioned in the database;
  Markdown rendered with no known XSS.

## 6. Requirements by priority

### P0 — blockers to be a credible alternative to known CMSs
1. **Content lifecycle**
   - delete/archive (trash) and restore; unpublished page/post hidden from
     public;
   - draft preview;
   - revision history with restore/basic comparison;
   - scheduled publishing (`publish_at`);
   - author, publication date and editable slug with a 301 redirect on change.
2. **Media library**
   - image/document upload with type/size validation, safe filename and
     local or S3-compatible object storage (implemented);
   - basic thumbnails/derivatives, alt text, featured image and editor
     insertion;
   - serve files with `nosniff`, no execution, size limits and appropriate
     CSP.
3. **Organization and discovery**
   - categories and tags (posts), date archives;
   - simple site search (title/excerpt/body);
   - admin-managed menus/navigation;
   - configurable permalinks and redirects.
4. **Admin usable by non-developers**
   - user/role/permission UI (invite, deactivate, reset password, revoke
     sessions);
   - richer visual editor (image, links, lists, simple tables);
   - friendly validation/error messages; useful starter dashboard.
5. **SEO and publishing**
   - per-content title/description, `canonical`, Open Graph/Twitter, favicon;
   - `robots.txt`, `sitemap.xml`, basic JSON-LD (Organization/Article);
   - friendly URLs and 301 redirects.
6. **Operations and trust**
   - documented and tested backup/restore and content export/import;
   - simple install/onboarding; versioning/security-patch policy;
   - logs, health/readiness and operational metrics;
   - cache/pooling for real performance;
   - external security audit and vulnerability disclosure channel.
7. **Email and account**
   - configurable SMTP; password reset via email (single-use token, short TTL);
   - verification/invite; 2FA for admins desirable in P0/P1.
8. **Theme and customization**
   - logo/favicon/social image upload; configurable typography/colors/layout;
     documented/local packaged themes.

### P1 — for frequent institutional/blog adoption
- **Privacy-friendly internal analytics** (see section 7) + optional
  integration with Plausible/Umami/GA4 through configuration/consent.
- Contact form + antispam.
- Moderated comments (or optional integration), only if validated with users.
- Content multilingual support (pages/posts), beyond UI translation.
- Importers: WordPress (WXR), Joomla, Ghost, Markdown.
- Administrative action audit log.
- Analytics/statistics, RSS, newsletter (evaluate), privacy/LGPD/cookies.
- Extension/hook API and packaged theme format.
- Page/HTML cache, reverse-proxy/CDN support and production documentation.

### P2 — after an installed base exists
Visual page builder, e-commerce, subscriptions/billing and an app store. Do not
start without validated demand. The platform foundation (optional compiled-in
modules, tenant isolation and cross-tenant scoped RBAC) is already
implemented; DNS management is implemented on that contract.

### Pre-portal — generic content modules `library` and `lms` (MVP implemented 2026-12-20)
Before building the `seed-lang.com` portal, SeedPress provides two generic,
tenant-scoped optional modules (MVP implemented with S3-only assets, review
gate, locales/version lines, free certificates and tests; remaining follow-ups
in `docs/LIBRARY-LMS-PLAN.md`):

- **`library`**: catalog and online reader for books/PDF/EPUB/guides, editions
  and chapters, downloads and metadata; Seed Book and SeedPress Book are
  ordinary book items, not special code paths.
- **`lms`**: courses, sections, text-first lessons, exercises/quizzes, simple
  enrollment, progress and **free certificates** (verification page + PDF in
  S3); no cohorts/classes.

Confirmed product decisions: all `library`/`lms` media must be served from
S3-compatible storage (not local disk/500 KB CMS path); lesson text is
canonical and video/audio are optional derived assets; locales `en`, `pt-BR`,
`es`, `zh-Hans`; version lines at most `0.x`/`1.x`; publication uses an LLM
editorial reviewer gate with human escalation. Detailed PRD, data model,
routes/permissions, milestones and acceptance: `docs/LIBRARY-LMS-PLAN.md`;
reviewer prompt/SLA: `docs/REVIEWER-AGENT-PROMPT.md`.

## 7. Analytics: product requirements

- **Internal first, privacy-friendly:** server-side collection without
  third-party cookies; pageviews by route/content, anonymous unique visitors
  (daily hash of IP+UA+secret, no raw IP), 4xx/5xx errors, referrer/UTM.
- Exclude `/admin*`, `/login`, `/health/*`, assets and known bots;
  configurable sampling/limits and retention (e.g., 90 days) with aggregation
  and cleanup.
- `/admin` dashboard: today/7d/30d views, visitors, top pages/posts, errors
  and traffic sources; JSON/CSV export.
- Optional external integration (Plausible/Umami/GA4), disabled by default,
  via a snippet configured in settings with an LGPD/consent notice.
- Collection must not degrade load: append to log/file + periodic aggregation
  in PostgreSQL or batched writes; measure before/after with the load test.
- **Reuse:** the recording/aggregation/privacy/export core lives in
  `seed-libs/analytics`; SeedPress provides only the dashboard, templates,
  routes and mapping to `page_id`/`post_id`.

## 8. Reuse policy (seed-libs first)

Rule: a generic capability starts in `seed-libs` with an API, independent
consumer and tests; then it is consumed by `seed-web`/SeedPress through the
pinned `seed-libs` git dependency (`seed.toml`, `seed.lock`, `src/deps/seedlibs/`). SeedPress keeps only
CMS-specific logic (content model, `admin`/`editor` roles, routes, admin
screens/templates, business rules).

- **Already reusable:** `seed-libs/analytics` (file-based), `markdown`,
  `web_auth`, `web_framework`, `web_template`, `postgres`.
- **Move to seed-libs:** analytics with concurrent/privacy backend,
  consolidated safe Markdown rendering (remove duplication in `cms.sd`),
  media/storage and derivatives, connection cache/pooling, generic
  backup/export, email/SMTP and import primitives.
- **Current debt:** `src/modules/cms.sd` implements its own Markdown renderer;
  it should converge on `seed-libs/markdown` with allowlist parity and tests.
  `analytics` is not in the SeedWeb/SeedPress vendor list and must be included
  when promoted.

## 9. Security, privacy and compliance

- Keep RBAC on every route, CSRF on POSTs, revocable sessions,
  `HttpOnly`/`SameSite`/`Secure` cookies in production, login rate limit, CSP
  and security headers, parameterized SQL, output escaping and Markdown without
  raw HTML.
- New features: upload validation, path protection, aligned body limits
  (today 64 KiB HTTP vs 100 KB CMS), admin action audit, secure password
  reset, privacy/retention policy for analytics.
- Gates: independent security audit before stable releases; production
  environment validation (proxy/TLS/backup/restore/upgrade) before claiming
  enterprise readiness.

## 10. Risks and mitigation

| Risk | Impact | Mitigation |
|---|---|---|
| Scope explodes chasing WordPress parity | Delay and loss of focus | Prioritize P0 and the niche; P2 explicitly deferred |
| Small Seed ecosystem/evolving compiler | Adoption and support | Documentation, skills, tested releases, controlled vendor lock-in |
| Performance below competitors | Loss of technical interest | Pooling/cache/edge as a P0/P1 item with measured targets |
| Vulnerability in upload/editor/auth | Loss of trust | Security review, tests, external audit, patch policy |
| Analytics degrade throughput | Performance regression | Async/batched collection, seed-libs, load-test gate |
| Single-contributor dependency | Sustainability | Docs, tests, agent skill, clear contribution standards |

## 11. Roadmap summary and exit criteria

- **0.2 — Credible CMS (P0):** lifecycle, media, taxonomies/menus/search,
  users/roles/reset, SEO, backup/restore/export, theme/logo; smoke/load green;
  docs updated.
- **0.3 — Ready to operate:** WordPress/Markdown importer, cache/pooling,
  email/form, action audit, internal analytics, packaged theme, external
  security audit and release policy.
- **0.5 — Platform:** extensions/hooks, distributable themes, content i18n,
  advanced/opt-in analytics, LGPD/privacy, 2FA and operational maturity.
  Platform-modules/tenancy/scoped-RBAC foundation is implemented ahead of the
  release sequence (tenant 1 default, optional `cms`, `/admin/platform`,
  resource grants and shared resource access).
- **Pre-portal — generic content modules:** generic `library` and `lms`
  modules (S3 media, text-first content, locales, free certificates, review
  agent) before the `seed-lang.com` portal
  (`../seed-lang.com/docs/PRD.md`). Contract:
  `docs/LIBRARY-LMS-PLAN.md`.

Technical details: `docs/SPECS.md`. Executable sequence and acceptance
criteria: `docs/ROADMAP.md`.

## 12. Open decisions

1. Licensing/contribution and release policy (owner approval).
2. Short-term media backend: local disk or S3-compatible object storage — resolved
   as local default plus an env-configured S3-compatible backend.
3. Comments: native moderated or optional external integration.
4. Multilingual depth (content vs UI) and priority relative to importers.
5. Theme/package format and whether there will be a public registry or local
   themes only.
6. CI policy (a previous restriction was no GitHub CI for SeedWeb; define it
   for SeedPress) and security-audit cadence.
