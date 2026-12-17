# LLM-assisted change workflow

Use an LLM to help make a small, reviewable change. Keep the developer
responsible for requirements, security decisions, and accepting the diff.

1. Read docs/CODEMAP.md and the relevant module README before asking for a
   change. Identify the route key, handler, permission, persistence function,
   and migration that own the behavior.
2. State the expected behavior and rejection cases. For authentication or
   authorization changes, trace both the browser route and any corresponding
   API route. Never treat hidden controls as access control.
3. Ask for the smallest change that preserves existing contracts. Keep
   business logic in application modules. Put reusable Seed capabilities in
   seed-libs first and vendor the reviewed package snapshot.
4. Inspect every changed file and the complete diff. Confirm the change does
   not include secrets, generated binaries, unrelated formatting, or weakened
   authorization. Check that migration changes preserve existing data.
5. Verify the dependency lock and compile the project:
   
       tools/build.sd

6. Run the relevant application tests and review their output before accepting
   the change. For the framework example:

       SEEDC=/opt/sandbox/seed-lang/.build/seedc
       "$SEEDC" --check tests/seed_web_test.sd
       "$SEEDC" tests/seed_web_test.sd build/seed-web-test
       build/seed-web-test

   Add integration coverage when a change affects real HTTP or PostgreSQL
   behavior.
7. Summarize behavior changed, files touched, verification performed, and
   remaining risks in the commit or review description.

Do not ask an agent to approve or merge its own changes. Review the final diff
and make the acceptance decision yourself.
