# SeedPress

SeedPress is a basic CMS built on Seed + SeedWeb: an institutional site
template with predefined layout/content (a briefing), a blog, pages, local
authentication with RBAC, and per-site theme settings. All articles, pages and
settings are stored in PostgreSQL. It is meant as a starting point for users to
adapt — edit the templates and settings, keep or replace the seeded content.

Status: MVP, experimental (`0.1.0`). Linux x86-64, PostgreSQL, loopback HTTP
behind a TLS reverse proxy.

## Features

- **Public institutional site** with configurable branding: `/` home, `/pages/:slug`
  pages, `/blog` and `/blog/:slug` posts, `/style.css`.
- **Database content**: `seedpress_pages`, `seedpress_posts`,
  `seedpress_settings`; migrations create the schema and seed default content
  (`Sobre`, `Servicos`, `Contato`, one welcome post and default settings).
- **Admin panel** (`/admin`): list pages/posts, create/edit pages and posts,
  draft/published checkbox, and edit site settings (site name, tagline, theme
  `#RRGGBB` color, hero title/text, footer text, blog title). The content field
  is a dependency-free **WYSIWYG editor** (`templates/admin_editor.js`) that
  converts the edited HTML to **Markdown stored in the database**; public pages
  render that Markdown safely server-side (headings, bold/italic, links, inline
  code, lists, quotes and fenced code; all text/URLs escaped/validated).
- **Auth + RBAC** from SeedWeb: local password login (`Argon2id`), revocable
  sessions, CSRF protection, optional OIDC from the generated starter, and
  permission-gated routes:
  - `admin` role: `cms.read`, `cms.write`, `cms.settings`
  - `editor` role: `cms.read`, `cms.write` (cannot change settings)
- **Customizable template files** under `templates/` (layout, home, page,
  blog, post, admin views) and `templates/style.css`. Theme settings apply to
  the layout without code changes.
- **Load and smoke tests** (`tools/load-test.sh`, `tools/smoke-test.sh`) with a
  disposable PostgreSQL container.

## Quick start

PostgreSQL must be reachable with the settings in `config/identity.env`
(defaults: `127.0.0.1:5432`, database `seedpress`, user `seedpress`). The
wrappers expect no password in `PG_CONNINFO`; put credentials in the service
account `.pgpass` (mode `0600`):

```text
127.0.0.1:5432:seedpress:seedpress:YOUR_PASSWORD
```

Build, migrate, bootstrap an account, and start the server:

```sh
# optional: point to your Seed checkout if not at ../../seed-lang
# export SEED_LANG=/path/to/seed-lang
bash tools/build.sh
bash tools/migrate.sh

read -rs -p "Senha do admin: " SEEDPRESS_ADMIN_PASSWORD; echo
# a senha deve ter 12..1024 bytes
printf '%s\n' "$SEEDPRESS_ADMIN_PASSWORD" | \
  bash tools/auth-bootstrap.sh admin@example.test Admin admin
unset SEEDPRESS_ADMIN_PASSWORD
# optional second role: ... editor@example.test Editor editor

bash tools/auth-server.sh
```

Open `http://127.0.0.1:8081/`: public home; `/admin` redirects guests to
`/login`; after sign-in `/admin` is the CMS panel. The optional `editor` role can edit pages/posts but receives `403`
on `/admin/settings` and settings POSTs. Edit `config/identity.env` for port,
database, cookie secure flag, trusted proxy, limits and OIDC.

## Customization

- **Brand/settings** via `/admin/settings` (stored in `seedpress_settings`):
  site name, tagline, theme color, hero, footer, blog title.
- **Layout/templates** in `templates/` — trusted application source; dynamic
  values are escaped by `web_template`. `layout.html` contains
  `<!--CONTENT-->` where page content is inserted; public templates are
  `home.html`, `page.html`, `blog.html`, `post.html`, admin templates
  `admin_dashboard.html`, `admin_page_form.html`, `admin_post_form.html`,
  `admin_settings.html`, `admin_editor.js`, and `style.css`.
