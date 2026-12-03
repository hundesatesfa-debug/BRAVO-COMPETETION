# Live schema audit — findings

Audit date: 2026-12-03
Project: `fngwnmbpjxfjplqsddhr` (BRAVO)
Connection: session pooler, PostgreSQL wire protocol
Tool: `npm run audit:live` (read-only transaction, see `supabase/tests/README.md`)

The run completed with zero errors and changed nothing: the whole audit executes inside
`BEGIN READ ONLY`. Raw output is in `docs/sql/live_audit_output.txt` (git-ignored because
it contains live function bodies).

## Headline

The live database has **no migration history** and its level/stream model is **bigint**,
while the checked-in base schema uses **text codes**. The 7 rebuild migrations cannot be
pushed as they are: several statements fail at creation time on the live column types.
Nothing has been applied.

## 1. Migration history is empty

```sql
select version, name from supabase_migrations.schema_migrations;  -- 0 rows
```

The live database was built by running SQL by hand. `supabase db push` would try to replay
all 14 pre-existing files (`202611010001` … `20261130130000`) against objects that already
exist, and would stop on the first `create table` without `if not exists`.

A baseline (`supabase migration repair --status applied …`, or equivalent rows in
`schema_migrations`) is required **before** any push.

## 2. Level / stream model differs

| Object | Live | Checked-in SQL (`SETUP.sql`) |
|---|---|---|
| `academic_levels.id` | `bigint`, 2 rows: `1 = Grade 12`, `2 = Freshman` | `text` codes: `grade_9` … `freshman` |
| `academic_levels.sort_order` | absent | `smallint not null unique` |
| `streams.id` | `bigint`, `1 = Natural`, `2 = Social` | `text`: `natural_science`, `social_science` |
| `profiles.academic_level_id` | `bigint` FK | `text` FK |
| `profiles.academic_level` | **absent** | `text not null` FK |
| `profiles.stream` | **absent** | `text` FK |
| `courses.academic_level`, `courses.stream` | `bigint` FK | `text` FK |
| `competitions.academic_level`, `competitions.stream` | `text` codes (`grade_12`, `natural_science`) | same |

Competitions therefore already use text codes, but profiles and courses use numeric ids.

### Consequences already visible in production

- Only Grade 12 and Freshman exist. **Grade 9, 10 and 11 cannot be registered**:
  `handle_new_user()` hardcodes `1` and `2` and raises `Please select a valid academic level.`
  for anything else.
- `register_for_competition()` hardcodes the same two ids, so a new level would also be
  rejected at registration.
- The frontend already tolerates both shapes for profiles (`lookupClassificationName`), but
  the new onboarding code writes `academic_level_id: 'grade_9'` into a `bigint` column.

## 3. Tables that exist live but not in repo SQL

Nine tables are live-only and the frontend/legacy RPCs depend on them:

- `academic_exam_schedules`
- `academic_exam_sessions`
- `academic_exam_session_questions`
- `academic_exam_session_answers`
- `exam_library`
- `exam_library_questions`
- `exam_library_stream_access`
- `competition_round_secrets`
- `examination_answer_keys`

`examinations.exam_library_id` (uuid, FK to `exam_library`) is also live-only.

Their columns are in audit section 17. They must be captured as a migration before any
clean bootstrap is expected to match production.

## 4. Functions that exist live but not in repo SQL

`admin_financial_report`, `admin_review_competition_payment`, `admin_save_competition`,
`admin_save_exam_library`, `admin_set_competition_status`, `admin_set_student_status`,
`bravo_is_admin`, `bravo_set_updated_at`, `register_for_competition`,
`rls_auto_enable`, `submit_competition_payment`.

Live signatures that matter for the rebuild:

| Function | Live signature | Repo handling |
|---|---|---|
| `has_role` | `(uuid, text)` — already present | `create or replace`, compatible |
| `get_competition_feed` | `()` | dropped and recreated as `(text default null)`, fine |
| `admin_send_notification` | `(uuid, text, text, text) -> integer` | repo drops a **different** 6-arg signature; the live 4-arg overload would survive and bypass level targeting |
| `get_student_academic_exam_feed` | `()` | dropped/recreated, fine |
| `finalize_competition_results` | does not exist live | new, fine |

## 5. Key columns the rebuild expects but live lacks

Expected before the rebuild (normal — the migrations add them):

`profiles.academic_track`, `profiles.onboarding_completed`, `academic_materials.subject_id`,
`academic_materials.material_type`, `academic_materials.status`,
`examinations.access_type`, `examination_sessions.attempt_number`,
`question_bank.question_type`, `notifications.academic_level`, `audit_logs.request_id`,
`competitions.program_type`, `competitions.results_status`,
`competitions.results_published_at`.

## 6. Why the 7 migrations fail on live today

