# SeedPress platform plan: optional modules, tenant isolation and scoped RBAC

Status: implemented Phases 0–6 on 2026-12-18 (`src/modules/platform.sd`,
tenant columns/guards in `src/modules/cms.sd`, `/admin/platform`,
`/shared/cms/page/:id`, `src/modules/dns.sd`, dns-auth loopback control API,
`tests/platform_test.sd`, `tools/platform-test.sd`, `tools/dns-test.sd`).
Phase 6 code/tests landed (per-tenant quotas + rate limit, invitation flow,
audit retention isolation, multi-tenant backup volume drill, SQLite/LMDB
control API coverage); **external security audit is a manual user-approval
gate** before any stable release.
Implementation notes: module gating is enforced from the app-side platform
module without editing vendored packages; CMS tenant isolation uses mandatory
explicit `tenant_id` predicates plus PostgreSQL FORCE RLS as defense-in-depth
(so both superuser and non-superuser runtime roles isolate); CMS settings,
themes, plugins, analytics CSP and template selection are tenant-scoped; the
default system roles are `admin`, `editor` and `viewer` (`viewer` has
`cms.read`).
Scope: evolve SeedPress from a single-site CMS into a modular platform
(ERP-style base) that supports both:

1. **Tenant isolation** — each tenant has its own data/module boundary;
2. **Scoped multi-tenant RBAC** — users from other organizations
   (suppliers, customers, partners) can access explicitly shared resources
   in another tenant without becoming unrestricted members of it.

The existing CMS becomes the first optional module; DNS management is the
first business module and remains a control plane for the separate
`dns-auth`/`dns-rec`/`dns-dist` processes.

## 1. Current baseline

- `WebModuleRegistry` (`src/web_framework/src/web_framework.sd`) validates
  module dependencies and registers permissions, routes, handlers and
  navigation globally.
- `src/main.sd` compiles `identity`, `operations`, `cms` and `plugins`
  directly and resolves routes against the global registry.
- `web_modules_postgres_libpq_migrate` applies forward-only migrations in
  module dependency order; `cms` owns all CMS tables and migrations.
- `web_auth` provides local password login (Argon2id), sessions, CSRF,
  rate limiting, OIDC, TOTP and global `admin`/`editor` roles.
- `src/modules/plugins.sd` is an in-process event/filter hook API, not a
  route/migration module mechanism.
- `web_auth_oidc`'s `tenant_id` is an IdP claim (e.g. Entra tenant), not
  application tenancy.
- All CMS tables, settings, caches, audit rows and content are global and
  have no `tenant_id`; `seedpress_pages/posts` slugs are globally unique.
- `docs/PRD.md` explicitly lists multisite and memberships as later/out of
  the current 0.1/0.2 scope.

## 2. Decisions and non-goals

- **Compile-time modules, runtime enablement.** A module is compiled into
  the SeedPress binary and registered at startup; "optional" means it can
  be enabled/disabled by configuration and per tenant. Dynamic `.so`
  loading, uploadable server modules and marketplace execution are out of
  scope.
- **Tenant scope exists from day one.** All tenant-owned tables have a
  non-null `tenant_id`; single-tenant deployments use a seeded default
  tenant (id 1). Multi-tenancy is not bolted on after data exists.
- **Tenant isolation and scoped RBAC are separate layers.** A `WHERE
  tenant_id = ...` filter alone is insufficient: authorization must also
  answer whether the actor has a permission on the specific resource,
  including cross-tenant grants.
- **Global identity, scoped membership.** A user is a global identity and
  can belong to multiple tenants with different roles, plus hold resource
  grants from other tenants.
- **No duplicate DNS source of truth.** The DNS module manages metadata,
  permissions and UI; records live in the `dns-auth` backend or are changed
  through a loopback control API/RFC 2136 path. The module never maintains
  an unsynchronized shadow record store.
- **Generic primitives go upstream first.** Changes to `web_framework`/
  `web_auth` live in `seed-libs`/`seed-web` and are re-vendored; do not edit
  `src/<package>/` vendored copies directly. SeedPress-specific policy stays
  in `src/modules/`.
- **No PostgreSQL RLS as the first mechanism.** Enforce tenant scoping with
  central helpers, mandatory predicates and tests; FORCE RLS is added as
  defense-in-depth (CMS queries carry explicit tenant predicates as well).
- **No new `.sh`/`.py` scripts.** Tools/tests use Seed `.sd` scripts under
  `tools/`/`tests/` and `testkit`.

## 3. Target architecture

### 3.1 Kernel (mandatory)

- Identity/auth: users, local login, sessions, CSRF, rate limit, password
  reset, optional OIDC.
