# SeedPress — PRD

Status: rascunho de produto (2026-12-17)  
Produto: SeedPress — CMS básico em Seed + SeedWeb  
Versão de referência: MVP experimental `0.1.0`  
Responsável: product owner do SeedPress

## 1. Visão e posicionamento

SeedPress é um CMS auto-hospedado para **sites institucionais e blogs**, escrito
em Seed puro sobre o SeedWeb, com conteúdo guardado em PostgreSQL, editor
visual WYSIWYG que persiste Markdown, RBAC e operação simples em um único
servidor.

Posicionamento: **“o CMS institucional seguro, simples e auditável para quem
não quer um WordPress com dezenas de plugins”**. Não é um clone do WordPress e
não deve competir por paridade de ecossistema no curto prazo. O diferencial é
uma base pequena e legível, segurança fail-closed, conteúdo em Markdown,
personalização por templates/tema, documentação e skill para agentes de IA.

## 2. Problema e público

### Problema
- WordPress/Joomla/Drupal resolvem amplitude, mas trazem complexidade de
  plugins/temas, manutenção, superfície de ataque e dependência de hosting.
- Geradores estáticos (Hugo, Eleventy) são rápidos e seguros, mas não oferecem
  admin/editor para pessoas não técnicas nem fluxo de publicação no banco.
- Pequenas organizações e agências precisam de um site institucional + blog
  que seja fácil de adaptar, seguro por padrão e operável por uma equipe
  pequena.

### Público inicial
- Pequenas e médias empresas, agências e equipes internas que mantêm sites
  institucionais/blogs e querem um CMS auto-hospedado e de baixa manutenção.
- Desenvolvedores/consultores que querem adaptar templates e identidade visual
  sem manter um stack PHP/plugins.
- Usuários técnicos e agentes de IA que precisam de uma base documentada e
  previsível para gerar/evoluir o site.

### Premissas de porte (confirmadas com o solicitante)
- Operação em **um servidor**, PostgreSQL local/gerenciado e processo SeedWeb
  atrás de proxy TLS.
- Meta aspiracional de **10–100k req/s** teóricos no máximo possível de um
  servidor; o baseline reprodutível atual é **~800 req/s** para home com
  banco no host de laboratório (32 workers, p95 ~50 ms), explicitamente um
  baseline de MVP e não uma promessa de produção.
- Customização do MVP = **tema configurável + templates editáveis no projeto**
  (não page builder visual).

## 3. Estado atual (MVP 0.1)

Implementado e verificado localmente:
- site institucional modelo com conteúdo briefing semeado (páginas `Sobre`,
  `Serviços`, `Contato` e artigo de boas-vindas);
- páginas e blog em PostgreSQL (`seedpress_pages`, `seedpress_posts`,
  `seedpress_settings`) com migração versionada;
- admin `/admin` com CRUD de páginas/artigos, rascunho/publicado, configurações
  de marca (nome, assinatura, cor `#RRGGBB`, hero, rodapé, título do blog);
- editor WYSIWYG sem dependências que salva **Markdown**; renderização
  server-side segura com escape e allowlist de URLs;
- autenticação local (Argon2id, sessões revogáveis, CSRF, rate limit de login),
  RBAC `admin`/`editor`, opção OIDC herdada do starter SeedWeb;
- templates público/admin, `style.css` e login no layout padrão;
- documentação (`README`, `AGENTS.md`, skill `seedpress.md`, `docs/ADMIN.md`,
  `docs/SECURITY.md`, `docs/CODEMAP.md`, `docs/LOAD_TEST.md`);
- `tools/smoke-test.sh` e `tools/load-test.sh`; smoke cobre RBAC, CSRF, XSS,
  Markdown no banco e renderização;
- verificação de segurança interna com headers CSP/frame/referrer e senha
  bootstrap mínima de 12 bytes.

Lacunas conhecidas: sem mídia/uploads, sem delete/lixeira/revisões/preview/
agendamento, sem categorias/tags/busca/menus, sem UI de usuários/papéis ou
reset de senha, sem backup/export/importação, sem analytics, sem cache/pooling
de conexões, sem e-mail, sem auditoria externa nem validação de produção.

