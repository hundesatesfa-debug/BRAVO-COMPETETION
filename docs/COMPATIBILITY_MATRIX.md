# BR@VO compatibility matrix

Live project: `fngwnmbpjxfjplqsddhr` (BRAVO)  
Rebuild migrations: `supabase/migrations/20261203000000` … `20261204090600`  
Evidence: `docs/sql/live_audit_output.txt` (read-only catalog + definitions),
`supabase/tests/fixtures/live-shape.sql` (44 tables, 71 policies, 31 function
signatures), `npm run test:sql`.

**Status legend**

- **Confirmed** — read directly from the live catalog or a live function body.
- **Assumption** — not observable from the catalog; must be proved on staging.
- **Resolved** — the migration handles both live and clean shapes and a test
  covers it.
- **Manual decision** — deliberately left for the operator; see
  [`LIVE_SCHEMA_COMPATIBILITY.md`](./LIVE_SCHEMA_COMPATIBILITY.md#8-unresolved-risks-and-manual-decisions).

| # | Area | Live shape (confirmed unless marked) | Rebuild requirement | Resolution | Status |
|---|---|---|---|---|---|
| 1 | `academic_levels.id` | `bigint` identity; rows `1 = Grade 12`, `2 = Freshman` | Text codes `grade_9` … `freshman` are used by new tables and frontend | Keep bigint ids. Helpers `normalize_level(name)` / `level_code_for_user(uuid)` translate in both directions. No text→bigint FK is created. | Resolved |
| 2 | Missing levels | Only Grade 12 and Freshman | Grade 9, 10, 11 selectable and registrable | `20261203120000` inserts missing levels by name, type-aware (numeric id live, text id clean), never touching ids 1–2. | Resolved |
| 3 | `academic_levels` ordering | No `sort_order`, no `track_id` | Ordering and high-school/university track | Add nullable `track_id` + `sort_order`, backfill by normalized name, add a `not valid` check for new rows. | Resolved |
| 4 | `streams` | `bigint`; `1 = Natural`, `2 = Social` | `natural_science` / `social_science` codes | Untouched. `normalize_stream(name)` / `stream_code_for_user(uuid)` translate. | Resolved |
| 5 | `profiles` classification | `academic_level_id bigint` FK, `stream_id bigint`; **no** `academic_level` text column, **no** `stream`, **no** `updated_at` | New code must read/write a level without adding a duplicate column | Kept `academic_level_id`; `current_level()` calls `level_code_for_user`; `set_my_academic_level(text, text)` writes whichever columns exist (`academic_level_id` live, `academic_level` clean). Frontend calls the RPC. | Resolved |
| 6 | `profiles` preferences | Only the columns listed in `LIVE_SCHEMA_FINDINGS.md` | Theme, language, `last_active_at`, onboarding flag, track | Additive columns with defaults; existing accounts backfilled as onboarded exactly once. | Resolved |
| 7 | `courses.academic_level` / `stream` | `bigint` FK | New `subject_id`, level filters | No type change. Add `subject_id`; RPC joins `academic_levels` instead of comparing ids to text. | Resolved |
| 8 | `competitions.academic_level` / `stream` | Already text codes (`grade_12`, `natural_science`) | Same codes in the new feed/RPCs | Reuse without change. | Resolved |
| 9 | New level-bearing tables (`subjects`, `academic_level_change_requests`, `academic_materials.academic_level`, `examinations.academic_level`, `question_bank.level_id`, `offline_examinations.level_id`, `notifications.academic_level`, `notification_campaigns.audience_level`, `student_materials.academic_level`) | Do not exist | Text codes, never bigint | Text columns with `normalize_level(...) = column` checks; **no FK to `academic_levels`** (the live PK is bigint). | Resolved |
| 10 | `handle_new_user()` | Hardcodes ids 1/2; rejects Grade 9–11; validates `+251[79]…` and school for level 1 | Create any level from auth metadata | Replaced with name-based resolution; writes `academic_level_id` or `academic_level` depending on which columns exist; keeps phone/school validation. | Resolved (tested) |
| 11 | `register_for_competition(uuid)` | Hardcodes ids 1/2 for level and stream | Grade 9–11 registration, no duplicate, same validations | Replaced with name-based lookup; keeps active-account, window, participant-limit and existing-registration behavior. | Resolved (tested) |
| 12 | `profiles.academic_level` text column | Absent | Earlier audit proposed adding and backfilling it | **Decision changed:** not added. `level_code_for_user` resolves the bigint live shape, so there is no duplicate source of truth. | Resolved |
| 13 | `competition_rounds` | Exists live: `exam_library_id uuid NOT NULL`, `legacy_examination_id`, no `examination_id` | Rebuild table defines `examination_id` | `create table if not exists` leaves the live table alone; trigger/policies are added. New code cannot insert a round without `exam_library_id`. | Manual decision |
| 14 | Live-only exam tables (`exam_library`, `exam_library_questions`, `exam_library_stream_access`, `academic_exam_schedules`, `academic_exam_session_questions`, `academic_exam_session_answers`, `examination_answer_keys`, …) | Exist; used by the live academic-exam RPCs | Rebuild standardizes on `examinations` | Tables are preserved, not recreated or dropped. The five legacy RPCs are preserved on the live shape (see #20). No row copy is performed. | Manual decision |
| 15 | `examinations` / `question_bank` / `examination_sessions` / `examination_answers` | Live table/constraints exist (e.g. 4-choice snapshot check) | Free exams, attempts, question types | Additive columns and widened constraints only; existing constraints are replaced only when their names collide, with `not valid` where old rows may not satisfy them. | Resolved |
| 16 | `competitions` publication | No `program_type`, `results_status`, publication timestamps | Program types, review/publish lifecycle | Additive columns, backfill `program_type` from `competition_type`, default `results_status = 'pending'`. | Resolved |
| 17 | `notifications` | Has `user_id/title/body/category`; no level/campaign/channel | Level-targeted campaigns | Additive columns; old rows keep `academic_level = null` (broadcast). Stale 4-arg admin RPC is dropped. | Resolved |
| 18 | `audit_logs` | Exists, RLS admin-only | Request correlation | Additive `request_id`, `ip_address`, `user_agent`; existing rows untouched. | Resolved |
| 19 | `academic_materials` | `active boolean` is the publication flag; one inactive row | Status/version/type lifecycle, open across levels | Additive columns. `status` defaults to `published`, then inactive rows are set to `archived`; `active` and `status` stay in sync by trigger. Feed requires `status = 'published' and active`. | Resolved (tested) |
| 20 | Live RPCs used by the current UI (`get_student_academic_exam_feed`, `start_academic_exam`, `get_academic_exam_session`, `save_academic_exam_answer`, `submit_academic_exam`) | Read `academic_exam_schedules` / `academic_exam_sessions` / `exam_library*` | New free-exam flow | **Not replaced on the live shape:** the migration creates them only when absent. Live students keep the library-backed implementation. | Resolved |
| 21 | `admin_send_notification` | Live 4-arg `(uuid, text, text, text)` bypasses level targeting | One level-aware RPC | 4-arg overload dropped; new `(text, text, text, text, uuid, uuid[])` installed. | Resolved (tested) |
| 22 | Live-only RPCs (`admin_save_exam_library`, `admin_review_competition_payment`, `submit_competition_payment`, `sync_study_sessions`, …) | Exist with production bodies | Must keep working | Not dropped. Fixture keeps their signatures so drop/revoke statements are exercised. `submit_competition_payment` signature is preserved. | Resolved (signatures) |
| 23 | Live RLS policy names (`competitions_read`, `results_read`, `materials_read`, `notifications_read`, `audit_logs_admin`, …) | 71 policies | New stricter policies | Rebuild policies are created **only when the live equivalent is absent**. Existing live policies are not dropped or replaced. Added one genuinely missing policy: students may update their own notification `read_at`. | Resolved / documented delta |
| 24 | `schema_migrations` | Empty | Baseline before push | Do not replay `20261130130000` and the older files. Baseline them as applied, then apply `20261203000000` onwards. The test harness uses this split. | Manual step |
| 25 | Storage bucket `academic-materials` | Exists; level-restricted storage read policy in old SQL | Open across levels, wider MIME list | Bucket updated idempotently; storage read policy replaced with a published-material check. | Resolved (clean), Assumption (live storage policy names) |
| 26 | Existing data | 15 profiles, 3 competitions, 10 courses, 1 inactive material; no orphaned results, duplicate registrations or duplicate payment references | Preserve every account/record/relationship | Live-shaped test seeds production-style rows (profiles with ids 1/2, competitions, registrations, payments, exams, sessions, answers, results, payouts, materials, notifications, audit rows, settings) and asserts they are unchanged after three migration replays. | Resolved (tested) |

## Confirmed vs assumed

**Confirmed from live**

- Column types, nullability and defaults for the tables above.
- All 71 policy names/definitions and all function signatures in
  `supabase/tests/fixtures/live-shape.sql`.
- `profiles.academic_level` absence and the live `handle_new_user` /
  `register_for_competition` bodies.
- Data health counts in `LIVE_SCHEMA_FINDINGS.md` §8.

**Assumptions to prove on staging**

- The deployed client does not call any live function with a signature the
  migration changes (`get_competition_feed()` still resolves through the default
  argument; `admin_send_notification` 4-arg is only called by an older client).
- Storage policy names on the live project match the checked-in SQL; the audit
  does not dump `storage.objects` policies.
- `exam_library` / `academic_exam_schedules` contain rows that must remain
  usable through the preserved legacy RPCs. If they also need to appear in the
  new free-exam feed, a backfill or union is required (see #13/#14).

## Test evidence

`npm run test:sql` builds the schema twice:

- clean install: `SETUP.sql` + `PHASES_3_6_SETUP.sql` + every migration;
- live-shaped upgrade: `fixtures/live-shape.sql` + rebuild migrations only.

Each scenario runs three idempotency passes, the post-migration verification
script and the functional assertions (37 on clean install, 36 on the live shape
because one legacy-RPC branch is conditional). The live-shaped run additionally
seeds 30 production-style rows and runs 45 data-preservation assertions (row counts, profile ids, competition/registration/payment/result
values, exam session/answers, inactive material, notification, audit, settings,
RLS presence, policy preservation, RPC survival). See
[`MIGRATION_TEST_REPORT.md`](./MIGRATION_TEST_REPORT.md).
