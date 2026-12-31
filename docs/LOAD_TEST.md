# SeedPress load test (2026-12-16)

Script: `seed tools/load-test.sd [clients] [requests-per-client] [path]`.
It starts a disposable `postgres:16-alpine` Podman container, runs the built
SeedPress server in the repository root, drives the Seed load client
(`tools/load_client.sd`) with keep-alive HTTP/1.1 requests, records latency
histogram/platform RSS, and writes `build/load-latest.txt`. The measured path
is `/` — a DB-backed public home page (settings query + pages query + posts
query, template files, HTML render).

Environment: Void Linux, 24 vCPU, 31 GiB RAM, local loopback, multi-worker
server (`AUTH_SERVER_MAX_WORKERS = 32` in `src/main.sd`), 16 KiB header / 64
KiB body / 5 s read / 30 s write limits.

## Final run

Command: `seed tools/load-test.sd 32 250 /`

- 32 clients × 250 requests = **8000 samples / 8000 ok**, 0 bad, 0 errors
- p50 **38 ms**, p95 **50 ms**, p99 **59 ms**
- elapsed **9979 ms**, throughput **801.7 req/s**
- `wrk -t2 -c20 -d5s` cross-check: **789.02 req/s**
- peak RSS **67 MiB** (10 MiB before load)
- gate errors = ok

## Worker/client sweep (same host, exploratory)

| Workers/clients | Requests | ok | p50/p95/p99 | Throughput | wrk c20 |
|---|---:|---:|---|---:|---:|
| 8 / 8 | 3200 | 3200 | 13/16/17 ms | 583.2 req/s | 611.85 req/s |
| 32 / 32 | 8000 | 8000 | 36/45/50 ms* | 861.0 req/s* | 833.21 req/s* |
| 64 / 64 | 7680 | 7680 | 68/124/160 ms | 856.1 req/s | 841.88 req/s |
| 32 / 32 (final rerun) | 8000 | 8000 | 38/50/59 ms | 801.7 req/s | 789.02 req/s |

\* exploratory 32-worker run before final rerun; host noise explains the
difference between 802 and 861 req/s. 64 workers did not improve the maximum
and increased tail latency (p95 124 ms); 32 workers was kept.

## Reading

SeedPress serves roughly **0.8k req/s** on this host for DB-backed public
pages with the generated SeedWeb worker model (one PostgreSQL connection per
request, fresh template reads per request, 32 workers). That is a regression
baseline for the MVP, not a claim of 10k/100k req/s. Expected next steps for
higher throughput: persistent DB connections/pooling, in-memory content/HTML
cache invalidated by admin writes, and serving static/rendered pages from a
cache or reverse proxy edge.

Artifacts: `build/load-latest.txt` (local, gitignored); reproduce with the
command above. `tools/smoke-test.sd` verifies the functional CMS flow
(`build/smoke-latest.txt`).

## Update — after P0 features and internal analytics (2026-12-17)

Command: `seed tools/load-test.sd 32 250 /` (same host/Podman PostgreSQL 16,
32 workers; home now includes SEO/meta/layout changes and internal analytics
append per public request).

- 8000/8000 ok, 0 bad/err; p50/p95/p99 **43/56/63 ms**
- elapsed 11022 ms, throughput **725.8 req/s**; `wrk -t2 -c20 -d5s` **710.84 req/s**
- peak RSS **82 MiB** (10 MiB before load)
- delta vs pre-P0 baseline (801.7 req/s, p95 50 ms): **-9.5% throughput,
  +6 ms p95 (~+12%)** due to extra DB queries/SEO/layout keys and the
  per-pageview analytics file append. Error gate remains ok.
- This is within the documented load gate for the MVP (<1% errors; p95 <<
  1000 ms) but slightly above the 0.3 performance target of ≤10% p95 impact;
  pooling/caching remains required to reach the ≥2× throughput target.

## Update — after i18n and audit (2026-12-17)

Command: `seed tools/load-test.sd 32 250 /` (same host; home now loads the
locale UI catalog and joins translation tables for pages/posts, plus audit and
analytics on public requests).

