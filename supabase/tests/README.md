# SQL tests

`npm run test:sql` validates the schema without touching a Supabase project. It
runs the real SQL files against [PGlite](https://pglite.dev), an in-process
Postgres build, inside a throwaway database.

## What it checks

The schema is built twice, because the rebuild must support two shapes:

1. **Clean install** — `supabase/SETUP.sql` and `supabase/PHASES_3_6_SETUP.sql`
   apply to an empty database, then every migration runs.
2. **Live upgrade** — `fixtures/live-shape.sql`, a read-only snapshot of the
   production catalog (44 tables, real keys, policies and function signatures),
   is loaded first. Only the rebuild migrations (`20261203000000` onwards) run
   on top of it, because production already contains the older objects.

For each scenario:

1. **Idempotency** — the migration chain is replayed three times. A migration
   that adds a constraint or inserts a row twice fails here instead of halfway
   through `db push`.
2. **Verification** — `docs/sql/10_post_migration_verification.sql` runs as the
   operator would run it.
3. **Behaviour** — `smoke.mjs` seeds a small fixture and asserts the contracts
   that matter:
   - a free exam starts, resumes with the same server deadline, saves answers,
     scores, and refuses a second submission;
   - the correct answer is hidden until the attempt is submitted;
   - materials are readable across academic levels, but inactive legacy
     material is never served;
   - reading progress round-trips;
   - a level change needs admin approval, is audited, and rejects a second
     pending request;
   - notifications only reach the targeted level;
   - unpublished competition results are invisible to students but visible to
     admins, and publication notifies participants;
   - a student cannot read another level's competition feed;
   - `register_for_competition` and `handle_new_user` accept Grade 9–11 by name;
   - the offline manifest and the configurable fee defaults exist.

On the live-shaped run, `live-preservation.mjs` additionally seeds production
style rows before the migrations, then proves profiles, courses, competitions,
registrations, payments, payouts, exams, sessions, answers, results, materials,
notifications, audit rows, RLS and live-only RPCs are all still there and
unchanged.

## What it does not check

PGlite has no Supabase Auth, PostgREST, or real Storage. RLS is not exercised
(the harness connects as a superuser) and `auth.uid()` is stubbed. Policies,
grants, and storage rules still need a staging project — see
[`../../docs/sql/10_post_migration_verification.sql`](../../docs/sql/10_post_migration_verification.sql).

## Adding a migration

Add the file to `migrationFiles` in `lib.mjs` in timestamp order. Keep the list
in sync with `supabase/migrations/`; a migration that is not listed is not
tested. Rebuild migrations (those that run on the live snapshot) must also be
added to `rebuildMigrationFiles`, which excludes the older clean-schema-only
migration.

## Live audits

Two read-only scripts inspect the linked project:

| Command | Needs | Gives |
|---|---|---|
| `npm run audit:live` | `SUPABASE_DB_URL`/`SUPABASE_DB_PASSWORD`, or the `.temp` files | full schema: tables, columns, constraints, indexes, policies, grants, function bodies |
| `npm run audit:openapi` | a **secret** API key in `.env.local` | exposed tables/columns and RPC signatures only |

`audit:live` resolves credentials in this order:

| Value | Sources, first match wins |
|---|---|
| URL | `SUPABASE_DB_URL` → `supabase/.temp/pooler-url` |
| Password | the URL's password → `SUPABASE_DB_PASSWORD` → `supabase/.temp/db-password` |

It runs inside one `READ ONLY` transaction (a savepoint per statement, so one
bad statement does not abort the rest), refuses any statement that does not
start with `select`, `with`, `do`, `show`, `explain`, `table` or `values`, and
writes `docs/sql/live_audit_output.txt` (git-ignored). Credentials are never
printed, and are scrubbed from errors and output. Set `AUDIT_SQL_FILE` to run a
different read-only audit file.

When a statement fails, the output records its statement number, label,
SQLSTATE, message, detail and hint, rolls back to that statement's savepoint,
and continues with the next statement. The process still exits 1 at the end and
lists every failure under `## Failures`.

The 2026-12-03 run, and the changes the migrations need before they can be
pushed, are in `docs/LIVE_SCHEMA_FINDINGS.md`.

Set the password for one shell session rather than committing it:

```powershell
$env:SUPABASE_DB_PASSWORD = '...'
npm run audit:live
Remove-Item Env:\SUPABASE_DB_PASSWORD
```

Or write it to the git-ignored `supabase/.temp/db-password`:

```powershell
Set-Content supabase\.temp\db-password -Value '...' -NoNewline
npm run audit:live
Remove-Item supabase\.temp\db-password
```

The publishable key cannot read PostgREST's OpenAPI document (Supabase now
requires a secret key for it), which is why `audit:openapi` needs one.
