# BR@VO live-schema compatibility

Live project: `fngwnmbpjxfjplqsddhr` (BRAVO)  
Prepared: 2026-12-04  
Status: **prepared and tested locally; nothing applied to production.**

This document explains how the rebuild was adapted to the live database, what
was proved locally, and what still needs an explicit operator decision. The
per-object table is in [`COMPATIBILITY_MATRIX.md`](./COMPATIBILITY_MATRIX.md);
the test evidence is in [`MIGRATION_TEST_REPORT.md`](./MIGRATION_TEST_REPORT.md).

## 1. What the live database actually is

The live database has no migration history and was built by running SQL by
hand. It is **not** the clean schema in `supabase/SETUP.sql`:

| Area | Live | Checked-in clean schema |
|---|---|---|
| `academic_levels.id` | `bigint` identity; only `1 = Grade 12`, `2 = Freshman` | text codes `grade_9` … `freshman` |
| `streams.id` | `bigint`; `1 = Natural`, `2 = Social` | text codes |
| `profiles` | `academic_level_id`, `stream_id` (bigint FK); no text level/stream, no `updated_at` | text `academic_level`, `stream` |
| `courses` | bigint level/stream | text |
| `competitions` | text level/stream codes | text |
| `competition_rounds` | `exam_library_id NOT NULL`, `legacy_examination_id` | `examination_id` |
| Exam tables | live `exam_library*` / `academic_exam_*` tables plus `examinations` | `examinations` only |
| Policies | 71 named policies (`competitions_read`, `results_read`, `materials_read`, …) | different names |

The full audit is in [`LIVE_SCHEMA_FINDINGS.md`](./LIVE_SCHEMA_FINDINGS.md);
the raw catalog and live function bodies are in
`docs/sql/live_audit_output.txt` (git-ignored).

## 2. Design rule used for every change

> Reuse what live already has. If a new value is needed, derive it; do not add a
> second column that can disagree with the existing one.

Consequences:

- **No `profiles.academic_level` text column was added.** The earlier audit
  proposed adding and backfilling it. The final design uses
  `level_code_for_user(uuid)`, so the bigint column stays the single source of
  truth on live and the text column stays the single source of truth on a clean
  install.
- **No text→bigint foreign key was created.** The new text-bearing tables
  (`subjects`, `academic_level_change_requests`, `academic_materials`,
  `examinations`, `question_bank.level_id`, `offline_examinations`,
  `notifications`, `notification_campaigns`, `student_materials`) validate with
  `normalize_level(value) = value`, and resolve names through lookups at runtime.
- **Live tables and rows are never dropped.** Every new table is
  `create table if not exists`; every new column is `add column if not exists`.
- **Live policies are not replaced to make room for rebuild policies.** Rebuild
  policies are created only when the live equivalent is absent.

## 3. Migration chain

Apply order on live:

| # | File | Why |
|---|---|---|
| 1 | `20261203000000_classification_helpers.sql` | `normalize_level`, `normalize_stream`, `level_code_for_user`, `stream_code_for_user`, `set_updated_at` |
| 2 | `20261203120000_learning_tracks_imports_and_shared_materials.sql` | academic tracks, missing Grade 9–11 rows, `academic_track`, offline exams, shared materials |
| 3 | `20261204090000_reference_profiles_and_level_requests.sql` | subjects, profile preferences, `handle_new_user`, `register_for_competition`, level-change requests, `set_my_academic_level` |
| 4 | `20261204090100_materials_reading_and_versions.sql` | material lifecycle/versioning, reading progress |
| 5 | `20261204090200_examinations_free_attempts_and_question_types.sql` | free exams, attempt metadata, question types, competition rounds |
| 6 | `20261204090300_competitions_programs_publication.sql` | program types, result review/publication, corrections |
| 7 | `20261204090400_notifications_audit_and_sync.sql` | level targeting, campaigns, audit fields, offline manifest |
| 8 | `20261204090500_core_rpcs.sql` | level/material/exam/competition/notification RPCs |
| 9 | `20261204090600_seed_configurable_settings.sql` | default fees/settings, `on conflict do nothing` |

The older migrations (`202611010001` … `20261130130000`) already exist as
objects in production. **Do not run them on live.** Baseline them as applied,
then apply the nine files above. `20261130130000` is deliberately excluded from
the live-shaped test for the same reason.

`20261130130000` was edited only to use `has_role(_user_id, _role)` parameter
names so a clean install can still `create or replace` it; that change is not
part of the live upgrade.

## 4. How each shape difference is handled