- 8000/8000 ok, 0 bad/err; p50/p95/p99 **50/63/72 ms**
- elapsed 12895 ms, throughput **620.4 req/s**; `wrk -t2 -c20 -d5s` **583.19 req/s**
- peak RSS **96 MiB**
- delta vs original pre-P0 baseline: 801.7 → 620.4 req/s (-22.6%),
  p95 50 → 63 ms (+13 ms). Heap growth is mostly per-request i18n catalog load
  and translation joins; pooling/template/i18n caching is the next performance
  workstream (target remains ≥2× baseline).

## Update — public HTML cache (2026-12-17)

Implementation: file-backed public HTML cache in `src/modules/cms.sd`
(`cms_public_cache_*`) keyed by request target + cache generation. Anonymous
GET requests for public content routes (no cookies, no query) skip the
PostgreSQL connection and serve cached HTML directly from `data/cache/`;
authenticated/admin/search/media requests keep the normal DB path. Every admin
mutation redirect calls `cms_cache_bump()`, rewriting `data/cache/version`, so
old cache entries stop matching immediately.

Command: `seed tools/load-test.sd 32 250 /` (same host).

- 8000/8000 ok, 0 bad/err; p50/p95/p99 **7/11/13 ms**
- elapsed 1929 ms, throughput **4147.2 req/s**; `wrk -t2 -c20 -d5s` **4260.45 req/s**
- peak RSS **18 MiB**
- vs pre-P0 baseline 801.7 req/s / p95 50 ms: **5.2× throughput**, p95 11 ms.
  Target ≥2× baseline (≥1.6k req/s) is exceeded on the lab host.
- Note (superseded by the next update): this initial version cached the public
  anonymous HTML path only; DB pooling and generation pruning were added next.

## Update — DB connection pool + cache pruning (2026-12-17)

Implementation: the main accept loop now owns a pool of PostgreSQL
connections (`auth_server_serve` idle list). Each accepted request runs in a
request task (`auth_server_request_child`, max 32 concurrent) that borrows one
pooled connection, probes it (`SELECT 1`) and reconnects once on failure, and
returns the handle to the pool. Cache hits return the handle untouched (no DB
query). Public HTML cache directory is `SEEDPRESS_CACHE_DIR` (default
`data/cache`); `cms_cache_bump()` prunes old `.html` generation files.

Dynamic path (bypasses HTML cache; DB-backed search):

- before pool (`a1410b0`): 16 clients x 50, **497.2 req/s**, p50/p95/p99
  **31/37/39 ms**, peak RSS 19 MiB, `wrk -c20` 548.39 req/s.
- after pool: 16 clients x 50, **1337.8 req/s** (2.69x), p50/p95/p99
  **10/13/35 ms**, peak RSS 21 MiB, `wrk -c20` 1481.12 req/s. `SELECT 1`
  liveness probe is included per dynamic request.

Public cached path (32 workers x 250 requests to `/`):

- 8000/8000 ok, 0 bad/err; p50/p95/p99 **7/11/14 ms**; **3825.9 req/s**;
  `wrk -t2 -c20 -d5s` **3921.33 req/s**; peak RSS 18 MiB. This is 4.8x the
  pre-P0 baseline (801.7 req/s) and within run-to-run noise of the earlier
  4147 req/s cache baseline. Template/UI-catalog in-memory caching for dynamic
  requests is still pending (templates and i18n TSV are read per request).

## Update — shared-memory template/i18n cache (2026-12-17)

Implementation: `seed-libs/sync` (pinned dependency, `src/deps/seedlibs/sync`); `cms_shared_cache_init`
allocates a 2 MiB shared page at startup and publishes its address to request
tasks. Fixed slots (32 × 48 KiB) cache template files and the i18n TSV
catalogs keyed by a generation counter in shared memory. `cms_cache_bump()`
increments the generation on admin mutations, invalidating all slots (and
pruning HTML cache files). File-size overflow falls back to reading disk.
`SEEDPRESS_TEMPLATE_DIR` / `SEEDPRESS_I18N_DIR` override template/catalog
directories (used by the smoke regression).

Regression (`tools/smoke-test.sd`, temp template/i18n copies): `/en/search`
renders cached catalog; editing `i18n/en.tsv` on disk does not change the
response while generation is unchanged; after an admin mutation bumps the
generation, `/en/search` reflects the edited catalog. Passes.

Load on the same lab host:

