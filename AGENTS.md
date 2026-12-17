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
- Do not edit vendored packages under `src/<package>/`; reusable changes go to
  `seed-libs`/`seed-web` and are re-vendored. `seed.lock`/`VENDORED` record the
  snapshot.
- Do not commit real `config/identity.env`, `.pgpass`, passwords or `build/`
  artifacts. Do not use the demo credentials in production.
- Before finishing a change, run `bash tools/smoke-test.sh`, and `bash
  tools/backup-drill.sd` when touching backup/restore; if touching public
  routes, analytics or workers run `bash tools/load-test.sh` and record the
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
  `admin_err_*` keys via `cms_admin_t`. `admin_locale` is restricted to
  pt-BR/en and loaded only through `cms_base_admin_context`. Keep error text
  escaped.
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
  bootstrap); write Seed `.sd` tools under `tools/` using vendored
  `src/testkit`/`src/process`/`src/fs` helpers, invoked with `seed tools/<name>.sd`.
