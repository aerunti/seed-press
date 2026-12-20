# SeedPress — Generic Library and LMS modules (PRD and technical plan)

Status: proposed (2026-12-20), not implemented  
Scope: reusable SeedPress modules `library` and `lms`  
First consumers: `seed-apps/seed-lang.com` portal and `seed-apps/seed-course`  
Related: [`docs/PRD.md`](PRD.md), [`docs/SPECS.md`](SPECS.md),
[`docs/ROADMAP.md`](ROADMAP.md), [`docs/REVIEWER-AGENT-PROMPT.md`](REVIEWER-AGENT-PROMPT.md),
[`../../seed-lang.com/docs/PRD.md`](../../seed-lang.com/docs/PRD.md)

## 1. Purpose and scope

SeedPress already has the CMS (`cms`), DNS (`dns`), identity and platform
modules. The next generic content capabilities are:

- **`library`** — catalog, online reader and downloadable files for books,
  PDFs, EPUBs, guides, cheatsheets, slides and documents;
- **`lms`** — courses, sections, text-first lessons, optional media,
  exercises/quizzes, learner progress and free certificates.

The order is intentional: implement and test the generic `library` and `lms`
modules in SeedPress **before** implementing the `seed-lang.com` portal. The
portal, Seed Book, SeedPress Book and `seed-course` are consumers of these
modules, not special cases inside them.

### Confirmed product decisions

- **Version lines:** content may be tied to a documentation line, at most
  `0.x` / `1.x`. Minor/patch releases update the same line; the exact release
  is metadata (for example `updated_for_release = "1.0.2"`).
- **Locales:** `en`, `pt-BR`, `es`, `zh-Hans` (Mandarin, Simplified Chinese);
  fallback to `en`. Content translations are tracked per item/lesson.
- **Seed Book / SeedPress Book:** ordinary `library` items of type `book`
  (online chapters plus downloadable formats). No book-specific module.
- **Media:** all `library` and `lms` media assets must live in
  S3-compatible object storage (S3, MinIO, etc.) and be served from S3
  (presigned URLs or controlled streaming/CDN). Local disk is staging/temp
  only. The CMS 500 KB upload limit does not apply to these modules.
- **Text first:** every LMS lesson has canonical Markdown text and exercises.
  Video/audio are optional derived assets (clips, dubbing, subtitles) stored
  in S3. Seed Book chapters are also Markdown first, with PDF/EPUB derived.
- **LMS MVP:** courses, lessons, exercises/quizzes, progress, simple
  enrollment and **free certificates**. No cohorts/classes, no paid
  certification, no live sessions. Playground is out of scope for now.
- **Editorial review:** an LLM reviewer agent is the initial publication gate,
  with human escalation for blockers, security, legal/licensing and sampled
  audits. Prompt and output contract: `docs/REVIEWER-AGENT-PROMPT.md`.
- **Tenancy/RBAC:** tenant-scoped data with explicit tenant predicates and
  FORCE RLS, registered permissions, CSRF on all writes, audit on admin
  actions. SeedPress module gating applies per tenant.

### Non-goals

- A marketplace of third-party courses or books;
- social network/forum/comments inside the LMS;
- SCORM/xAPI/LTI certification or external LMS replacement;
- paid checkout/subscriptions;
- cohorts, classrooms, schedules or instructor-led live sessions;
- code execution/playground inside SeedPress (future isolated service).

## 2. Shared content foundation

Both modules use the same primitives; implement these first:

### 2.1 S3 media service

Extend the existing `src/modules/media_storage.sd` usage into a shared
asset service (`seedpress_content_assets` table + helpers) with:

- `tenant_id`, `asset_key` (opaque UUID/random), `s3_bucket`, `s3_key`,
  `mime`, `bytes`, `sha256`, `original_name`, `kind`
  (`image|video|audio|subtitle|transcript|pdf|epub|other`), `language`,
  `visibility` (`public|authenticated|private`), `alt_text`, `license`,
  `created_by`, `created_at`;
- upload paths: direct-to-S3 presigned PUT/multipart for large videos and
  documents, server-side verification of size/MIME/checksum after completion;
- serving: presigned short-lived GET URLs or controlled streaming proxy with
  HTTP `Range` for video/audio; public assets may use a public/CDN URL, private
  assets require an authorized request (course enrollment/tenant);