## 4. Comparação competitiva (qualitativa)

| Dimensão | WordPress | Joomla/Drupal | Ghost | Static generators | SeedPress hoje |
|---|---|---|---|---|---|
| Ecossistema | Enorme (temas/plugins/agências) | Grande/consolidado | Médio, editorial/newsletter | Ferramentas/temas, sem admin | Quase inexistente |
| Facilidade para leigo | Instalação e admin maduros | Curva maior | Muito simples para blog | Exige fluxo de dev | Ainda exige operador técnico |
| Mídia/editor | Biblioteca de mídia, blocos, revisões, agendamento | Completo | Editorial, mídia, agendamento | Arquivos/repositório | Só texto Markdown/WYSIWYG |
| Usuários/RBAC | Papéis + plugins | ACL robusta | Papéis básicos | Não se aplica | RBAC básico, sem UI |
| SEO/permalinks | Plugin/recursos maduros | Recursos/plugins | Bom para blog | Depende do gerador | Mínimo; falta sitemap/OG/canonical |
| Operação | Atualizações, backup, importadores | Instaladores/migrações | Deploy simples | Deploy estático | Manual; sem backup/import |
| Performance | Depende de cache/hosting | Depende de cache | Muito leve | Excelente | ~800 req/s lab; precisa cache/pooling |
| Segurança | Alvo frequente (plugins/versões) | Superfície grande | Menor superfície | Excelente | Base muito boa; sem auditoria externa |
| Diferencial | Rede/plugins | Flexibilidade/ACL | Editorial/newsletter | Velocidade/segurança | Simplicidade, auditabilidade, Seed nativo, skill IA |

Conclusão: SeedPress pode ser opção em nicho institucional/blog seguro e
auditável; para competir com os líderes precisa fechar os bloqueadores P0
abaixo e provar operação/segurança com auditoria externa.

## 5. Objetivos, não objetivos e métricas

### Objetivos (12 meses)
- Ser escolhido por pequenas organizações/agências para site institucional +
  blog auto-hospedado em um servidor.
- Cobrir o ciclo completo de conteúdo sem plugins: criar, editar (WYSIWYG →
  Markdown), mídia, revisar, agendar, publicar, organizar, buscar, medir e
  fazer backup.
- Manter segurança como padrão e sustentar auditoria externa antes de releases
  estáveis.
- Reutilizar capacidades genéricas em `seed-libs` e manter no SeedPress apenas
  o que é específico de CMS.

### Não objetivos (horizonte inicial)
Marketplace de plugins/temas, page builder visual avançado, e-commerce,
multisite, membros/assinaturas e paridade funcional ampla com WordPress.
Comentários e integrações externas são opcionais/P1.

### Métricas de sucesso
- **Ativação:** novo usuário consegue build + migrate + bootstrap + publicar
  primeira página em < 15 min com a documentação.
- **Carga:** não regredir o baseline atual; após cache/pooling, meta inicial
  ≥ 2× o baseline (~1,6k req/s) no mesmo host e p95 ≤ 50 ms sob carga padrão;
  meta seguinte 5–10k req/s com cache/edge documentado.
- **Qualidade:** smoke test e load test verdes em cada mudança; zero findings
  altos/críticos na auditoria externa antes de release estável.
- **Operação:** backup/restore e upgrade ensaiados com dados reais de teste.
- **Conteúdo:** 100% do conteúdo público persistido/versionado no banco;
  Markdown renderizado sem XSS conhecido.

## 6. Requisitos por prioridade

### P0 — bloqueadores para ser opção real a CMS conhecidos
1. **Ciclo de vida de conteúdo**
   - excluir/arquivar (lixeira) e restaurar; página/artigo não publicado fora do
     público;
   - pré-visualização de rascunho;
   - histórico de revisões com restauração/comparação básica;
   - agendamento de publicação (`publish_at`);
   - autor, data de publicação e slug editável com redirect 301 quando mudar.