- Authorization engine: `authz_can(actor, permission, resource)` with
  tenant, module, role and grant evaluation.
- Tenant context: default tenant in single mode; active tenant resolution
  in multi mode.
- Module registry/lifecycle: compile-time manifests, dependency ordering,
  permissions, routes, navigation, migrations, settings and hooks.
- Audit, i18n, templates, health/readiness and request middleware.
- Shared UI shell (navigation filtered by enabled modules and effective
  permissions).

### 3.2 Optional platform capabilities

- `multitenancy` (feature module/UI): create tenants, memberships,
  invitations, tenant switching, external/guest memberships and resource
  grants. The kernel tenant context exists even when this module is off.
- `oidc`: external identity provider login (already optional).
- `cms`: pages, posts, media, menus, translations, themes, comments,
  analytics, contact forms, import/export. Extracted from core into an
  optional module.
- `dns`: zones/hosts/records management, DNSSEC metadata, TSIG/ACL
  references and audit, backed by `dns-auth`.
- Later business modules (CRM, billing, inventory, etc.) follow the same
  contract.

### 3.3 Separate data plane

`dns-auth`, `dns-rec` and `dns-dist` remain separate processes. The `dns`
module is the authenticated control plane; it talks to `dns-auth` over a
loopback control API (recommended) or RFC 2136 with a dedicated TSIG key.
It does not serve DNS queries itself.

## 4. Tenancy and scoped RBAC data model

Core schema (proposed; names follow existing `seedpress_`/`seedweb_`
prefixes):

```text
seedpress_tenants
  id, slug UNIQUE, name, kind, status, created_at, updated_at

seedpress_tenant_members
  tenant_id, user_id, role_key, member_kind (internal|external|guest),
  status, created_at, invited_by, UNIQUE(tenant_id, user_id)

seedpress_tenant_modules
  tenant_id, module_key, enabled, config, enabled_at, enabled_by,
  UNIQUE(tenant_id, module_key)

seedpress_resource_grants
  id, owner_tenant_id, resource_type, resource_id,
  grantee_tenant_id NULL, grantee_user_id NULL,
  role_key, expires_at NULL, created_by, created_at
  CHECK (grantee_tenant_id IS NOT NULL OR grantee_user_id IS NOT NULL)

seedpress_audit_log (extended)
  tenant_id, actor_user_id, actor_tenant_id, resource_tenant_id,
  action, target_type, target_id, detail, created_at
```

- Tenant-owned module tables include `tenant_id BIGINT NOT NULL` and
  indexes beginning with `tenant_id` (for example
  `UNIQUE(tenant_id, slug)` for CMS pages/posts).
- Keep system roles (`admin`, `editor`, `viewer`, `supplier`, `customer`
  etc.) backed by the existing permission tables initially; assignments are
  scoped via `seedpress_tenant_members`/`resource_grants`. Tenant-defined
  custom roles can be added after the base model works.
- Effective permission check order:
  1. authenticated active user;
  2. active tenant context accessible via membership or a valid grant;
  3. requested module enabled for the owning tenant;
  4. role permission present in the relevant scope;
  5. resource grant (if cross-tenant or resource-scoped) valid and not
     expired;
  6. row/resource owner tenant check; no lookup by bare id without tenant
     or grant verification.
- A single user can have: home tenant membership(s), external/guest
  membership in customer/supplier tenant, and narrow resource grants. A
  grant does not expose the owner tenant's other resources.
- Audit every cross-tenant action with both actor tenant and resource owner
  tenant.

### 4.1 Deployment modes

- **Single-tenant default:** one default tenant (id 1), local auth; no
  tenant switcher; `multitenancy` UI disabled.
- **Shared multi-tenant:** one instance/database with several tenants,
  tenant resolution from session/subdomain/host, memberships and grants.
- **Dedicated/isolated instance:** same code with one tenant per
  database/instance for high-isolation deployments; cross-company access
  uses invitations/grants or federated identity as configured.

## 5. Module contract and lifecycle

Each module registers a manifest-like descriptor (extend
`WebModuleRegistry` or add an adjacent module metadata registry):

```text
module_key, version, optional, tenant_scoped,
dependencies, permissions, resource_types,
routes (method, path, handler, permission),
navigation, migrations, settings_schema, hooks/events
```

Lifecycle:

1. **Available/compiled:** source included and validated at startup.
2. **Installed/enabled globally:** admitted by process config and required
   migrations applied in dependency order. Migrations are global,
   forward-only and immutable once applied.
