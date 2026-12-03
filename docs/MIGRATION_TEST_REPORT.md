# Migration test report

Date: 2026-12-04  
Harness: `npm run test:sql` — PGlite (in-process PostgreSQL), throwaway database  
Production: **not touched**; no migration was executed against
`fngwnmbpjxfjplqsddhr`.

## Commands

```bash
npm run test:sql     # schema, idempotency, data preservation, behaviour
npm run build        # frontend compile
npm run audit:live   # read-only production audit (16 statements)
```

## Result

| Check | Result |
|---|---|
| Clean-install chain (3 replays) | **PASS** |
| Live-shaped chain (3 replays) | **PASS** |
| Post-migration verification script | **PASS** (9 statements) |
| Functional assertions | **PASS** — 37 clean / 36 live |
| Data-preservation assertions | **PASS** — 45 |
| Failed assertions | **0** |
| `npm run build` | **PASS** (Vite, 1688 modules; existing chunk-size warning only) |
| `npm run audit:live` | **PASS** (read-only, 16 statements, no errors) |

Full output: `ALL SQL TESTS PASSED`.

## Scenario 1 — clean install

Bootstrap:

- `supabase/SETUP.sql` (121 statements)
- `supabase/PHASES_3_6_SETUP.sql` (79 statements)

Migrations, replayed three times:

| File | Statements |
|---|---|
| `20261130130000_category_scaling_and_leaderboard.sql` | 38 |
| `20261203000000_classification_helpers.sql` | 15 |
| `20261203120000_learning_tracks_imports_and_shared_materials.sql` | 71 |
| `20261204090000_reference_profiles_and_level_requests.sql` | 53 |
| `20261204090100_materials_reading_and_versions.sql` | 53 |
| `20261204090200_examinations_free_attempts_and_question_types.sql` | 42 |
| `20261204090300_competitions_programs_publication.sql` | 23 |
| `20261204090400_notifications_audit_and_sync.sql` | 28 |
| `20261204090500_core_rpcs.sql` | 82 |
| `20261204090600_seed_configurable_settings.sql` | 2 |

The third replay proves every file is repeatable (no duplicate table, column,
constraint, index, policy, function or seed row).

## Scenario 2 — live-shaped upgrade

Setup: `supabase/tests/fixtures/live-shape.sql`, generated read-only from the
production catalog by `supabase/tests/generate-live-fixture.mjs`.

- 44 tables
- 71 policies
- 31 function signatures (stubs only; no production bodies committed)
- 713 SQL statements

Only the rebuild files run (`20261203000000` … `20261204090600`), because
production already contains the older objects. `20261130130000` is deliberately
excluded.

Before the migrations, `live-preservation.mjs` seeds 30 rows in the production
shape:

- 3 profiles on bigint level/stream ids `1` and `2`, plus `user_roles`;
- 2 courses, 2 competitions, 2 registrations, 1 verified payment;
- 1 examination, 1 question-bank row, 1 submitted session, 1 question snapshot,
  1 answer;
- 1 result snapshot, 1 result, 1 payout;
- 1 inactive material, 1 notification, 1 audit row, 2 settings rows.

After three replays, the 45 preservation assertions cover:

- **Row counts** — all 20 checked tables unchanged except three intentionally
  added levels and the seeded settings defaults.
- **Profiles** — id, name, phone, school, university, department, numeric level
  and stream unchanged; `academic_track` derived as `high_school`.
- **Reference data** — level ids 1/2 still `Grade 12`/`Freshman`; Grade 9–11
  added; streams untouched.
- **Competitions** — title, text level/stream and status unchanged; new
  `results_status` defaults to `pending`.
- **Registration/payment** — status and amount/reference/status unchanged.
- **Results** — scores, rank, winner flag and reward unchanged; payout
  unchanged.
- **Exams** — session score/counts/status, answer and question snapshot
  unchanged.
- **Materials** — the inactive legacy row stays inactive, becomes `archived`,
  and is never served.
- **Notifications/audit/settings** — body/category/read state, audit details and
  admin-configured fee unchanged.
- **RLS** — every table still has RLS, no seeded policy disappeared.
- **RPCs** — live-only signatures survive; the stale 4-arg
  `admin_send_notification` is gone; the new level-aware RPC exists; the five
  live academic-exam RPCs keep their signatures.

## Functional coverage (both scenarios unless noted)

- Free exam: start, resume with the same deadline, load questions, hide the
  correct answer, save answers, score, idempotent submit, expose correctness
  after submit.
- Legacy academic-exam wrappers: only on the clean shape (on live the five
  production RPCs are preserved; the test asserts their signatures instead).
- Materials: a Grade 10 student can read Grade 9 material; the feed returns all
  published material without a level; reading progress round-trips.
- Level changes: pending request, second request rejected, student cannot
  self-approve, admin approval updates the profile and writes an audit row.
- Notifications: level targeting; the other level receives nothing.
- Competition results: unpublished leaderboard empty for students, visible to
  admins, publication notifies participants and the published leaderboard is
  visible.
- Competition level isolation: a Grade 9 student cannot see a Grade 10
  competition.
- `register_for_competition`: accepts Grade 9, returns the existing
  registration, does not duplicate, rejects another level.
- `handle_new_user`: creates a Grade 10 profile from auth metadata.
- Offline manifest lists published material and the free exam.
- Configurable fees are seeded, and an admin-configured value is not
  overwritten.

## Defects found and fixed during this work

| Found | Fix |
|---|---|
| Rebuild text→bigint FKs failed on live | Removed text FKs; normalized text + lookup helpers |
| `current_level()` read a non-existent `profiles.academic_level` | Shape-aware `level_code_for_user()` |
| `lower(id)` failed on bigint level ids | Use `lower(name)`; drop `sort_order` from the old index |
| Level-change approval assigned text to `bigint` | Resolve the id through `academic_levels`; write whichever columns exist |
| Grade 9–11 could not register or sign up | Name-based `register_for_competition` / `handle_new_user` |
| Live 4-arg `admin_send_notification` survived and bypassed targeting | Drop it explicitly |
| Inactive legacy material would default to `published` | Set inactive rows to `archived`; feed requires `active` |
| Rebuild policies duplicated live policies and could only widen access | Create rebuild policies only when the live equivalent is absent |
| Live academic-exam RPCs would have been replaced and lost library data | Preserve them on the live shape; create wrappers only when absent |
| Nested `$$` inside a `DO $$` block | Use `$do$` / `$wrapper$` tags |
| `has_role` parameter names prevented `CREATE OR REPLACE` | Match live `_user_id, _role` |
| Smoke tests assumed one level shape | Made profile/course/level/reset writes shape-aware |

## Limitations

- PGlite is not Supabase: no GoTrue, PostgREST, real JWT, or Storage. RLS and
  grants are compiled and their presence is checked, but **access is not
  exercised as a real user**.
- Live-only function bodies are not in the repository. The fixture proves
  signatures and non-replacement, not live body behaviour.
- `competition_rounds` inserts are not tested because live requires
  `exam_library_id` (see unresolved risk R1).
- The production audit is read-only and does not count rows in `exam_library`
  or `academic_exam_schedules`.

These gaps are why the recommended next step is a staging project with real
users before the production apply.
