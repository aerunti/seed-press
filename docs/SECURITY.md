# SeedPress — verificação de segurança

Data: 2026-12-16. Escopo: revisão manual de `src/main.sd`,
`src/modules/cms.sd`, `src/modules/identity.sd`, `src/modules/operations.sd`,
`templates/`, `templates/admin_editor.js`, `tools/` e `examples/auth_server/bootstrap.sd`.
Pacotes vendorizados em `src/<pacote>/` (SeedWeb/seed-libs) não foram
re-auditados linha a linha; herdam o estado do SeedWeb.

## Correções aplicadas nesta verificação

| Item | Risco anterior | Correção |
|---|---|---|
| Headers de segurança | Resposta só tinha `X-Content-Type-Options`/`Cache-Control` | `src/main.sd` agora envia `X-Frame-Options: DENY`, `Referrer-Policy: strict-origin-when-cross-origin` e CSP restritiva (`default-src 'self'; script-src 'self'; ...; frame-ancestors 'none'; form-action 'self'`) em todas as respostas e no caminho de erro 503 de banco |
| Política de senha no bootstrap | Qualquer senha não vazia era aceita | `examples/auth_server/bootstrap.sd` exige senha de **12..1024 bytes** vinda do stdin; nunca aceita senha em `argv` |
| Markdown/XSS | Permitir HTML/links arbitrários permitiria XSS armazenado | `cms_markdown_html` escapa todo texto/label e só aceita URLs `http://`, `https://`, `mailto:`, `/` ou `#` sem aspas/ângulos/espaços; tags são geradas pelo servidor, nunca HTML cru; teste de XSS no smoke test |
| Editor visual | `contenteditable` poderia enviar HTML inesperado | `templates/admin_editor.js` só monta DOM com `textContent`/elementos criados e converte para Markdown; o servidor valida e renderiza Markdown com escape |
| Redirecionamento de admin | `/admin` sem sessão retornava 401 com HTML solto | Redireciona `303` para `/login`; todos os `Location` continuam relativos e fixos (sem open redirect) |
| Mensagem de erro de login | Texto simples e sem layout | Página de login estilizada com mensagem genérica “E-mail ou senha inválidos”, sem distinguir usuário inexistente/senha errada |
| Logout | HTML sem layout | `303` para `/` após revogar sessão e limpar cookies |

## Controles revisados e confirmados

- **Autenticação/RBAC**: todas as rotas administrativas são registradas no
  `WebModuleRegistry` com `cms.read`/`cms.write`/`cms.settings`; o loading de
  sessão e permissões ocorre no servidor a cada requisição; `editor` não
  acessa settings (GET/POST retornam 403; coberto pelo smoke test). Acesso
  anônimo redireciona para `/login`.
- **CSRF**: login, logout e todos os POSTs de admin validam
  `application/x-www-form-urlencoded` + cookie `seedweb_csrf` + campo `csrf`
  contra `csrf_hash` da sessão. O smoke test verifica rejeição de CSRF inválido
  (`403`). POSTs administrativos validam CSRF antes de qualquer escrita.
- **Cookies/sessão**: `seedweb_session` é opaco, HttpOnly, SameSite=Lax, com
  hash no banco, expiração de 8 h e revogação no logout; `Secure` é aplicado
  quando `COOKIE_SECURE=true`. Sessões são revogadas ao desativar usuário pelo
  adaptador SeedWeb.
- **SQL**: todas as consultas do CMS usam `pgf_run` com parâmetros `$n`;
  nenhuma entrada de requisição entra em SQL por concatenação. Migrações são
  SQL estático e imutável (checksum SHA-256 do ledger).
- **XSS/HTML**: templates `web_template` escapam interpolações; o único
  conteúdo HTML dinâmico é o Markdown renderizado pelo servidor com escape de
  texto e allowlist de URL; título/excerpt/slug/configurações são escapados
  pelos templates. O smoke test cobre `<script>` em título/artigo.