3. **Enabled per tenant:** row in `seedpress_tenant_modules`; routes,
   navigation, jobs, hooks and UI are filtered by active tenant's enabled
   modules. Enabling provisions idempotent tenant settings/rows;
   disabling hides routes/nav and stops jobs while preserving data.
4. **Dependencies:** a module cannot be enabled for a tenant unless its
   required modules are enabled there; validation returns an ordered list.

Implementation changes:

- Extend route resolution so a route is authorized only when its owning
  module is enabled for the resource/active tenant and the scoped
  permission check passes.
- Filter navigation using the same rule.
- Add tenant context to request/job/event payloads; hooks receive tenant id
  and resource owner id.
- Add `authz_can` / `authz_require` APIs; handlers must stop using only
  `web_framework_has_permission(granted, required)` because granted
  permissions now depend on tenant/module/resource.
- Public/global routes (health, login, static assets, public CMS pages)
  must declare their tenancy policy explicitly.
- Cache keys for any tenant-scoped content include `tenant_id` (and host if
  domain routing is used); shared template/i18n slots remain safe only for
  non-tenant data, otherwise namespace by tenant.

## 6. DNS module (first crossing business module)

- Permissions: `dns.zone.read`, `dns.zone.write`, `dns.record.read`,
  `dns.record.write`, `dns.dnssec.manage`, `dns.keys.manage`.
- Resource types: `dns.zone` and optionally `dns.record`; grants allow a
  supplier/customer user or tenant to read/write only specific zones or
  hosts.
- Zone metadata table (`tenant_id`, origin, backend reference/kind, serial,
  DNSSEC flags, status, timestamps) plus record operations delegated to
  `dns-auth`.
- Control boundary: add a loopback authenticated API in `dns-auth` (list
  zones, list records, add/replace/delete RRset, clear packet cache,
  persist/reload workers) OR use RFC 2136 with a per-tenant TSIG key for
  writes and a read API/AXFR for listing. Decide the API contract before
  UI work; no shadow PostgreSQL record table without sync.
- UI: tenant workspace `/app/dns` (or equivalent) lists tenant zones and
  hosts; admins create/edit/delete records, configure DNSSEC/TSIG metadata,
  see audit; external grants show a restricted "shared with me" view.
- DynDNS2 HTTP can later be a thin module endpoint translating account
  tokens to a scoped zone update grant; not part of the first module cut.

## 7. Phased delivery plan

### Phase 0 — Decisions and baseline gates (small) [done]
- Record this plan in docs/SPECS/PRD/ROADMAP and decide:
  - system role keys and supported external roles;
  - control API vs RFC 2136-only for the first DNS module;
  - URL layout (`/admin` CMS compatibility vs `/app/<module>`).
- Run current gates: `seed tools/smoke-test.sd`, `seed tools/load-test.sd`
  (if public routes change), `seed tools/backup-drill.sd` only after
  schema/backup changes.
- Deliverable: agreed contract + unchanged baseline green.

### Phase 1 — Tenant/authz foundation [done]
- Add migrations for `seedpress_tenants` (default tenant 1),
  `seedpress_tenant_members`, `seedpress_tenant_modules`,
  `seedpress_resource_grants`, audit tenant columns.
- Implement central tenant context + `authz_can(actor, permission,
  resource)` with single-tenant default; existing global roles map to the
  default tenant.
- Add tests for default tenant, membership, cross-tenant denial, grant
  allow/deny and expiry/revocation.
- Gate: existing smoke/backup tests pass unchanged in single-tenant mode.

### Phase 2 — Module metadata and optional activation [done]
- Extend `WebModuleRegistry` upstream (`seed-libs`/SeedWeb) with optional/
  tenant-scoped metadata, module enablement checks and navigation/route
  filtering; re-vendor.
- Add per-tenant module enable/disable service and dependency validation.
- Introduce a tiny test module to prove disabled routes/navigation/jobs
  disappear and enabling provisions data idempotently.
- Gate: module tests + existing smoke.

### Phase 3 — Extract CMS as optional module [done]
- Add `tenant_id` migrations for CMS tables (default tenant for existing
  rows; change unique constraints to include tenant).
- Move CMS registration/migrations/settings/URLs behind `cms` module;
  keep `/admin` and public site behavior when CMS is enabled for the
  tenant.
- Make tenant-scoped caches safe; verify public cache/redirects/audit.
- Gate: `smoke-test.sd`, `backup-drill.sd`, `smtp-test.sd` and admin
  flows pass; disabling `cms` for a tenant hides its routes/nav while
  preserving data.

### Phase 4 — Multi-tenant workspace and cross-tenant RBAC UI [done]
- Add tenant create/select/invite/switch, external/guest membership,
  resource grants UI/API and audit; OIDC identity maps to global user +
  memberships.