### 4.1 Level and stream codes

`normalize_level(text)` maps every spelling seen in the app (`Grade 9`,
`grade 9`, `grade_9`, `university freshman`, …) to one of `grade_9`,
`grade_10`, `grade_11`, `grade_12`, `freshman`.

`level_code_for_user(uuid)`:

1. inspects `information_schema.columns` for `profiles.academic_level_id`;
2. if present, joins `academic_levels` on the bigint id and normalizes the name;
3. otherwise normalizes `profiles.academic_level`.

`stream_code_for_user(uuid)` does the same for `stream_id` / `stream` and
`streams`.

This is why the rebuild RPCs work on both shapes without a new column.

### 4.2 Seeding Grade 9–11

`20261203120000` detects `academic_levels.id` type. On bigint it inserts names
without ids (the identity sequence assigns them); on text it inserts explicit
codes. It checks `normalize_level(existing.name)` first, so the live
`Freshman` row is not duplicated when the migration asks for
`University Freshman`. Existing ids 1 and 2 are never changed.

### 4.3 New users

Live `handle_new_user()` accepted only `grade_12` / `grade 12` / `freshman`,
hardcoded ids 1/2, required a school for level 1, and validated
`+251[79][0-9]{8}`. The replacement:

- resolves any level name through `normalize_level` and `academic_levels`;
- writes `academic_level_id` when that column exists and `academic_level`
  when that column exists (or both, if both exist);
- keeps the phone pattern, school requirement for high-school levels, and
  `user_roles` insert;
- creates the profile with dynamic SQL so a column that does not exist is
  never referenced.

### 4.4 Competition registration

Live `register_for_competition(uuid)` mapped ids 1/2 to
`grade_12` / `freshman` and `natural` / `social`, so Grade 9–11 could never
register. The replacement resolves the user's level and stream by name, keeps
the live checks (signed in, active account, registration window, participant
limit, existing registration returned instead of duplicated), and grants
execute only to `authenticated`.

### 4.5 Onboarding writes

The browser must not know whether `academic_level_id` is bigint or text.
`set_my_academic_level(p_level text, p_university text)` resolves the level id
server-side and updates only the columns that exist. The frontend calls this
RPC first and keeps the old table update only as a pre-migration fallback.

**Deployment order matters:** apply the migrations before deploying the
frontend. The pre-migration fallback cannot write a Grade 9–11 code into the
live bigint column.

## 5. RLS and policy reconciliation

The rebuild adds narrower policies for level-targeted competitions, published
results, published materials, admin audit access, notification campaigns and
competition rounds. Production already has policies that cover the same tables
under different names.

Because RLS policies are permissive and OR-ed together, adding a narrower
duplicate **does not narrow anything**; it only adds dead weight. The migration
therefore:

- keeps every live policy untouched;
- skips the rebuild policy when the live equivalent exists
  (`competitions_read`, `results_read`/`results_admin`,
  `materials_read`/`materials_admin`, `notifications_read`/`notifications_admin`,
  `audit_logs_admin`, `competition_rounds_admin`/`competition_rounds_student_read`);
- still adds the one policy production lacks: a student may update
  `notifications.read_at` on their own row.

`npm run test:sql` asserts that no seeded policy disappears on the live-shaped
run.

### Resulting production deltas (important)

These are the places where the live policy is **broader** than the rebuild
policy, so the rebuild rule is not enforced at the table boundary on the live
shape. The RPCs still enforce it; direct PostgREST reads do not.

| Table | Live policy | Rebuild intent | Effect on live |
|---|---|---|---|
| `competitions` | Any non-draft competition readable by any authenticated user | Only non-draft, non-cancelled, non-archived rows for the user's level | A student can still read another level's or a cancelled competition directly. `get_competition_feed` filters correctly. |
| `competition_results` | A student can read their own result rows | Only when `results_status in ('published','corrected')` | A student can read their own unpublished result directly. `get_competition_leaderboard` hides it. |
| `academic_materials` | `active = true` readable | `status = 'published' and active` | Inactive rows are moved to `archived`, so the old row is safe; an `active` row that is `draft` would still be visible directly. |
| `competition_rounds` | Eligible registration required | Visible competition | Live is **stricter**, so nothing is loosened. |

If DB-level enforcement is required, the operator must approve replacing those
four live policies with the rebuild definitions. That is a deliberate manual
decision, not an automatic migration step.

## 6. RPC compatibility