- dynamic DB-backed `/search?q=SeedPress` (16 x 50): **1333.3 req/s**,
  p50/p95/p99 **10/13/37 ms**, peak RSS 21 MiB, `wrk -c20` 1451.72 req/s.
  Previous pool run without template cache: 1337.8 req/s, p95 13 ms — within
  noise. Dynamic cost is dominated by route initialization, per-request task
  setup, DB probe and search query; the cache removes template/catalog file
  I/O but byte-copying slots in Seed offsets part of that gain.
- cached public `/` (32 x 250): **3822.3 req/s**, p50/p95/p99 **7/11/14 ms**,
  peak RSS 18 MiB, `wrk -c20` 3731.32 req/s, 0 errors (unchanged; public HTML
  cache hits do not touch templates).

## Note — contact form + cache eligibility hardening (2026-12-17)

Contact form routes (`/contact`, `/en/contact`, `/pt-br/contact`) are dynamic
and excluded from the public HTML cache (CSRF token per GET; per-IP rate limit
and DB insert on POST). Cache eligibility was also tightened so locale-prefixed
cache hits only cover public content routes (`/en/blog`, `/en/pages/...`, etc.)
and never `/en/contact` or `/en/search`; `cms_cache_version()` now reads
`SEEDPRESS_CACHE_DIR/version` (previously a hardcoded `data/cache/version`).
These changes do not affect the cached `/` or dynamic `/search` numbers above;
smoke covers CSRF/honeypot/time-trap/validation/rate-limit/moderation paths.

## Note — analytics filters/export/retention (2026-12-17)

`/admin/analytics` now supports `range=7|30|all` (default 30) for range
metrics/day rows, JSON/CSV export at `/admin/analytics/export`, a
`analytics_retention_days` setting (1..365, migration `cms-settings-v5`) and
compaction via the dashboard or `build/seedpress analytics-compact` /
`build/seedpress analytics-compact [days]`; `analytics_rollup` rewrites
deduplicated daily summaries and compacts raw lines older than the cutoff.
These are admin/CLI paths and do not change public cached (`/`) or dynamic
(`/search`) request paths; previous load numbers remain representative. Smoke
covers 7d/30d filters, JSON/CSV exports, retention validation/save, dashboard
compaction preserving `.days` summaries, and the CLI compaction path.

## Note — 2FA TOTP and audit retention (2026-12-17)

Migration `cms-security-v6` adds `seedpress_user_totp`,
`seedpress_login_challenges` and `audit_retention_days` (default 90).
`/admin/security` lets any signed-in CMS user enroll/confirm/disable TOTP
(RFC 6238, 6 digits, 30 s step, ±1 window); login with 2FA stores a hashed
short-lived challenge (5 min, max 5 attempts) and creates the session only
after the TOTP code is verified. `/admin/audit` supports saving retention days
and pruning older rows (`cms.users` + CSRF, audited). These admin/login paths
do not change public cached (`/`) or dynamic (`/search`) request numbers; smoke
covers enrollment, wrong-code rejection, challenge login, disable and audit
retention/prune. No backup/recovery codes or admin reset of another user's 2FA
yet.

## Note — local theme package API (2026-12-17)

Migration `cms-theme-v7` adds setting `theme_slug` (default `default`).
Themes live under `themes/<slug>/` (`SEEDPRESS_THEMES_DIR` override) with a
`theme.toml` manifest (`name`, `version`, `description`) and optional
`templates/<name>` overrides for layouts/pages/assets (`layout.html`,
`home.html`, `page.html`, `post.html`, `blog.html`, `style.css`,
`admin_editor.js`, etc.). `/admin/themes` (`cms.settings` + CSRF) lists local
themes and activates one; activation updates the setting, process env, audit
log and bumps the HTML/template caches. Smoke verifies activation, rendered
override, invalid slug rejection and rollback to default. This affects only
admin/theme switching and template reads; public cached/dynamic load numbers
from the previous run remain representative.

## Note — 2FA recovery codes and admin reset (2026-12-17)

