# AGENTS.md

Leia este arquivo antes de trabalhar no SeedPress.

## Skill e fontes de verdade

- `seedpress.md` é a skill LLM deste projeto (arquitetura, rotas/RBAC, dados,
  WYSIWYG/Markdown, build/testes e invariantes de segurança). Leia-a antes de
  implementar ou revisar código.
- `docs/PRD.md` define visão, público, prioridades P0/P1/P2, analytics e política de reutilização.
- `docs/SPECS.md` descreve os contratos técnicos alvo (dados, rotas, mídia, SEO, analytics, segurança).
- `docs/ROADMAP.md` registra a sequência de releases, frentes em `seed-libs` e gates.
- `docs/ADMIN.md` explica criação de contas admin/editor, papéis e operação.
- `docs/SECURITY.md` registra a verificação de segurança, correções e riscos
  residuais.
- `docs/CODEMAP.md` mapeia arquivos, tabelas, rotas e permissões.
- `docs/LOAD_TEST.md` registra o teste de carga e como repeti-lo.
- `README.md` é a porta de entrada do projeto.

## Diretrizes

- Português é o idioma da interface padrão; identificadores, comentários
  técnicos e nomes de chaves de código são em inglês.
- Conteúdo público (páginas e artigos) é Markdown no PostgreSQL; HTML bruto
  não é aceito. O renderizador `cms_markdown_html` escapa texto e valida URLs;
  o editor visual (`templates/admin_editor.js`) só converte HTML editado em
  Markdown seguro.
- Autenticação/RBAC/CSRF usam SeedWeb; mantenha as permissões de rota, a
  validação de sessão e CSRF em todo POST e os headers de segurança em
  `src/main.sd`.
- Use SQL parametrizado via `pgf_run`; nunca interpole entrada de requisição em
  SQL. Migrações aplicadas são imutáveis: adicione uma nova versão.
- Não edite os pacotes vendorizados em `src/<pacote>/`; mudanças reutilizáveis
  vão para `seed-libs`/`seed-web` e são re-vendorizadas. `seed.lock`/`VENDORED`
  registram o snapshot.
- Não commite `config/identity.env` real, `.pgpass`, senhas ou artefatos de
  `build/`. Não use as credenciais de demonstração em produção.
- Antes de concluir uma mudança, rode `bash tools/smoke-test.sh` e, se tocar
  rotas públicas ou workers, `bash tools/load-test.sh`. Atualize README, skill,
  `docs/SECURITY.md` e `docs/CODEMAP.md` quando a mudança afetar esses pontos.
- Não crie tags nem publique releases sem revisão explícita.