- **Validação**: slug `[a-z0-9-]+` com limites de tamanho, `id` via
  `web_framework_parse_positive_integer`, `theme_color` restrito a `#RRGGBB`,
  limites de tamanho para título/resumo/corpo/configurações no servidor (além
  dos limites HTTP de header/body/timeout).
- **Rate limiting**: login usa o limitador persistente do SeedWeb por
  cliente/chave (5 tentativas/15 min) e retorna `429` com `Retry-After`.
- **Exposição de erros**: respostas de erro ao cliente são genéricas; detalhes
  de banco só aparecem em log do servidor; logs de requisição não incluem
  query string/credenciais.
- **Caminhos fixos**: templates e assets servidos por nomes constantes; não há
  parâmetro de caminho de arquivo controlado pelo usuário.
- **Sem segredos no repositório**: `config/identity.env` e `.pgpass` estão no
  `.gitignore`; o repositório não contém senhas de produção.

## Verificação executada

- `bash tools/smoke-test.sh` passou, cobrindo páginas públicas, login+CSRF,
  criação de página via POST, settings refletidas no HTML, RBAC editor (403 em
  settings), CSRF inválido (403), escape XSS e persistência de Markdown no
  PostgreSQL.
- Teste manual/browser do editor WYSIWYG: Markdown ↔ HTML round-trip e toolbar.
- Verificação HTTP dos headers e do redirecionamento `/admin` → `/login`.

## Riscos residuais e recomendações

1. **Demo local**: o servidor de demonstração roda HTTP em `127.0.0.1`, com
   `COOKIE_SECURE=false` e credenciais de demo conhecidas. Não exponha essa
   instância; em produção use TLS/proxy reverso, `COOKIE_SECURE=true`,
   `TRUSTED_PROXIES` explícito e remova as contas de demonstração.
2. **Auditoria externa**: não houve auditoria de segurança independente nem
   scanner de dependências/rede; os pacotes SeedWeb/seed-libs vendorizados
   (auth, OIDC, crypto) não foram revisados linha a linha nesta verificação.
3. **CSP com estilo inline**: o layout usa um `<style>` inline para a variável
   de tema; a CSP permite `style-src 'unsafe-inline'` apenas para estilos.
   Para CSP mais estrita, mova a cor para um arquivo CSS gerado ou nonce.
4. **Gestão de contas**: não há UI de usuários/roles nem trilha de auditoria;
   operações administrativas de banco devem ser restritas. Senhas de admin não
   têm fluxo de reset/expiração próprio; crie nova conta via bootstrap ou
   revogue sessões/desative usuário via SQL/adaptador SeedWeb.
5. **Uploads/mídia**: não existem; imagens/uploads exigirão validação de tipo,
   tamanho, armazenamento e CSP (`img-src`) próprios.
6. **Limite de corpo**: `HTTP_MAX_BODY_BYTES` padrão (64 KiB) é menor que o
   limite de 100 KB de `body` do CMS; conteúdo grande pode ser rejeitado pelo
   limite HTTP. Ajuste os dois limites conscientemente em produção.
7. **SeedWeb/OIDC**: o login OIDC opcional depende de configuração e
   vinculação explícita de identidade; valide discovery/TLS/redirect URI com o
   provedor antes de habilitar em produção (ver `docs/ADMIN.md`).
8. **Credenciais em argv na demo**: o script de demo/load test passa a senha na
   conninfo do libpq apenas para containers descartáveis; em produção use
   `.pgpass` (os wrappers já fazem isso).

## Como repetir a verificação

```sh
bash tools/smoke-test.sh
# revisar headers:
curl -sSI http://127.0.0.1:8081/admin
# revisar redirecionamento:
curl -sSI http://127.0.0.1:8081/admin
# editor/WYSIWYG e Markdown: abrir /admin/pages/edit?id=1 autenticado
```

Checklist para novas mudanças: autorização de rota, CSRF em POST, escape de
saída/allowlist de URL, SQL parametrizado, limites de entrada, sem segredos em
logs/argv/repo e atualização deste documento.