| RPC | Live | Rebuild action |
|---|---|---|
| `has_role(uuid, text)` | Exists, security definer | `create or replace` with matching parameter names |
| `handle_new_user()` | Hardcoded ids | Replaced, name-based |
| `register_for_competition(uuid)` | Hardcoded ids | Replaced, name-based |
| `admin_send_notification(uuid, text, text, text)` | Exists, bypasses targeting | **Dropped**; new 6-arg level-aware version installed |
| `get_competition_feed()` | Exists, no args | Replaced by `get_competition_feed(p_level text default null)`; a no-arg call still resolves |
| `get_student_academic_exam_feed()`, `start_academic_exam(uuid)`, `get_academic_exam_session(uuid)`, `save_academic_exam_answer(uuid, smallint, text)`, `submit_academic_exam(uuid)` | Live bodies read `exam_library*` / `academic_exam_*` | **Preserved on live** (created only when absent). Live exams keep working. New free exams use the new `*_free_examination` / `*_exam_attempt` RPCs. |
| `submit_competition_payment(...)` | Live signature | Untouched |
| Other live-only admin RPCs | Live bodies | Untouched |

The test fixture stores live-only functions as **signature stubs** (no
production body is committed). Tests therefore prove that the migration does
not drop or replace them, not that their live bodies are correct.

## 7. Data preservation

The live-shaped test seeds a representative production slice **before** the
migrations:

- 3 profiles using the real bigint ids `1` and `2`, with school/university
  details and `user_roles`;
- 2 courses, 2 competitions, 2 registrations, 1 verified payment;
- 1 examination, 1 question-bank row, 1 submitted session, 1 question snapshot,
  1 answer;
- 1 result snapshot, 1 competition result, 1 payout;
- 1 inactive academic material, 1 notification, 1 audit row, 2 settings rows.

After three full migration replays it asserts 45 facts, including:

- every row count is unchanged except the three intentionally added levels and
  the seeded settings defaults;
- original level ids 1 and 2 still map to `Grade 12` and `Freshman`;
- profile ids, names, phone, school, university, department, level and stream
  are unchanged;
- competition level/stream, registration status, payment amount/reference/
  status, result scores/rank/reward and payout are unchanged;
- exam session score/counts, answer and question snapshot are unchanged;
- the inactive material stays inactive **and** becomes `archived`, so it never
  enters the feed;
- notification body/category/read state and audit details are unchanged;
- an admin-configured fee is not overwritten by the seed;
- every original policy still exists and RLS is still enabled;
- the live-only RPCs and the stale 4-arg notification overload behave as
  intended.

## 8. Unresolved risks and manual decisions

Nothing below has been executed against live. Each item needs an explicit
decision before the production apply.

### R1 — `competition_rounds.exam_library_id` is `NOT NULL` on live

The live table requires an `exam_library_id` for every round. The rebuild table
expects `examination_id`. `create table if not exists` leaves the live table
alone, so any new round insert that follows the rebuild shape will fail on the
live `NOT NULL` constraint.

Options:

1. relax the live constraint
   (`alter column exam_library_id drop not null`) — a schema change, no data
   change;
2. keep the constraint and require admin code to create an `exam_library` row
   first;
3. add a compatibility column and a trigger that copies the library id.

**Recommendation:** option 1, approved separately, because no current frontend
code inserts rounds (verified by search) and the live student policy is
registration-gated. Until then, do not create rounds through the rebuild path.

### R2 — legacy exam library content is not migrated

Live academic exams live in `exam_library` / `academic_exam_schedules`; the
rebuild free-exam feed reads `examinations`. The five legacy RPCs are preserved
on the live shape, so the current exam screen keeps working. But a library exam
will not appear in `get_free_exam_feed` until it is copied into
`examinations`.

**Recommendation:** keep the preserved RPCs for the current UI; add a one-off,
reviewed backfill (or a read-only compatibility view) only after confirming how
many rows exist. The audit has not counted them.

### R3 — four live policies are broader than the rebuild rules

Described in §5. This is intentional preservation, not an accident. If the
product requirement is “a student must not see another level's competition or an
unpublished result even through PostgREST”, those four policies must be
replaced. That is an RLS change and needs approval.

### R4 — dropping `admin_send_notification(uuid, text, text, text)`

The 4-arg overload bypasses level targeting and is not called by the current
frontend (verified by search). An older deployed client could still call it.
The new 6-arg RPC is installed. If an old client must keep working, do not drop
the overload; instead keep it and document that it is legacy.

### R5 — baseline accuracy

