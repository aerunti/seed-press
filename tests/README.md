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