2. **Biblioteca de mídia**
   - upload de imagens/documentos com validação de tipo/tamanho, nome seguro e
     armazenamento local (S3/objeto depois);
   - miniaturas/derivados básicos, texto alternativo, imagem destacada e
     inserção no editor;
   - servir arquivos com `nosniff`, sem execução, limites de tamanho e CSP
     adequada.
3. **Organização e descoberta**
   - categorias e tags (posts), arquivos por data;
   - busca simples no site (título/resumo/corpo);
   - menus/navegação gerenciáveis pelo admin;
   - permalinks configuráveis e redirects.
4. **Admin utilizável por não desenvolvedores**
   - UI de usuários/papéis/permissões (convidar, desativar, redefinir senha,
     revogar sessões);
   - editor visual mais completo (imagem, links, listas, tabelas simples);
   - mensagens de validação/erro amigáveis; dashboard inicial útil.
5. **SEO e publicação**
   - título/descrição por conteúdo, `canonical`, Open Graph/Twitter, favicon;
   - `robots.txt`, `sitemap.xml`, JSON-LD básico (Organization/Article);
   - URLs amigáveis e redirects 301.
6. **Operação e confiança**
   - backup/restauração e exportação/importação de conteúdo documentados e
     testados;
   - instalação/onboarding simples; política de versão/patch de segurança;
   - logs, health/readiness e métricas operacionais;
   - cache/pooling para performance real;
   - auditoria de segurança externa e canal de divulgação de vulnerabilidades.
7. **E-mail e conta**
   - SMTP configurável; reset de senha por e-mail (token único, TTL curto);
   - verificação/convite; 2FA para admin desejável já em P0/P1.
8. **Tema e personalização**
   - upload de logo/favicon/imagem social; tipografia/cores/layout
     configuráveis; temas documentados/empacotados localmente.

### P1 — para adoção frequente em institucional/blog
- **Analytics interno privacy-friendly** (ver seção 7) + integração opcional
  com Plausible/Umami/GA4 mediante configuração/consentimento.
- Formulário de contato + antispam.
- Comentários moderados (ou integração opcional), somente se validado com
  usuários.
- Multilíngue por conteúdo (páginas/artigos), além da UI.
- Importadores: WordPress (WXR), Joomla, Ghost, Markdown.
- Log de auditoria das ações administrativas.
- Analytics/estatísticas, RSS, newsletter (avaliar), privacidade/LGPD/cookies.
- API de extensões/hooks e formato de tema empacotado.
- Cache de página/HTML, suporte a proxy reverso/CDN e documentação de produção.

### P2 — depois de base instalada
Page builder visual, marketplace de plugins/temas, multisite, e-commerce,
membros/assinaturas e app store. Não iniciar sem validação de demanda.

## 7. Analytics: requisitos de produto

- **Interno first, privacy-friendly:** coleta server-side sem cookies de
  terceiros; pageviews por rota/conteúdo, visitantes únicos anônimos (hash
  diário IP+UA+segredo, sem IP bruto), erros 4xx/5xx, referrer/UTM.
- Excluir `/admin*`, `/login`, `/health/*`, assets e bots conhecidos;
  amostragem/limites e retenção configuráveis (ex.: 90 dias) com agregação e
  limpeza.
- Dashboard no `/admin`: views hoje/7d/30d, visitantes, top páginas/artigos,
  erros e origem de tráfego; exportação JSON/CSV.
- Integração externa (Plausible/Umami/GA4) opcional, desligada por padrão, via
  snippet configurado em settings com aviso de consentimento/LGPD.
- Coleta não pode derrubar a carga: append em log/arquivo + agregação periódica
  em PostgreSQL ou escrita em lote; medir antes/depois com o load test.
- **Reutilização:** o núcleo de registro/agregação/privacidade/exportação vive
  em `seed-libs/analytics`; o SeedPress fornece apenas dashboard, templates,
  rotas e associação a `page_id`/`post_id`.

## 8. Política de reutilização (seed-libs primeiro)