| Migration | Statement | Failure |
|---|---|---|
| `20261204090000` | `current_level()` selects `profile.academic_level` | column does not exist |
| `20261204090000` | `subjects.academic_level text references academic_levels(id)` | `text` vs `bigint` FK is impossible |
| `20261204090000` | `subjects.stream text references streams(id)` | `text` vs `bigint` FK |
| `20261204090000` | `academic_level_change_requests.* references academic_levels/streams` | same type mismatch |
| `20261204090100` | `academic_materials.academic_level text references …` | same |
| `20261204090200` | `examinations.academic_level`, `offline_examinations.level_id text references …` | same |
| `20261204090400` | `notifications.academic_level`, `notification_campaigns.audience_level text references …` | same |
| `20261204090500` | `normalize_level(coalesce(profile.academic_level_id, profile.academic_level))` | `coalesce(bigint, text)` cannot be matched |
| `20261204090500` | `where id = v_requested` / `where id = p_requested_stream` | `bigint = text` has no operator |
| `20261204090500` | `update profiles set academic_level_id = requested_level` | `bigint := text` |
| `20261204090500` | `drop function admin_send_notification(text,text,text,text,uuid,uuid[])` | live 4-arg overload survives |
| `20261203120000` | `update academic_levels set track_id … lower(id)` | `lower(bigint)` does not exist |
| `20261203120000` | index on `(track_id, sort_order)` | `sort_order` absent live |
| `20261203120000` | `student_materials.academic_level text references …` | type mismatch |

## 7. Proposed compatibility layer (additive)

> **Superseded 2026-12-04.** This section records the first proposal. The final
> design does **not** add `profiles.academic_level`; it resolves the level from
> `academic_level_id` with `level_code_for_user()`. The helper migration is
> `20261203000000_classification_helpers.sql`. Policy reconciliation and the
> preserved legacy exam RPCs are documented in
> [`LIVE_SCHEMA_COMPATIBILITY.md`](./LIVE_SCHEMA_COMPATIBILITY.md) and
> [`COMPATIBILITY_MATRIX.md`](./COMPATIBILITY_MATRIX.md).

1. **New migration `20261203000000_classification_helpers.sql`**, applied before
   `20261203120000`:
   - define `normalize_level(text)` and `normalize_stream(text)`;
   - add `profiles.academic_level text` when missing, backfill it from
     `academic_level_id → academic_levels.name`, and keep it in sync with a trigger on
     `academic_level_id`;
   - seed missing `Grade 9`, `Grade 10`, `Grade 11` rows, type-aware (numeric ids on live,
     text codes on a fresh database);
   - replace `handle_new_user()` so any level is resolved by name instead of hardcoded ids;
   - replace `register_for_competition()` with the same lookup so levels 3–5 can register.
2. **Remove `references public.academic_levels(id)` / `streams(id)`** from new *text*
   level columns (subjects, level requests, materials, examinations, notifications,
   student materials). Keep the text values normalized; enforce with a `normalize_level`
   check instead of an impossible FK.
3. **Rewrite `current_level()` and the level-change RPCs** to use `profiles.academic_level`
   (the synced text column) and to resolve ids with `academic_levels.id` joins, never text
   assignment into an id column.
4. **Drop the live `admin_send_notification(uuid, text, text, text)` overload** so the new
   level-targeted version is the only one.
5. **Fix `20261203120000`**: `lower(name)` instead of `lower(id)`, index `(track_id)` only,
   and no text FKs.
6. **Baseline old versions**, then push only `20261203000000`, `20261203120000` and
   `20261204090000`…`20261204090600`.

None of this drops a table, column or row. The only data writes are the level backfill and
the three new levels.

## 8. Data health

The audit found no damage:

- competitions without level: 0
- results without snapshot: 0
- duplicate registrations: 0
- duplicate payment references: 0
- 15 profiles, 3 competitions, 10 courses, 1 material (inactive)

## 9. Audit failure record

The first live run stopped on one statement:

| Field | Value |
|---|---|
| Statement | 12 of 16 (`13) Orphaned / suspicious data`) |
| SQL | `select count(*) from public.profiles where academic_level is null` |
| SQLSTATE | `42703` |
| Message | `column "academic_level" does not exist` |
| Hint | `Perhaps you meant to reference the column "profiles.academic_level_id".` |

Cause: the audit assumed the checked-in `profiles.academic_level` column, which is one of
the live drift findings above. The script now records statement number, SQLSTATE, message,
detail and hint for every failure, rolls back to a savepoint and continues; section 13
also guards on the column, so the audit completes. Reproducing the original query through
`AUDIT_SQL_FILE` confirms the record and the savepoint recovery.

## 10. Apply gate

Nothing is applied. Before applying:

1. adapt the migrations as in section 7 and re-run `npm run test:sql`;
2. take a database backup / confirm the dashboard backup;
3. baseline the 14 old versions;
4. apply in order, then run `docs/sql/10_post_migration_verification.sql`;
5. re-run `npm run audit:live` and diff against this document.