- fail closed when S3 is not configured for `library`/`lms`; local
  `MEDIA_DIR` is not a fallback for these modules;
- MinIO loopback integration tests (large upload, Range, delete, backup/
  restore, private/public access, checksum mismatch rejection).

Reuse the existing env conventions where practical
(`SEEDPRESS_S3_ENDPOINT`, `_REGION`, `_BUCKET`, `_ACCESS_KEY`/`_SECRET_KEY`
or `_FILE`, `_PATH_STYLE`, `_TLS`, `_CA_FILE`, `_PREFIX`), with an explicit
module prefix such as `library/` and `lms/`.

### 2.2 Version lines and locales

- `content_version_line` (or shared lookup) with `key` in `0.x`, `1.x` and
  lifecycle metadata (`current`, `maintained`, `archived`); exact release is a
  string field on item/edition/course (`updated_for_release`).
- Translation rows per content entity/locale (`en`, `pt-BR`, `es`, `zh-Hans`)
  with `status` (`missing|draft|review|published`), `title`, `summary`,
  `body_markdown` (where applicable), SEO fields and fallback to `en`.
- Public locale route prefixes follow the existing SeedPress convention.

### 2.3 Review agent gate

- Table `seedpress_content_reviews`: `id`, `tenant_id`, `content_type`,
  `content_id`, `content_hash`, `locale`, `prompt_version`, `model`,
  `gates_json`, `verdict` (`approve|approve_with_changes|reject|needs_human_review`),
  `confidence`, `findings_json`, `needs_human_review`, `summary`,
  `duration_ms`, `reviewed_at`, `reviewed_by`.
- Publication is blocked while the latest review is not `approve` or while
  required automated gates failed. `approve_with_changes` returns to the
  author with required fixes; `reject`/`needs_human_review` enter the human
  queue.
- Admin UI `/admin/reviews` lists queue/history/findings and allows human
  override (reason + audit). The agent never approves its own authoring diff.
- Prompt, JSON schema and SLA details are in
  `docs/REVIEWER-AGENT-PROMPT.md` and section 5 below.

### 2.4 Shared validation and migrations

- Markdown rendering reuses the CMS safe renderer/allowlist (or an upstream
  reusable package), never raw HTML from editors.
- All tenant-owned tables carry `tenant_id`; migrations are forward-only and
  fingerprinted by the existing migration ledger.
- New optional modules must be added to `platform_core_module`,
  `platform_optional_module`, `platform_module_dependency_enabled` and the
  `/admin/platform/module` validation/UI.

## 3. Module `library`

**Module key:** `library`  
**Dependencies:** `platform`, `identity`  
**Permissions:** `library.read`, `library.manage` (authoring/assets),
`library.publish` (publish/archive)  
**Default optional activation:** disabled for new tenants; enabled by tenant
admin; public read routes remain gated by module activation.

### 3.1 Content model

```text
seedpress_library_items
  id, tenant_id, slug, kind (book|manual|pdf|guide|cheatsheet|slides|whitepaper|spec),
  status (draft|review|published|archived), authors, license,
  version_line NULLABLE (0.x|1.x), updated_for_release, cover_asset_id NULLABLE,
  published_at, created_by, created_at, updated_at
  UNIQUE(tenant_id, slug)

seedpress_library_item_locales
  item_id, locale (en|pt-BR|es|zh-Hans), title, summary, description_markdown,
  meta_title, meta_description, status, updated_at
  PRIMARY KEY(item_id, locale)

seedpress_library_editions
  id, item_id, edition_label, version_line NULLABLE, release_label,
  published_at, notes, status

seedpress_library_chapters
  id, item_id, edition_id NULLABLE, locale, slug, title, body_markdown,
  order_index, parent_id NULLABLE, updated_at
  UNIQUE(item_id, edition_id, locale, slug)

seedpress_library_item_assets
  item_id, edition_id NULLABLE, locale NULLABLE, asset_id,
  role (cover|download|chapter_image|supplement), format, order_index

seedpress_library_downloads
  id, tenant_id, item_id, edition_id, asset_id, locale, created_at, client_hash
```

### 3.2 Routes

