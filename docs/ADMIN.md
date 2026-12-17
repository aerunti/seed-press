# SeedPress — administration and accounts

## 1. Prerequisites

- PostgreSQL reachable according to `config/identity.env` (`PG_HOST`,
  `PG_PORT`, `PG_DATABASE`, `PG_USER`, `PG_SSLMODE`; defaults:
  `127.0.0.1:5432`, database and user `seedpress`).
- The wrappers build `PG_CONNINFO` without a password; libpq reads the
  password from the `.pgpass` of the account running the service (mode
  `0600`):

```text
127.0.0.1:5432:seedpress:seedpress:YOUR_PASSWORD
```

- Build: `bash tools/build.sh` (uses `SEED_LANG` or the sibling checkout
  `../../seed-lang`).
- Migrations: `bash tools/migrate.sh` (applies identity + the `cms` module
  version 1 migration, creates the tables and the default briefing content).

## 2. Create the first admin user

Bootstrap reads the password from stdin (never from an argument) and requires
**12..1024 bytes**:

```sh
read -rs -p "Admin password: " ADMIN_PASSWORD; echo
printf '%s\n' "$ADMIN_PASSWORD" | \
  bash tools/auth-bootstrap.sh admin@example.test "Administrator" admin
unset ADMIN_PASSWORD
```

The command:
1. applies the identity migration (idempotent);
2. creates/ensures the `admin` and `editor` roles and their grants;
3. creates the local account with an Argon2id hash;
4. assigns the chosen role (`admin` or `editor`).

It fails if the email already exists or the password is not 12..1024 bytes
long. Use a valid email and a strong password dedicated to this service.

### Create an editor

```sh
read -rs -p "Editor password: " EDITOR_PASSWORD; echo
printf '%s\n' "$EDITOR_PASSWORD" | \
  bash tools/auth-bootstrap.sh editor@example.test "Editor" editor
unset EDITOR_PASSWORD
```

## 3. Roles and permissions (RBAC)

| Role | Permissions | Can |
|---|---|---|
| `admin` | `cms.read`, `cms.write`, `cms.settings` | Access `/admin`, create/edit pages and posts, change settings at `/admin/settings` |
| `editor` | `cms.read`, `cms.write` | Access `/admin`, create/edit pages and posts; receives `403` on `/admin/settings` (GET and POST) |

Permissions are checked in `WebModuleRegistry` on every request; bootstrap
assigns the role to the user. There is no user/role management UI in this MVP:
to grant or remove a role in an existing database, use administrative SQL
directly (tables `seedweb_users`, `seedweb_user_roles`, `seedweb_roles`,
`seedweb_role_permissions`) or create another account with the desired role via
bootstrap. Idempotent example to make a user an `editor`:

```sql
INSERT INTO seedweb_user_roles (user_id, role_key, created_at)
SELECT id, 'editor', CAST(EXTRACT(EPOCH FROM CLOCK_TIMESTAMP()) AS BIGINT)
  FROM seedweb_users WHERE lower(email) = lower('user@example.test')
ON CONFLICT (user_id, role_key) DO NOTHING;
```

## 4. Login and operations

- `GET /login` shows the form in the site layout; `POST /login` requires CSRF
  (`seedweb_csrf` cookie + `csrf` field), applies per-IP login throttling and
  creates an 8-hour revocable session.
- Unauthenticated access to `/admin*` redirects `303` to `/login`.
- `POST /logout` requires CSRF and ends the session; it then redirects to `/`.
- The panel (`/admin`) lists pages/posts, allows creating/editing (the WYSIWYG
  editor saves Markdown) and changing site settings (name, tagline, `#RRGGBB`
  theme color, hero, footer, blog title).
- Start the service with `bash tools/auth-server.sh` (port/config in
  `config/identity.env`) or run `tools/auth-server.sh` under supervision. In
  production use `COOKIE_SECURE=true` and `TRUSTED_PROXIES` behind the TLS
  proxy.

### OIDC (optional, inherited from the SeedWeb starter)

Copy `config/oidc.env.example` to a private file, configure provider, client,
secret and `redirect_uri`, and point `OIDC_CONFIG_FILE` in
`config/identity.env`. OIDC login only enters active accounts previously
linked by an operator via `tools/auth-link-identity.sh` (never matches by
email).

## 5. Demo credentials

The local demo in this workspace uses `admin@example.test` /
`seedpress-demo` and `editor@example.test` / `seedpress-demo`, with a
disposable PostgreSQL at `127.0.0.1:55432`. These credentials are for
laboratory use only; remove or change them in any real environment.