- Add "shared with me" views/grants per module; test supplier/customer
  scenario with two tenants and direct-id attempts.
- Gate: cross-tenant isolation matrix (list, direct id, mutation, grant
  expiry, module disable) green; no cross-tenant cache leaks.

### Phase 5 — DNS module [done]
- Build/agree `dns-auth` loopback control API (or RFC 2136 + read path).
- Implement DNS module metadata, routes, permissions, UI, audit and
  per-tenant activation; wire DNSSEC/TSIG metadata.
- Integration tests with real `dns-auth`: create zone, update host,
  list records, revoke grant, disable module, worker/persistence reload,
  external user limited to one zone.
- Gate: platform tests + DNS integration; no shadow state divergence.

### Phase 6 — Hardening and operations [implemented; external audit manual gate]
- Per-tenant quotas/rate limits, audit retention, backup/restore of
  multi-tenant data, load test with tenant filtering.
- Security review focused on authorization bypass/IDOR, cross-tenant
  cache/session confusion and external portal permissions.
- Update README, AGENTS, seedpress.md, PRD, SPECS, CODEMAP, SECURITY,
  ROADMAP.

## 7.1 Implemented surfaces (2026-12-18)

- `src/modules/platform.sd`: module/permission/route registration, platform
  migrations v1 (`platform-tenancy-membership`) and v2
  (`platform-audit-tenant-defaults`), tenant create/list/accessible,
  memberships, module activation, resource grants, `platform_authz_can`,
  tenant-aware audit, tenant cookie resolution, route/nav module gating and
  `/admin/platform` control UI.
- `src/modules/cms.sd`: v20 `cms-tenant-rls-v20` adds `tenant_id`, composite
  tenant unique indexes, tenant-scoped settings PK, `seedpress_tenant_id()`
  helper and FORCE RLS policies; explicit tenant predicates on CMS SQL;
  per-tenant theme/templates/plugins/analytics CSP/template cache behavior.
- `tests/platform_test.sd` + `tools/platform-test.sd`: disposable PostgreSQL
  with non-superuser runtime role covering default tenant, module activation,
  route/nav gating, memberships, grants/expiry/revocation, denied sibling
  resources, cookie fail-closed, inactive user denial and tenant audit.
- `tools/smoke-test.sd`: existing CMS/security regression plus platform UI,
  tenant isolation across CMS pages (including superuser DB role), module
  disable/enable preserving data, grants UI and `/shared/cms/page/:id` grant
  access/revocation.
- `src/modules/dns.sd` + `tools/dns-test.sd`: Phase 5 DNS module/control API
  (see below); `seed-dns` `dns-auth` control API documented in
  `seed-apps/seed-dns/docs/SPECS.md` and RUNBOOK.
- Phase 6: quotas/rate limits, invitation flow, tenant-scoped audit retention,
  multi-tenant volume backup drill and SQLite/LMDB control API tests are
  implemented; external security audit remains a manual owner/user gate.

## 8. Test matrix and gates

- **Isolation:** tenant A cannot list/read/update tenant B resources; a
  resource fetched by id is checked against owner tenant/grants.
- **External RBAC:** supplier user from tenant B with a grant on one
  customer zone sees only that zone and permitted actions; revocation/
  expiry denies; no implicit membership escalation.
- **Modules:** disabled module has no route/nav/job/event execution;
  dependency failure prevents enablement; disabling preserves data;
  enabling is idempotent.
- **Existing CMS:** single-tenant regression (`smoke-test`, backup/smtp
  as applicable; load test if public path/cache changes).
- **DNS:** record CRUD reaches `dns-auth`, cache/workers refresh,
  permissions and audit enforced, external zone grant scoped.
- **Security:** CSRF, session, rate limit and parameterized SQL rules
  remain mandatory for every new route; no raw HTML/tenant data in shared
  cache slots.

## 9. Risks and open decisions

- **Tenant leakage via bare ids/queries** is the highest risk; central
  authorization/query helpers and cross-tenant tests are mandatory.
- **CMS extraction is invasive** (routes, migrations, public cache,
  settings); do it incrementally with tenant_id + module gate first.
- **`web_framework`/`web_auth` are vendored**; upstream changes and
  re-vendoring must be planned, not patched in `src/<package>/`.
- **Control-plane boundary for DNS** must be decided before UI work to
  avoid a duplicate record store.
- **Compile-time optionality** limits true third-party module loading;
  if dynamic modules are ever required, treat as a separate architecture
  project.
- **External users and single-tenant mode:** cross-company access in a
  dedicated single-tenant instance requires explicit identity federation
  or invitation/grant flow; document deployment options.