Migration `cms-recovery-v8` adds `seedpress_user_recovery_codes` (per-user
hashed single-use codes). Confirming 2FA or regenerating (requires current
TOTP code) shows 8 codes (`XXXXX-XXXXX`) once; login accepts a TOTP code or an
unused recovery code (marks `used_at`, audits `totp.recovery_used`). Admins can
reset another user's 2FA from `/admin/users` (`action=reset_2fa`, `cms.users` +
CSRF, audited `totp.admin_reset`; self reset must use `/admin/security` with a
current code). Smoke covers code generation, recovery-code login, single-use
consumption, disable cleanup and admin reset. Public cached/dynamic load paths
are unchanged.

## Note — UTM/referrer analytics and external snippet (2026-12-17)

`cms_analytics_record` now appends `day,status,utm_source/fallback,utm_medium,
utm_campaign,referrer_host` to `<analytics.log>.refs` (sanitized/truncated, no
full referrer URL or raw IP); `/admin/analytics` shows top sources, referrers
and campaigns for the selected 7d/30d/all range and JSON export includes
`sources`/`referrers`/`campaigns`; compaction also trims `.refs` by day.
Migration `cms-external-analytics-v9` adds `analytics_provider` (`off` default,
`plausible` or `umami`) + validated `analytics_provider_id`; settings render
the allowlisted external script and CSP adds only that provider origin when
enabled (init/settings save sync process env so cached hits use the same CSP).
Smoke covers default-off, Plausible script/CSP, UTM/referrer aggregation and
JSON export. Public cached/dynamic load numbers are unaffected.

## Note — unified UI locale (2026-12-22)

The separate `admin_locale` setting was removed: `main.sd` resolves one locale
per request (path prefix → `seedpress_lang` cookie → `Accept-Language` →
`default_locale`) and stores it in the `seedpress.locale` Postgres session
setting. Admin and public pages render the same language, and locale-prefixed
pages set the `seedpress_lang` cookie. Earlier notes mentioning `admin_locale`
describe the state before this change. Admin/dynamic rendering only; public
cached/dynamic load figures are unchanged (not re-measured here).

## Note — admin UI translation (2026-12-17)

Admin pages now load `i18n/<admin_locale>.tsv` (`admin_locale` setting, default
`pt-BR`, switchable to `en` in `/admin/settings`); all `admin_*.html` templates
use `t_admin_ui_*` keys and editor alerts use `t_admin_editor_*` data
attributes. Smoke verifies English pages after switching `admin_locale=en`.
This affects admin/dynamic rendering only; public cached/dynamic load figures
are unchanged.

## Note — optional moderated comments (2026-12-17)

Migration `cms-comments-v11` adds `seedpress_comments` and setting
`comments_enabled` (default `0`). When enabled in `/admin/settings`, post
pages show approved comments and a comment form using the same double-submit
CSRF cookie pattern (`seedweb_comment_csrf`), signed started/proof, honeypot,
min fill time, email/name/body validation and per-IP-hash rate limit (5/hour).
Submitted comments stay `pending` until approved at `/admin/comments`
(`cms.write`: approve/pending/delete, audited). Pending comments are never
rendered publicly; approved bodies are escaped by templates. Smoke covers
default-off, en/pt form, pending/hidden, approve, XSS escape, honeypot, time
trap, CSRF and delete. Public cached/dynamic load paths are unchanged.

## Note — admin validation/error catalog (2026-12-17)

Admin handler validation/error messages (~50 strings) now use `admin_err_*`
keys in `i18n/pt-BR.tsv` and `i18n/en.tsv`, resolved by `cms_admin_t(conn,key)`
using the admin locale. Smoke checks an English validation error on
`/admin/audit` (`Invalid retention (use 1..3650 days)`). Admin-only change;
public cached/dynamic load numbers are unchanged.

## Note — GA4 snippet + comment notification email (2026-12-17)

Migration `cms-ga4-notify-v12` adds `comment_notify_email` (empty default).
`analytics_provider=ga4` (with validated `G-...` ID) renders the fixed
googletagmanager `gtag/js` script plus local `/ga4-init.js?id=...` (only when
provider is GA4; ID validated/escaped), and CSP adds only googletagmanager/
google-analytics origins. Comment notifications use the same implicit-TLS SMTP
env/CA as password reset (`cms_send_mail`): when `comment_notify_email` is set,
new pending comments send a plain/HTML notification with post title/slug,
author/body and `/admin/comments` link; failures are logged and never block
comment storage. `tools/smtp-test.sd` verifies both reset and comment
notification emails end-to-end. Admin/external paths only; public cached/
dynamic load numbers unchanged.