Regra: capacidade genérica nasce em `seed-libs` com API e consumidor
independente/testes; depois é vendorizada para `seed-web`/SeedPress via fluxo
de vendor (`tools/vendor.sh`, `VENDORED`, `seed.lock`). No SeedPress fica só o
que é específico de CMS (modelo de conteúdo, papéis `admin`/`editor`, rotas,
telas/templates do admin, regras de negócio).

- **Já reutilizável:** `seed-libs/analytics` (baseado em arquivo), `markdown`,
  `web_auth`, `web_framework`, `web_template`, `postgres`.
- **Levar para seed-libs:** analytics com backend concorrente/privacidade,
  renderização Markdown segura consolidada (remover duplicação em
  `cms.sd`), mídia/armazenamento e derivados, cache/pooling de conexões,
  backup/exportação genérica, e-mail/SMTP e primitivas de importação.
- **Dívida atual:** `src/modules/cms.sd` implementa renderizador Markdown
  próprio; deve convergir para `seed-libs/markdown` com paridade de allowlist e
  testes. `analytics` não está na lista de vendor do SeedWeb/SeedPress e
  precisa ser incluído quando promovido.

## 9. Segurança, privacidade e conformidade

- Manter RBAC em todas as rotas, CSRF em POSTs, sessões revogáveis, cookies
  `HttpOnly`/`SameSite`/`Secure` em produção, rate limit de login, CSP e
  headers de segurança, SQL parametrizado, escape de saída e Markdown sem HTML
  cru.
- Novos recursos: validação de upload, proteção de caminho, limites de corpo
  alinhados (hoje 64 KiB HTTP vs 100 KB CMS), auditoria de ações admin, reset
  de senha seguro, política de retenção/privacidade para analytics.
- Gates: auditoria de segurança independente antes de releases estáveis;
  validação em ambiente de produção (proxy/TLS/backup/restore/upgrade) antes de
  declarar prontidão enterprise.

## 10. Riscos e mitigação

| Risco | Impacto | Mitigação |
|---|---|---|
| Escopo explodir tentando paridade com WordPress | Atraso e perda de foco | Priorizar P0 e nicho; P2 explicitamente adiado |
| Ecossistema Seed pequeno/compilador em evolução | Adoção e suporte | Documentação, skills, releases testadas, vendor lock controlado |
| Performance abaixo de concorrentes | Perda de interesse técnico | Pooling/cache/edge como item P0/P1 com metas medidas |
| Vulnerabilidade em upload/editor/auth | Perda de confiança | Revisão de segurança, testes, auditoria externa, política de patch |
| Analytics degradar throughput | Regressão de performance | Coleta assíncrona/lote, seed-libs, gate de load test |
| Dependência de contribuidor único | Sustentabilidade | Docs, testes, skill para agentes, padrões claros de contribuição |

## 11. Roadmap resumido e critérios de saída

- **0.2 — CMS confiável (P0):** ciclo de vida, mídia, taxonomias/menus/busca,
  usuários/papéis/reset, SEO, backup/restore/export, tema/logo; smoke/load
  verdes; docs atualizadas.
- **0.3 — Pronto para operar:** importador WordPress/Markdown, cache/pooling,
  e-mail/formulário, auditoria de ações, analytics interno, tema empacotado,
  auditoria externa de segurança e política de releases.
- **0.5 — Plataforma:** extensões/hooks, temas distribuíveis, i18n de conteúdo,
  analytics avançado/opt-in, LGPD/privacidade, 2FA e maturidade operacional.

Detalhamento técnico: `docs/SPECS.md`. Sequência executável e critérios de
aceite: `docs/ROADMAP.md`.

## 12. Decisões abertas

1. Política de licenciamento/contribuição e de releases (aprovação do owner).
2. Backend de mídia no curto prazo: disco local apenas ou abstração S3 desde
   já.
3. Comentários: nativos moderados ou integração externa opcional.
4. Profundidade de multilíngue (conteúdo vs UI) e prioridade frente a
   importadores.
5. Formato de tema/empacotamento e se haverá registro público ou apenas temas
   locais.
6. Política de CI (restrição anterior era sem GitHub CI para SeedWeb; definir
   para SeedPress) e cadência de auditorias de segurança.