| Route | Purpose |
|---|---|
| `GET /library` | public catalog with type/language/version/tag filters and search |
| `GET /library/:slug` | item detail: metadata, license, editions, formats, chapters, authors |
| `GET /library/:slug/read` | online book/article reader |
| `GET /library/:slug/chapter/:chapter` | chapter reader with TOC/prev/next/anchors |
| `GET /library/:slug/download/:format` | authorized download redirect/presigned S3 URL + metric |
| `/admin/library*` | item/edition/chapter/asset CRUD, upload, translation, preview, review, publish |
| `POST /admin/library/upload-complete` | register verified S3 upload (multipart/presigned flow) |

### 3.3 Functional requirements

- Public catalog/reader/download only for `published` items and active tenant
  module; search indexes title/summary/chapter text per locale.
- Online reader renders Markdown safely with headings/TOC, code blocks with
  language/copy, images from S3 assets, prev/next, and edition/line selector.
- Uploads: PDF/EPUB/HTML source, images, covers; MIME/magic validation, max
  size configurable, checksum, license/attribution required for published
  items.
- Public vs authenticated/private item visibility; private downloads use
  short-lived presigned URLs.
- Translations per locale with status; fallback to `en`.
- Download analytics/audit events; admin preview/review gate; archive keeps
  item readable/downloadable only if policy allows (default: archived hidden
  from catalog, direct URL marked noindex or 410 configurable).
- Seed Book and SeedPress Book are seeded/imported as `kind = "book"` with
  chapters and PDF/EPUB assets; no book-specific code paths.
- Backup/restore includes DB metadata and S3 objects; export/import JSON or
  Markdown tree for portability.

### 3.4 Acceptance

- A tenant with S3/MinIO configured creates a book/PDF item, uploads a file
  >500 KB, publishes, lists, reads chapters online, downloads via presigned
  URL, switches locale and version line, archives and restores; RBAC/CSRF/
  tenant isolation and negative tests pass.
- Public routes return 404 when `library` is disabled for the tenant.
- No local media path is used by `library` in S3 mode; missing S3 config fails
  closed with 503.

## 4. Module `lms`

**Module key:** `lms`  
**Dependencies:** `platform`, `identity`; optional soft link to `library`
items when library is enabled  
**Permissions:** `lms.read`, `lms.learn`, `lms.author`, `lms.admin`  
**Default optional activation:** disabled for new tenants.

### 4.1 Content model

```text
seedpress_lms_courses
  id, tenant_id, slug, status (draft|review|published|archived),
  level (tutorial|basico|junior|pleno|senior|devops|cyber|lab|workshop),
  tags, prerequisites_text, version_line NULLABLE, updated_for_release,
  certificate_enabled (0/1), certificate_min_score, published_at, created_by,
  created_at, updated_at
  UNIQUE(tenant_id, slug)

seedpress_lms_course_locales
  course_id, locale, title, summary, description_markdown,
  meta_title, meta_description, status

seedpress_lms_sections
  id, course_id, order_index, title, locale? (or section_locales)

seedpress_lms_lessons
  id, course_id, section_id, slug, order_index,
  body_markdown NOT NULL, exercise_markdown, estimated_minutes,
  version_line NULLABLE, status, published_at, updated_at
  UNIQUE(course_id, slug)

seedpress_lms_lesson_locales
  lesson_id, locale, title, body_markdown, exercise_markdown, status

seedpress_lms_lesson_assets
  lesson_id, asset_id, role (video|audio|subtitle|transcript|attachment|image),
  language NULLABLE, order_index

seedpress_lms_quizzes
  id, course_id, lesson_id NULLABLE, title, passing_score, max_attempts, status

seedpress_lms_questions
  id, quiz_id, order_index, prompt_markdown, kind (single|multiple|text),
  explanation_markdown

seedpress_lms_options
  id, question_id, order_index, label_markdown, is_correct

seedpress_lms_enrollments
  id, tenant_id, course_id, user_id, status (active|completed|revoked),
  enrolled_at, completed_at, UNIQUE(course_id, user_id)

seedpress_lms_progress
  enrollment_id, lesson_id, completed_at, last_viewed_at, UNIQUE(enrollment_id, lesson_id)

seedpress_lms_attempts
  id, enrollment_id, quiz_id, started_at, submitted_at, score, passed,
  answers_json

seedpress_lms_certificates
  id, tenant_id, code UNIQUE, enrollment_id, user_id, course_id,
  course_title_snapshot, learner_name_snapshot, course_version_snapshot,
  issued_at, revoked_at, pdf_asset_id NULLABLE
```

