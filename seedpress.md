---
name: seedpress
description: Practical guide for AI agents working on SeedPress (Seed + SeedWeb CMS): architecture, data model, routes/RBAC, admin/WYSIWYG Markdown flow, customization, build/migrate/bootstrap/tests, and security rules.
---

# SeedPress AI agent skill

SeedPress is a basic CMS built on Seed + SeedWeb: an institutional site
template (predefined briefing/layout), pages and blog posts stored in
PostgreSQL as Markdown, an authenticated admin with RBAC, and theme settings.
It is an MVP/adaptable starting point, not a hardened product release.

Read this file, `docs/PRD.md` (product priorities), `docs/SPECS.md`
(technical target contracts), `docs/ROADMAP.md` (sequence/gates) and
`docs/SECURITY.md` before changing code. Read `docs/ADMIN.md` for
account/bootstrap procedures and `docs/CODEMAP.md` for the file/route map.

## Project layout

- `src/main.sd` — server entry point (from SeedWeb generated starter): applies
  identity + CMS migrations, opens one DB connection per request, loads
  session/permissions, resolves routes via `WebModuleRegistry`, dispatches
  handlers to `cms_handle`, writes responses with security headers.
- `src/modules/cms.sd` — CMS module:
  - `cms_module_register`: module `cms` (depends on `identity`); permissions
    `cms.read`, `cms.write`, `cms.settings`; public + admin routes.
  - `cms_migrations_register`: migration `cms-initial` (version 1) creating
    `seedpress_pages`, `seedpress_posts`, `seedpress_settings` and seeding the
    default briefing content. Never edit applied migration SQL; add version 2+.
  - `cms_markdown_html`: safe server-side Markdown → HTML renderer.
  - `cms_handle`: public page rendering + admin CRUD/settings handlers.
- `src/modules/identity.sd` — `/login` GET/POST, `/logout` POST, optional OIDC
  routes from config.
- `src/modules/operations.sd` — `/health/live`, `/health/ready`.
- `templates/` — customizable application source:
  - `layout.html` (contains `<!--CONTENT-->`), `home.html`, `page.html`,
    `post.html` (`<!--BODY-->` marker), `blog.html`, `login.html`.
  - `admin_dashboard.html`, `admin_page_form.html`, `admin_post_form.html`,
    `admin_settings.html`, `admin_editor.js`, `style.css`.
- `tools/` — `build.sh`, `migrate.sh`, `auth-bootstrap.sh`, `auth-server.sh`,
  `smoke-test.sh`, `load-test.sh`, `load_client.sd`, config loader.
- `examples/auth_server/bootstrap.sd` — creates users and roles
  (`admin`/`editor`), enforces password length 12..1024 bytes.
- `src/<package>/` — vendored SeedWeb/seed-libs packages (`seed.lock`,
  `VENDORED`). Do not make application changes there; put reusable changes in
  seed-libs/seed-web first and re-vendor.

## Data model

- `seedpress_pages`: `id`, unique `slug`, `title`, `body` (Markdown),
  `published` (0/1), `created_at`, `updated_at`.
- `seedpress_posts`: `id`, unique `slug`, `title`, `excerpt`, `body`
  (Markdown), `published`, `created_at`, `updated_at`.
- `seedpress_settings`: `key` PK, `value`; keys: `site_name`, `tagline`,
  `theme_color` (`#RRGGBB`), `hero_title`, `hero_text`, `footer_text`,
  `blog_title`.

Slugs: lowercase `a-z`, `0-9`, hyphen; max 80; no leading/trailing hyphen.
Limits in `cms.sd`: title 200 bytes, excerpt 500, body 100000, setting 500.
All SQL data operations use `pgf_run` with `$n` parameters; never interpolate
request data into SQL.

## Routes and permissions

| Route | Handler | Permission |
|---|---|---|
| `GET /`, `/blog`, `/blog/:slug`, `/pages/:slug`, `/style.css`, `/admin-editor.js` | public CMS | none |
| `GET /admin` | dashboard | `cms.read` |
| `GET /admin/pages/new`, `/admin/pages/edit`, `POST /admin/pages` | page CRUD | `cms.write` |
| `GET /admin/posts/new`, `/admin/posts/edit`, `POST /admin/posts` | post CRUD | `cms.write` |
| `GET/POST /admin/settings` | settings | `cms.settings` |
| `GET/POST /login`, `POST /logout` | identity | public / signed-in + CSRF |
| `GET /health/live`, `/health/ready` | operations | none |

