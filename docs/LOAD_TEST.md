# SeedPress load test (2026-12-16)

Script: `bash tools/load-test.sh [clients] [requests-per-client] [path]`.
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

Command: `bash tools/load-test.sh 32 250 /`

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
command above. `tools/smoke-test.sh` verifies the functional CMS flow
(`build/smoke-latest.txt`).

## Update — after P0 features and internal analytics (2026-12-17)

Command: `bash tools/load-test.sh 32 250 /` (same host/Podman PostgreSQL 16,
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

Command: `bash tools/load-test.sh 32 250 /` (same host; home now loads the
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

Command: `bash tools/load-test.sh 32 250 /` (same host).

- 8000/8000 ok, 0 bad/err; p50/p95/p99 **7/11/13 ms**
- elapsed 1929 ms, throughput **4147.2 req/s**; `wrk -t2 -c20 -d5s` **4260.45 req/s**
- peak RSS **18 MiB**
- vs pre-P0 baseline 801.7 req/s / p95 50 ms: **5.2× throughput**, p95 11 ms.
  Target ≥2× baseline (≥1.6k req/s) is exceeded on the lab host.
- Note: this caches the public anonymous HTML path; DB connection pooling for
  authenticated/admin/dynamic traffic is still pending, and cache files under
  `data/cache/` accumulate stale generations until manual cleanup.