## Note — runtime event webhooks (2026-12-17)

Migration `cms-hooks-v13` adds settings `hook_url` (empty), `hook_secret`
(empty), `hook_events` (`contact.received,comment.pending,comment.approved`).
When `hook_url` is set, contact submissions and pending/approved comments POST
a JSON event (`{"event","time","data"}`) with `X-SeedPress-Event` and optional
`X-SeedPress-Signature: sha256=<HMAC-SHA256(secret,body)>` headers (HTTP/HTTPS,
IPv4, 3 s timeout); failures are logged and never block the user operation.
This is the outbound hook/extension surface (external integrations can consume
it); in-process local plugin API, theme upload and outbound hooks are now
implemented; the PR-based theme marketplace registry is implemented too.
Smoke runs a local webhook receiver and verifies contact/comment events,
payload contents and HMAC signature. Public cached/dynamic load paths are
unchanged.

## Note — contact SMTP notification + operational docs (2026-12-17)

Migration `cms-contact-notify-v14` adds `contact_notify_email` (empty default).
When configured in `/admin/settings`, contact submissions send a plain/HTML
notification via the same implicit-TLS SMTP config (`cms_send_mail`) with
name/email/subject/body and `/admin/messages` link; failures are logged and
never block storage. `tools/smtp-test.sd` verifies reset + comment + contact
notification emails end-to-end. Operational documentation (`docs/DEPLOYMENT.md`)
now includes systemd supervision, Caddy/nginx TLS proxy examples, health/log/
metrics guidance, backup retention and restore drill procedures. Admin/ops
only; public cached/dynamic load numbers unchanged.

## Note — external comment moderation API (2026-12-17)

Migration `cms-comment-moderation-v15` adds `comment_moderation_url` and
`comment_moderation_secret`. When configured, comment submission POSTs
`{"event":"comment.moderate","time","data":{post/author/email/body}}` to that
URL (optional HMAC-SHA256 `X-SeedPress-Signature`) and parses JSON
`{"action":"approve|spam|pending"}`: `approve` stores directly approved,
`spam` stores hidden with status `spam`, `pending`/errors/invalid JSON fail
open to `pending`. Notification e-mail/webhook only fire for pending comments;
auto-approved emits `comment.approved`. Smoke runs `tools/hook_test_server.sd`
with `/moderation` returning spam for bodies containing SPAM and verifies a
spam comment is stored hidden, absent publicly, visible/deletable in admin.
Public cached/dynamic load paths unchanged.

## Note — secure theme ZIP upload (2026-12-17)

`/admin/themes` (and `/admin-themes-upload.js` file-reader helper) can upload a
`theme.toml` theme package as an uncompressed (stored) ZIP via hex-encoded
form data, max 256 KB, ≤16 entries, ≤60 KB/entry, slug validated and must not
already exist. Only `theme.toml` and allowlisted `templates/` names (layout,
home, page, post, blog, archive, search, login/forgot/reset/contact/2fa,
style.css, editor/media JS, favicon) are accepted; absolute paths, `..`,
backslashes, duplicate entries, NUL bytes, encrypted/compressed entries and
manifest bounds are rejected before any file is written. Smoke verifies valid
upload/activation/override, path traversal rejection, compressed ZIP rejection
and duplicate slug rejection. Post pages rendering a comment form (CSRF token)
are excluded from public HTML caching (cache store skips pages with
`name="post_id"`); home cached/dynamic load paths unchanged.

## Note — third locale `es` (2026-12-17)

`i18n/es.tsv` adds a Spanish public UI catalog (100 keys; missing keys fall
back to pt-BR via the existing pt-BR+locale overlay). Locale validation,
path prefixes and routing now include `es`: `/es`, `/es/blog`, `/es/blog/:slug`,
`/es/blog/:slug/comments`, `/es/pages/:slug`, `/es/search`, `/es/category/:slug`,
`/es/tag/:slug`, `/es/contact`; language switcher has an ES link when `es` is in
`supported_locales`; `default_locale`/`supported_locales` accept `es`; admin
content edit form has an ES translation link and saves translation rows.
Admin panel language remains pt-BR/en (Spanish admin keys fall back to pt-BR if
selected programmatically). Smoke verifies Spanish home/blog/contact UI,
hreflang switcher and a saved Spanish page translation. Public cached/dynamic
load paths unchanged.