- **Content** in `/admin`: pages and posts are stored as Markdown in PostgreSQL
  and seeded with the default briefing content; update the initial seed
  statements in `src/modules/cms.sd` if you want different defaults for a new
  deployment. The public Markdown renderer lives in `src/modules/cms.sd` and
  never passes raw HTML through.

## Project map

- `src/modules/cms.sd` — CMS schema migration + seed, public rendering,
  admin forms, WYSIWYG/Markdown support, safe Markdown rendering, CSRF
  validation, settings, slug/theme validation.
- `src/modules/identity.sd` — local login/logout routes (optional OIDC routes
  when configured).
- `src/modules/operations.sd` — `/health/live` and `/health/ready`.
- `src/main.sd` — server loop, session/permission loading, route registry,
  migrations, worker pool (32 request workers).
- `templates/` — customizable public/admin HTML templates and CSS.
- `examples/auth_server/bootstrap.sd` — account bootstrap helper (roles
  `admin`/`editor`); `tools/` — build/migrate/bootstrap/server/smoke/load scripts.
- `src/<package>/` — vendored SeedWeb packages recorded in `VENDORED` and
  `seed.lock`.

## Tests and load

```sh
bash tools/smoke-test.sh   # disposable PostgreSQL; full public/admin/RBAC/CSRF/XSS flow
bash tools/load-test.sh 32 250 /   # 32 clients x 250 requests against /
```

Latest smoke: public pages/blog/style, login+CSRF, admin page create, settings
update reflected in home, editor allowed to create a post but denied settings
GET/POST, XSS escaped, page persisted in PostgreSQL.

Latest load on this host (Void Linux, 24 vCPU, 31 GiB, local Podman
PostgreSQL 16): **8000/8000 ok**, 0 bad/err, p50/p95/p99 **38/50/59 ms**,
**801.7 req/s** (32 clients × 250 requests to `/`, DB-backed home),
`wrk -t2 -c20 -d5s` cross-check **789.02 req/s**, peak RSS 67 MiB. A sweep
with 8 workers/clients gave ~583 req/s at p95 16 ms and 64 workers/clients
gave ~856 req/s but p95 124 ms; 32 workers was kept for the best balance.
Details: [`docs/LOAD_TEST.md`](docs/LOAD_TEST.md). These are lab loopback
measurements, not production capacity claims; public requests currently open
one PostgreSQL connection per request and render from the database.

## Limitations (MVP)

- No media upload, comments, revisions/history, page deletion, user-management
  UI or role assignment UI (use `auth-bootstrap.sh ROLE` / SQL for accounts).
- Markdown is intentionally a small safe subset (no raw HTML, tables, images or
  footnotes yet); the editor has no media upload/image button.
- Single language (pt-BR) default copy; no per-page translation.
- One process on loopback; TLS termination, process supervision, backups and
  production-scale validation remain deployment/operator work. No caching or
  static page generation yet.

## Documentation

- [`docs/PRD.md`](docs/PRD.md) — product requirements (vision, audience, P0/P1/P2, analytics, reuse policy).
- [`docs/SPECS.md`](docs/SPECS.md) — technical specification for the 0.2+ evolution.
- [`docs/ROADMAP.md`](docs/ROADMAP.md) — phased roadmap, seed-libs workstream and gates.
- [`AGENTS.md`](AGENTS.md) — regras para agentes de IA neste projeto.
- [`seedpress.md`](seedpress.md) — skill LLM (arquitetura, rotas/RBAC, Markdown/WYSIWYG, build, testes e segurança).
- [`docs/ADMIN.md`](docs/ADMIN.md) — criação de admin/editor, papéis RBAC, login e operação.
- [`docs/SECURITY.md`](docs/SECURITY.md) — verificação de segurança, correções e riscos residuais.
- [`docs/CODEMAP.md`](docs/CODEMAP.md) — arquivos, tabelas, rotas e permissões.
- [`docs/LOAD_TEST.md`](docs/LOAD_TEST.md) — teste de carga e baseline de throughput.

## License

MIT (`LICENSE`). Vendored SeedWeb/seed-libs packages retain their upstream
notices.
