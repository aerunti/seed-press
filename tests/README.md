# Application tests

seed_web_test.sd demonstrates route validation, query-string handling,
authorization, and module dependency checks. Extend it with application-specific
cases and disposable HTTP or database integration coverage as needed.

`platform_test.sd` (run through `tools/platform-test.sd` against disposable
PostgreSQL with a non-superuser runtime role) covers the platform tenancy
matrix: default tenant/module state, tenant creation, role/member scoping,
resource grants/expiry/revocation, sibling-resource denial, inactive users,
tenant cookie fail-closed, route/navigation module gating, tenant-aware audit
rows and PostgreSQL RLS/CMS isolation.

`tools/dns-test.sd` is the end-to-end DNS module gate: disposable PostgreSQL,
real `seed-dns/src/dns_auth.sd` compiled with workers=2 and file backend,
SeedPress server with DNS control env, platform tenant/module UI, zone
metadata registration, RRset add/replace/delete served and persisted by
dns-auth, cache clear, DNSSEC metadata, scoped viewer/editor grants with
shared read/write and sibling denial, and module disable preserving metadata.

Phase 6 coverage: `tests/platform_test.sd` covers default/overridden quotas,
global `max_tenants`, member/invite/accept quota checks, invitation
create/accept/revoke/expiry/replay, fixed-window rate limit, and per-tenant
audit prune isolation. `tools/smoke-test.sd` covers quota/invite UI, CSRF
acceptance, one-time hash storage and audit; `tools/dns-test.sd` covers DNS
zone/record quotas and 429 rate limiting; `tools/backup-drill.sd` verifies
multi-tenant volume restore.

`tools/s3-media-test.sd` is the S3 media gate: real MinIO (loopback) +
disposable PostgreSQL + SeedPress server in `SEEDPRESS_MEDIA_STORAGE=s3`;
verifies PNG/PDF upload/serve/delete through `/admin/media` and `/media/:name`,
objects stored under the configured prefix and not `MEDIA_DIR`, and S3
backup/restore re-uploading objects. `tools/backup-drill.sd` remains the local
multi-tenant backup/restore gate.

The 2026-12-18 fix round adds smoke checks for tenant analytics file split,
tenant theme directory isolation, shared-page media inlining, tenant-admin
denial on global `/admin/users`, and cache invalidation when `cms` is disabled;
`seed-dns/tests/integration.sd` covers the DNS control API guards (offline
signed zone, apex NS, SOA, malformed JSON, CNAME conflict).


`tools/content-test.sd` + `tests/content_test.sd` is the generic content gate
(also exercises `tools/content-review.sd` list/packet/record and real HTTP
public routes/asset redirect/certificate/disabled-module 404):
disposable PostgreSQL with a non-superuser runtime role (FORCE RLS), a loopback
fake S3 server configured through the `SEEDPRESS_S3_*` env contract, and direct
handler/route coverage for the `content` core (asset store/lookup/presigned GET
redirect/review gate), `library` (item/chapter/S3 asset, presigned PUT + complete upload,
multipart init/part URL/part complete/complete/abort/attach, review-blocked
and approved publish, public pages/download metric), `lms` (course/lesson/quiz,
S3 lesson media + presigned PUT/complete and attach, free certificate PDF in S3
with verify/revoke, enrollment, progress, quiz score), the `docs` generic
module (route permission gating, CSRF denial, draft hidden → publish blocked
until all four locales exist → group publish → public Markdown, `zh-Hans`
page/legacy redirect and RLS isolation) and cross-tenant isolation.

The seed-lang.com portal MVP gate lives in the project:
`seed-apps/seed-lang.com/tools/portal-test.sd` (run from the workspace root or
any directory below it). It starts disposable PostgreSQL, applies SeedPress
migrations, imports legacy `site/content` strictly (all four locale sources,
without `legacy-fallback`) through `seed-lang.com/tools/seed-lang-import.sd`
(twice for idempotency), starts the real SeedPress server with
`SEEDPRESS_THEMES_DIR` pointing at the Seed theme package, and checks
home/theme CSS, install/releases/showcase/community/privacy/blog pages with
localized bodies, all four locales (`en`/`pt-BR`/`es`/`zh-Hans`) for
theme/home/pages/docs, `/docs` + `/docs/0.x/:slug`, legacy 301 redirects,
sitemap docs/pages/translations, robots/feed and admin auth redirect. The
SeedPress smoke gate checks admin UI translation in `en`, `pt-BR`, `es` and
`zh-Hans` (dashboard, settings, analytics, themes, page form and validation
errors, including the `zh-Hans` admin locale selector). See
`seed-apps/seed-lang.com/docs/SPECS.md`.

`tools/s3-endpoint-test.sd` is the optional real S3-compatible endpoint gate
(not default CI). Source/export a dedicated-bucket env outside the repo
(`SEEDPRESS_MEDIA_STORAGE=s3`, `SEEDPRESS_S3_ENDPOINT`, `_REGION`, `_BUCKET`,
`_ACCESS_KEY`, `_SECRET_KEY`, `_TLS=1`, `_PATH_STYLE=1`, `_CA_FILE=<root PEM>`,
`_PREFIX=tests/`) and run it. It writes only under `<prefix>/run-<epoch-ms>-<pid>/`,
validates TLS, PUT/GET/HEAD/Range/List, content presigned PUT/GET, multipart
part upload via signed client + presigned UploadPart URL, complete/hash,
abort, wrong-credential rejection, and deletes its objects on success/failure.
A live VersityGW 1.11.0 endpoint passed with a dedicated `user` role bucket and
ISRG Root X1 CA anchor; keep credentials out of git and never reuse root/app
keys.