Roles created by bootstrap: `admin` = read + write + settings; `editor` = read
+ write (denied settings with 403). Unauthenticated access to a protected route
redirects `303` to `/login`. Admin POST handlers validate:
- registry permission (via `WebModuleRegistry`),
- signed-in session (loaded from DB per request),
- `application/x-www-form-urlencoded` content type,
- session CSRF token in the `seedweb_csrf` cookie matching `csrf_hash`,
- submitted `csrf` form field matching `csrf_hash`.

## Content editing (WYSIWYG → Markdown → HTML)

1. Admin form includes `templates/admin_editor.js`, a dependency-free
   `contenteditable` WYSIWYG toolbar (B, I, H2, H3, paragraph, lists, quote,
   link, clear).
2. JS renders Markdown to safe DOM nodes on load and serializes edited HTML
   back to Markdown in hidden `textarea#body-input[name=body]`.
3. Server stores the raw Markdown in `seedpress_pages.body` /
   `seedpress_posts.body` (never HTML).
4. Public page/post handlers call `cms_markdown_html(body)` which escapes all
   literal text and link labels, allows only `http://`, `https://`, `mailto:`,
   `/` and `#` URLs with no quotes/angle brackets/spaces, and emits a small
   Markdown subset: `#`..`####` headings, `**bold**`, `*italic*`, inline
   `` `code` ``, `[label](url)`, `- `/`* ` and `1. ` lists, `> ` blockquotes,
   `---`/`***` rules, fenced code blocks, paragraphs/`<br>`.
   Raw HTML is never passed through.

## Build, run, test

```sh
# PostgreSQL configured in config/identity.env; use ~/.pgpass (0600) for wrappers
bash tools/build.sh          # seed_project verify/check/build + bootstrap/link helpers
bash tools/migrate.sh        # applies identity + cms migration/seed
read -s PW; printf '%s\n' "$PW" | \
  bash tools/auth-bootstrap.sh admin@example.test Admin admin
bash tools/auth-server.sh    # default http://127.0.0.1:8081
bash tools/smoke-test.sh     # disposable PostgreSQL; full functional/security flow
bash tools/load-test.sh 32 250 /   # throughput/latency to DB-backed home
```

Password for `auth-bootstrap.sh` must be 12..1024 bytes read from stdin (never
pass on argv). Editable area/demo URLs: `/`, `/pages/:slug`, `/blog`,
`/blog/:slug`, `/login`, `/admin`, `/admin/settings`.

## Customization

- Brand/theme settings: `/admin/settings` (stored in DB) — site name, tagline,
  `#RRGGBB` theme color, hero title/text, footer, blog title.
- Templates/CSS: edit files in `templates/`; `layout.html` inserts content at
  `<!--CONTENT-->`; `page.html`/`post.html` insert rendered Markdown at
  `<!--BODY-->`. Templates are trusted source; dynamic values are escaped by
  `web_template`. Never put untrusted input into template source or bypass
  `web_template`.
- Seed briefing content is in the `cms-initial` migration inserts in
  `src/modules/cms.sd`; for existing deployments add a new migration version
  instead of editing applied SQL.

## Security invariants (do not weaken)

- Keep all CMS/admin routes registered with their permissions and keep
  `cms_handle`'s `signed_in` check.
- Every state-changing admin/login/logout POST must keep form content-type and
  CSRF validation; keep `SameSite=Lax`, `HttpOnly` cookies and `Secure` when
  `COOKIE_SECURE=true`.
- Keep `http_header_add` security headers in `main.sd` (nosniff, `DENY` frame,
  Referrer-Policy, CSP, `Cache-Control: no-store`).
- Keep Markdown output escaped and URL allowlist strict; do not add raw HTML
  passthrough or `innerHTML` with user content in JS.
- Production: serve behind TLS reverse proxy with `COOKIE_SECURE=true` and
  explicit `TRUSTED_PROXIES`; never commit `config/identity.env` or `.pgpass`;
  rotate the demo accounts/passwords from this repository's demo run.
- No external security audit has been performed yet; SeedPress uses vendored
  SeedWeb/seed-libs code. Follow `docs/SECURITY.md` for open risks.

## Known limitations

No media/image upload, comments, deletion, revisions, user-management/role UI,
audit log, per-page translations, cache/pooling. Markdown subset only (no raw
HTML, tables, images, footnotes). Public reads hit PostgreSQL per request and
open one DB connection per request (measured ~0.8k req/s on the lab host).