Optional learning paths (`lms_learning_paths` + ordered courses) can be added
in F2/F3 without changing course/lesson contracts.

### 4.2 Routes

| Route | Purpose |
|---|---|
| `GET /learn` | public catalog of published courses with level/tag/locale/version filters |
| `GET /learn/:course` | course detail: objectives, prerequisites, syllabus, certificate info |
| `GET /learn/:course/:lesson` | text-first lesson + optional media player + exercise |
| `POST /learn/:course/:lesson/complete` | mark lesson complete (auth/CSRF) |
| `POST /learn/:course/quiz/:quiz` | submit quiz attempt |
| `GET /learn/dashboard` | learner progress, continue, completed courses, certificates |
| `GET /certificates/:code` | public certificate verification page |
| `/admin/lms*` | course/section/lesson/quiz CRUD, assets, translations, preview, review, publish, reports |
| `GET /admin/lms/reports` | completion/progress/quiz metrics, certificate list (admin/instructor) |

### 4.3 Functional requirements

- **Text-first:** every published lesson requires non-empty Markdown in the
  course default locale (`en` unless overridden) plus its locale translations
  as published; media is optional. Video is a derived asset: multi-audio and
  subtitle tracks are separate assets or one MP4 with localized metadata;
  player exposes language/CC tracks and a text transcript/caption link.
- **S3-only media:** all lesson images/video/audio/subtitles/transcripts and
  certificate PDFs are `content_assets` in S3. Video uploads use multipart/
  presigned flow; serving uses presigned URLs/Range or authorized proxy;
  private course media requires active enrollment/tenant access.
- **Enrollment/progress:** simple self-enrollment on published course (or
  admin-assigned), idempotent progress upsert, course completion when all
  required lessons complete and quiz threshold met when configured.
- **Quizzes:** single/multiple choice at minimum; server-side scoring;
  attempts limited/recorded; explanations shown after submit.
- **Free certificates (MVP):** if `certificate_enabled = 1` and completion
  rule met, issue once (idempotent) with unique public code; store immutable
  snapshots of learner display name, course title/version line, release and
  issue date; generate PDF to S3 on issue (or on-demand with checksum);
  `/certificates/:code` shows valid/revoked status without personal data
  beyond name/course/date; admin can revoke with audit. No payment, no
  regulatory certification, no cohorts.
- **Version lines:** course/lesson may declare `0.x` or `1.x` and
  `updated_for_release`; catalog shows applicability; release changes mark
  affected lessons for re-review.
- **Authoring/import:** admin editor plus `tools/import-course.sd` or similar
  Seed script importing the `seed-course` structure (`aula.md`/Markdown,
  exercises, quiz, assets manifest, anchors, `toolchain.lock`). Import is
  dry-run/validate then publish through review gate.
- **Review gate:** course cannot publish until every required locale/lesson
  has an `approve` review (or explicit audited human override) and automated
  gates pass (examples tests, links, S3 assets, Markdown).
- **No cohorts/classes:** no class/term/calendar tables; instructor role is
  course author/owner.

### 4.4 Acceptance

- A tenant with S3/MinIO creates a course with two lessons (Markdown,
  exercise, quiz), uploads an image and a video (large multipart) and subtitle,
  publishes after review, enrolls a learner, tracks progress, submits quiz,
  issues and verifies a free certificate PDF, revokes and audits; locale
  fallback and version line changes work; RBAC/CSRF/tenant isolation and negative
  tests pass.
- Lesson without text cannot publish. Media without S3 config fails closed.
- Public routes/certificate access obey module activation; disabling `lms`
  hides routes while preserving data/certificates.

## 5. Editorial review and SLA

Prompt and output schema: `docs/REVIEWER-AGENT-PROMPT.md`.

Recommended initial SLA (measured after deterministic gates pass; LLM 24x7,
human business hours):