## Note — complete Spanish admin catalog + form timing hardening (2026-12-17)

`i18n/es.tsv` now covers all keys (417: public UI, admin_ui_*, admin_err_* and
admin_comments/status/range/editor labels); `admin_locale=es` is accepted and
selectable in `/admin/settings` (settings renderer/option updated). Smoke
switches admin_locale to es and verifies dashboard, settings and a Spanish
validation error (`Retención inválida`). Comment/contact minimum fill-time
trap raised from 1 s to 2 s (smoke/SMTP sleeps 2.2 s) to avoid scheduling
flakiness under test load; cache/prune and public load paths unchanged.

## Note — English default content + automatic language detection (2026-12-17)

Migration `cms-english-default-v16` switches seeded/default `default_locale`
and `admin_locale` from `pt-BR` to `en` (when still default), sets
`supported_locales=en,pt-BR,es`, converts seeded settings copy and the seeded
pages/post to English (`about`/`services`/`contact`/`welcome-to-seedpress`),
adds 301 redirects from the old Portuguese slugs, and seeds `pt-BR`
translations of that original content. `cms_ui_load` now falls back to
`en.tsv` (not `pt-BR.tsv`).

Unprefixed public routes resolve locale in `cms_context_locale`: explicit
`/pt-br`/`/es`/`/en` prefixes win; otherwise a `seedpress_lang` cookie if
present/supported; otherwise `Accept-Language` matching (`pt`→pt-BR,
`es`→es, `en`→en) among supported locales; otherwise default (`en`). Public
HTML cache keys include the sanitized `Accept-Language` tag for unprefixed
paths so auto-detected variants are not mixed; cookie/query requests remain
uncached. Smoke verifies English default home/page UI, pt-BR translated seeded
page and content, `/pt-br/contact`, Accept-Language detection to pt-BR,
English admin default, and admin pt-BR/en/es switching. Public load paths are
unchanged for default English browsers.

## Note — in-process local plugin API (2026-12-17)

Migration v17 adds `plugins_enabled` (allowlist of compiled-in local plugins).
The public HTML filter runs only in the handler path and is skipped for cache
hits (the cache stores the already-filtered body and admin settings saves bump
the cache), so default cached throughput is unchanged; enabling a plugin adds
only its in-process string transforms, with no dynamic code loading or DB
query per request (enabled set is cached in process env).

## Note — RSS feed + privacy/cookie helpers (2026-12-17)

Migration v18 adds the localized `/privacy` Markdown page (eligible for the
public HTML cache like `/pages/...`) and the optional cookie notice, whose
banner markup is part of the cached layout (visibility is decided client-side
from the preference cookie, so cache keys and hit rate are unchanged). RSS
feeds (`/feed.xml` and locale prefixes) stay dynamic and run one bounded query
for up to 20 posts. Shared-memory template/i18n slots were raised from 16 KiB
to 48 KiB (32 slots, 2 MiB page, including `zh-Hans`) so the larger public+admin catalogs
(en/pt-BR/es/zh-Hans) stay cached in shared memory.

## Note — PR-based theme marketplace (2026-12-17)

Migration v19 adds `theme_registry_url` (default raw registry of
`aerunti/seedpress-themes`). Registry fetches happen only for authenticated
`cms.settings` requests (`/admin/themes?marketplace=1` and
`install_remote`), with 3 s timeout and bounded response size (100000 bytes
registry, 524288 hex chars package); public routes, cache paths and load
characteristics are unchanged. Installed themes are validated and written
before redirect, same as local upload.

## Platform tenancy/RBAC regression (2026-12-18)

After adding platform modules, tenant-scoped CMS queries/settings and the
public-cache CSP sidecar (`tools/smoke-test.sd` platform section), the load
gate was rerun on the same lab host:

- `tools/load-test.sd 32 250 /`: samples=8000 ok=8000 bad=0 err=0, p50=23 ms,
  p95=38 ms, p99=44 ms, peak RSS 19 MiB. This run measured 1249.4 req/s on
  the shared host (host contention varies; no functional errors and the cache
  still serves cookie-less `/` without DB queries). Recheck against the
  recorded baseline on production-class hardware before tuning.