`schema_migrations` is empty. The baseline must mark the 13 pre-existing files
(`202611010001` … `20261130130000`) as applied. A wrong baseline is the most
likely cause of `db push` trying to replay an old `create table`.

Because the Supabase CLI is unavailable on this machine, baseline with
`supabase migration repair --status applied …` on a machine that has the CLI, or
insert the version rows directly after checking the table shape. Do not baseline
any `20261203…` / `20261204…` file.

### R6 — live-only objects are not committed as definitions

The fixture captures 44 tables, 71 policies and 31 function signatures from
production, but not the bodies of the 11 live-only RPCs or the definitions of
the live-only exam tables. A clean install therefore does not reproduce
production exactly. This does not block the live upgrade (the objects already
exist and are preserved), but it blocks a “clean install is byte-identical to
production” claim.

**Recommendation:** export those definitions into a dedicated
`20261205000000_live_only_objects.sql` after reviewing them, or accept that the
clean install is a supported subset.

### R7 — client assumptions

Two assumptions are not observable from the database:

- no deployed client calls `admin_send_notification` with the old 4-arg
  signature;
- the live storage policy names match the checked-in SQL.

Check the deployed bundle and `storage.objects` policies on staging before
applying.

### R8 — RLS is not exercised by the local harness

PGlite runs as a superuser and stubs `auth.uid()`. Policies, grants and storage
rules are compiled and preserved, but not behaviourally tested. The
`docs/sql/10_post_migration_verification.sql` script checks presence; a staging
project with real JWTs must check access.

## 9. Apply procedure (after approval only)

1. Confirm the latest dashboard backup / PITR window; record the restore point.
2. Run `npm run audit:live` again and archive the output; diff against
   `LIVE_SCHEMA_FINDINGS.md`.
3. Baseline the 13 old migration versions as applied (see R5).
4. Apply `20261203000000` through `20261204090600` **in order**, one file per
   transaction, with the SQL Editor or a pooled `psql` session.
5. Run `docs/sql/10_post_migration_verification.sql`; every row must report the
   expected object, and the hard assertions must not raise.
6. Re-run `npm run audit:live`; confirm no table/column/policy disappeared and
   compare row counts.
7. Smoke-test with real authenticated users on staging first: sign-up on
   Grade 9–11, onboarding, registration, payment, free exam, material read,
   notification, level-change request.
8. Only then deploy the frontend build.

Stop on the first error. Each migration file begins `begin;` and ends
`commit;`, so a failed statement rolls back that file. Do not continue with the
next file after a failure.

## 10. Rollback

- The rebuild files contain no `drop table` and no `drop column` of existing
  data.
- A failed file rolls back as a whole.
- To undo a function, restore its previous definition from
  `docs/sql/live_audit_output.txt` with `create or replace function`.
- `admin_send_notification(uuid, text, text, text)` can be restored from the
  same audit output if an old client needs it.
- Do not drop the new columns or tables without a verified backup and explicit
  approval; dropping a column discards data.

## 11. Files changed for compatibility

- `supabase/migrations/20261203000000_classification_helpers.sql` (new)
- `supabase/migrations/20261203120000_learning_tracks_imports_and_shared_materials.sql`
- `supabase/migrations/20261204090000_reference_profiles_and_level_requests.sql`
- `supabase/migrations/20261204090100_materials_reading_and_versions.sql`
- `supabase/migrations/20261204090200_examinations_free_attempts_and_question_types.sql`
- `supabase/migrations/20261204090300_competitions_programs_publication.sql`
- `supabase/migrations/20261204090400_notifications_audit_and_sync.sql`
- `supabase/migrations/20261204090500_core_rpcs.sql`
- `supabase/migrations/20261204090600_seed_configurable_settings.sql`
- `supabase/migrations/20261130130000_category_scaling_and_leaderboard.sql`
  (`has_role` parameter names only)
- `src/lib/onboarding.js`, `src/lib/academic.js`, `src/context/AuthContext.jsx`
- `supabase/tests/` (fixture generator, live-shape fixture, preservation test,
  shape-aware smoke tests)
- `docs/PHASE_1_AUDIT.md`, `docs/PHASE_2_BLUEPRINT.md`, `docs/API_SPEC.md`,
  `docs/SQL_IMPLEMENTATION_PLAN.md`, `docs/LIVE_SCHEMA_FINDINGS.md`,
  `docs/COMPATIBILITY_MATRIX.md`, `docs/MIGRATION_TEST_REPORT.md`,
  `docs/sql/00_live_schema_audit.sql`,
  `docs/sql/10_post_migration_verification.sql`
