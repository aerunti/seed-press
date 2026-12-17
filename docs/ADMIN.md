# SeedPress — administração e contas

## 1. Pré-requisitos

- PostgreSQL acessível conforme `config/identity.env` (`PG_HOST`, `PG_PORT`,
  `PG_DATABASE`, `PG_USER`, `PG_SSLMODE`; padrão: `127.0.0.1:5432`, banco e
  usuário `seedpress`).
- Os wrappers montam o `PG_CONNINFO` sem senha; o libpq lê a senha do
  `.pgpass` da conta que executa o serviço (modo `0600`):

```text
127.0.0.1:5432:seedpress:seedpress:SUA_SENHA
```

- Build: `bash tools/build.sh` (usa `SEED_LANG` ou o checkout irmão
  `../../seed-lang`).
- Migrações: `bash tools/migrate.sh` (aplica identidade + módulo `cms/versão 1`,
  cria tabelas e o conteúdo briefing padrão).

## 2. Criar o primeiro usuário admin

O bootstrap lê a senha do stdin (nunca de argumento) e exige **12..1024
bytes**:

```sh
read -rs -p "Senha do admin: " ADMIN_PASSWORD; echo
printf '%s\n' "$ADMIN_PASSWORD" | \
  bash tools/auth-bootstrap.sh admin@example.test "Administrador" admin
unset ADMIN_PASSWORD
```

O comando:
1. aplica a migração de identidade (idempotente);
2. cria/garante os papéis `admin` e `editor` e seus grants;
3. cria a conta local com hash Argon2id;
4. atribui o papel escolhido (`admin` ou `editor`).

Ele falha se o e-mail já existir ou a senha não tiver 12..1024 bytes. Use um
e-mail válido e uma senha forte exclusiva desse serviço.

### Criar um editor

```sh
read -rs -p "Senha do editor: " EDITOR_PASSWORD; echo
printf '%s\n' "$EDITOR_PASSWORD" | \
  bash tools/auth-bootstrap.sh editor@example.test "Editor" editor
unset EDITOR_PASSWORD
```

## 3. Papéis e permissões (RBAC)

| Papel | Permissões | Pode |
|---|---|---|
| `admin` | `cms.read`, `cms.write`, `cms.settings` | Acessar `/admin`, criar/editar páginas e artigos, alterar configurações em `/admin/settings` |
| `editor` | `cms.read`, `cms.write` | Acessar `/admin`, criar/editar páginas e artigos; recebe `403` em `/admin/settings` (GET e POST) |

As permissões são verificadas no `WebModuleRegistry` em cada requisição; o
bootstrap atribui o papel ao usuário. Não há UI de gestão de usuários/papéis
neste MVP: para conceder/remover papel em um banco existente, use SQL
administrativo diretamente (tabelas `seedweb_users`, `seedweb_user_roles`,
`seedweb_roles`, `seedweb_role_permissions`) ou crie outra conta com o papel
desejado via bootstrap. Exemplo idempotente para tornar um usuário `editor`:

```sql
INSERT INTO seedweb_user_roles (user_id, role_key, created_at)
SELECT id, 'editor', CAST(EXTRACT(EPOCH FROM CLOCK_TIMESTAMP()) AS BIGINT)
  FROM seedweb_users WHERE lower(email) = lower('usuario@example.test')
ON CONFLICT (user_id, role_key) DO NOTHING;
```

## 4. Login e operação

- `GET /login` exibe o formulário no layout do site; `POST /login` exige CSRF
  (cookie `seedweb_csrf` + campo `csrf`), aplica limite de tentativas por IP e
  cria sessão revogável de 8 h.
- Acesso não autenticado a `/admin*` redireciona `303` para `/login`.
- `POST /logout` exige CSRF e encerra a sessão; em seguida redireciona para `/`.
- O painel (`/admin`) lista páginas/artigos, permite criar/editar (editor
  WYSIWYG salva Markdown) e configurações do site (nome, assinatura, cor do
  tema `#RRGGBB`, hero, rodapé, título do blog).
- Inicie o serviço com `bash tools/auth-server.sh` (porta/config em
  `config/identity.env`) ou `tools/auth-server.sh` sob supervisão. Em produção
  use `COOKIE_SECURE=true` e `TRUSTED_PROXIES` atrás do proxy TLS.

### OIDC (opcional, herdado do starter SeedWeb)

Copie `config/oidc.env.example` para um arquivo privado, configure provedor,
cliente, segredo e `redirect_uri`, aponte `OIDC_CONFIG_FILE` em
`config/identity.env`. O login OIDC somente entra em contas ativas previamente
vinculadas pelo operador via `tools/auth-link-identity.sh` (nunca associa por
e-mail).

## 5. Credenciais de demonstração

A demo local deste workspace usa `admin@example.test` / `seedpress-demo` e
`editor@example.test` / `seedpress-demo`, com PostgreSQL descartável em
`127.0.0.1:55432`. Essas credenciais são apenas para laboratório; remova ou
troque-as em qualquer ambiente real.