| Content | Automated gates | LLM SLA p95 | Timeout fallback | Publish rule |
|---|---|---|---|---|
| Short item/article ≤2,000 words, 1 locale | examples/links/Markdown/S3 metadata/terminology | 5 min | 15 min → human | automatic on `approve` |
| Book/chapter or long item, 4 locales | above + translation/glossary consistency | 15 min per locale | 30 min → human | automatic when all required locales approve |
| LMS lesson (text + exercise/quiz) | above + example/test + quiz validation | 10 min | 30 min → human | per lesson after approve |
| Full course (up to 30 lessons × 4 locales) | parallel lesson reviews + course consistency | 2 h batch | 4 h → human | course publishes only with all required lessons approved |
| Release/toolchain-triggered re-review | CI example tests/anchor impact diff | 24 h batch | 24 h → block release on BLOCKER | before publishing release |
| Security/license/legal errata (P0) | triage + security rules | 15 min triage | 30 min → human | unpublish on BLOCKER; human approval to republish |
| Human escalation queue | — | — | — | p95 first response ≤ 1 business day |

Governance: mandatory human review for security/legal/licensing/certification
flags; weekly sampled human audit of 10% of approved items (minimum 5 per
content type); store prompt/model/version/content hash/gates/verdict and
duration; pause auto-publish for a content type if escaped BLOCKER/MAJOR rate
exceeds 2%; rollback/unpublish path ≤ 15 min. SLA numbers are initial targets
to calibrate after the first pilot month.

## 6. Delivery phases and gates

### F0 — Content foundation (planned)
- Shared `content_assets` S3 service (presigned/multipart/Range/checksum,
  public/private), MinIO test harness;
- version line + locale helpers, review run table/prompt runner/admin queue;
- no local fallback for library/lms media; docs/env contract.

### F1 — `library` module (planned)
- Migrations, models, public catalog/reader/download, admin CRUD/assets/
  translations/review/publish, RBAC/tenant/audit, import/export, tests;
- Seed Book and SeedPress Book imported as ordinary fixtures after module
  gates pass.

### F2 — `lms` module (planned)
- Migrations, courses/sections/lessons/lesson assets/quizzes/enrollment/
  progress/free certificates, public/learner/admin routes, S3 media, reviewer
  gate, import from `seed-course`, tests (including certificate verification).

### F3 — Content pipeline (planned)
- Seed-course text-first import, clips/video-derived asset manifests, Seed
  Book/SeedPress Book content, publication/version/SLA workflows.

### F4 — Portal integration (outside this plan)
- `seed-lang.com` docs/KB/CMS/search/theme consume `library`/`lms`; see
  `../../seed-lang.com/docs/PRD.md`.

## 7. Cross-cutting acceptance gates

- Every write route: RBAC + CSRF + validation + negative tests + audit.
- Every published content item: review record with `approve` and all required
  automated gates green; human override audited.
- Tenant isolation: explicit `tenant_id` predicates + FORCE RLS; tests with
  non-superuser role and cross-tenant denial.
- S3/MinIO test for upload >500 KB, multipart/video, Range, privacy,
  checksum, backup/restore; fail closed without S3.
- No new `.sh`/`.py` scripts; tools/tests in Seed `.sd` with `testkit` where
  applicable.
- Docs updated together: `README.md`, `AGENTS.md`, `seedpress.md`,
  `docs/PRD.md`, `docs/SPECS.md`, `docs/ROADMAP.md`, `docs/CODEMAP.md`,
  `docs/SECURITY.md` when security surface changes.

## 8. Open decisions / risks

- Exact S3 presigned implementation in Seed's pure HTTP client (query signing,
  expiry, streaming proxy fallback) must be validated with MinIO/AWS before F1
  acceptance.
- PDF/EPUB generation and metadata tooling (external dependency vs pure
  library) and whether generated PDFs are stored immutably in S3.
- Video processing (transcoding, HLS/DASH vs progressive MP4 with Range) and
  multi-audio/subtitle packaging; avoid building a media transcoder in MVP.
- `zh-Hans` terminology glossary and translation workflow; initial locales
  `en`, `pt-BR`, `es`, `zh-Hans` with fallback `en`.
- Certificate PDF template/signature/verification policy (free MVP, no legal
  certification claim).
- Review agent model/provider, rate limits, cost budget and human review
  ownership.
- Whether `lms` learning paths are MVP or F3; no cohorts in any MVP.
