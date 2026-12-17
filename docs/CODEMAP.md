# SeedPress code map

- `src/main.sd` — starts the server, applies identity + CMS migrations,
  validates the module registry (identity, operations, cms), loads sessions and
  permissions per request, dispatches handler keys with a 32-worker pool.
- `src/modules/cms.sd` — CMS module: `cms` migration (`cms-initial` seeds
  settings/pages/posts), permissions `cms.read`/`cms.write`/`cms.settings`,
  public handlers (`cms.home`, `cms.blog`, `cms.post`, `cms.page`, `cms.css`),
  admin handlers (`cms.admin*`), validation, parameterized SQL, CSRF checks.
- `src/modules/identity.sd` — `/login` GET/POST and `/logout` POST; optional
  OIDC start/callback routes when configured.
- `src/modules/operations.sd` — `/health/live` and `/health/ready`.
- `templates/` — public and admin HTML templates + `style.css` +
  `admin_editor.js` (WYSIWYG edits HTML, submits Markdown in hidden `body`);
  customizable application source. `layout.html` splits at `<!--CONTENT-->`;
  `page.html`/`post.html` split at `<!--BODY-->` for server-rendered Markdown.
- `examples/auth_server/bootstrap.sd` — account bootstrap and role setup
  (`admin`: read/write/settings; `editor`: read/write).
- `examples/auth_server/link_identity.sd` — explicit OIDC identity linking.
- `tools/` — `build.sh`, `migrate.sh`, `auth-bootstrap.sh`,
  `auth-server.sh`, `smoke-test.sh`, `load-test.sh`, `load_client.sd`,
  `identity-config.sh`, `auth-link-identity.sh`.
- `src/<package>/` — vendored SeedWeb/seed-libs snapshot (`seed.lock`,
  `VENDORED`); do not edit application logic there.

## Data

| Table | Columns |
|---|---|
| `seedpress_pages` | `id`, `slug` (unique), `title`, `body`, `published`, `created_at`, `updated_at` |
| `seedpress_posts` | `id`, `slug` (unique), `title`, `excerpt`, `body`, `published`, `created_at`, `updated_at` |
| `seedpress_settings` | `key` (PK), `value` |

## Routes

| Method + path | Handler | Permission |
|---|---|---|
| `GET /` | `cms.home` | public |
| `GET /blog`, `GET /blog/:slug` | `cms.blog`, `cms.post` | public |
| `GET /pages/:slug`, `GET /style.css` | `cms.page`, `cms.css` | public |
| `GET /admin` | `cms.admin` | `cms.read` |
| `GET/POST /admin/pages*`, `/admin/posts*` | `cms.admin.page.*`, `cms.admin.post.*` | `cms.write` |
| `GET/POST /admin/settings` | `cms.admin.settings*` | `cms.settings` |
| `GET/POST /login`, `POST /logout` | identity | public / signed-in + CSRF |
| `GET /health/live`, `/health/ready` | operations | public |
