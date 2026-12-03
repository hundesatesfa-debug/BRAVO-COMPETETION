# BR@VO — SQL Implementation Plan

**Rule:** additive only. No `drop table`, no `drop column`, no destructive rename
until the new frontend is live and the live audit proves the object is unused.

**Prerequisite:** run `docs/sql/00_live_schema_audit.sql` and export the results.
If the live database already has any object below with a different shape, adapt
the migration instead of creating a duplicate.

**Base schema assumed:** the Phase 3–6 schema (`supabase/PHASES_3_6_SETUP.sql`)
is the deployed base for `examinations`, `question_bank`, `competitions`,
`payments`, `notifications`, `audit_logs` and `system_settings`. The migrations
guard the known Phase 1–2 differences (for example a missing
`competitions.competition_type`) but they do not recreate missing tables.
Capture the live definitions first.

---

## 1. Migration order

> **Live-upgrade order (2026-12-04):** production already contains the older
> objects and has no migration history. Baseline `202611010001` …
> `20261130130000` as applied, then run `20261203000000_classification_helpers`,
> `20261203120000_learning_tracks_imports_and_shared_materials`, and
> `20261204090000` … `20261204090600`. The table below describes the seven
> rebuild feature migrations; the two compatibility files come first. See
> [`LIVE_SCHEMA_COMPATIBILITY.md`](./LIVE_SCHEMA_COMPATIBILITY.md).

| # | File | Purpose | Risk |
|---|---|---|---|
| 1 | `20261204090000_reference_profiles_and_level_requests.sql` | subjects, course.subject_id, profile preferences, level-change requests + audit | Low |
| 2 | `20261204090100_materials_reading_and_versions.sql` | material types/status/versioning, bookmarks, reading progress, storage MIME | Medium (constraint replacement) |
| 3 | `20261204090200_examinations_free_attempts_and_question_types.sql` | free exams, nullable competition/registration, attempt metadata, question types, competition rounds | Medium |
| 4 | `20261204090300_competitions_programs_publication.sql` | program types, configurable fees, result publication state, corrections | Medium |
| 5 | `20261204090400_notifications_audit_and_sync.sql` | notification targeting/campaigns, audit fields, sync metadata | Low |
| 6 | `20261204090500_core_rpcs.sql` | level requests, materials, free exams, competition feed/publication, notifications, manifest | High (review before apply) |
| 7 | `20261204090600_seed_configurable_settings.sql` | default program fees and platform settings (non-destructive) | Low |

Apply with:

```bash
npx supabase@3.0.0 db push --remote
```

or paste each file into the SQL Editor **in order**.

Before pushing, run `npm run test:sql`. It applies the whole chain to an
in-process Postgres three times (idempotency) and then asserts the main
contracts: exam deadlines and scoring, open material access, level-change
approval, notification targeting, and the competition publication gate. See
[`supabase/tests/README.md`](../supabase/tests/README.md) for what it does and
does not cover.

---

## 2. What each migration adds

### 1. Reference & profiles
- `subjects` (academic_level, stream, active, sort_order) + RLS.
- `courses.subject_id` (nullable FK).
- `profiles.preferred_theme`, `preferred_language`, `last_active_at`.
- `academic_level_change_requests` + indexes + RLS + updated_at trigger.
- Audit trigger for approvals (uses `audit_logs` if present).

### 2. Materials & reader
- `academic_materials`: `subject_id`, `topic_id`, `material_type`, `body_text`,
  `status`, `download_allowed`, `version`, `checksum`, `language`, `published_at`,
  `updated_by`; `course_id` becomes nullable; MIME check widened; `active` kept in
  sync with `status` by trigger.
- `material_versions`, `material_bookmarks`, `material_reading_progress`.
- RLS: published materials readable by all authenticated users; admin writes;
  bookmarks/progress own-only.
- `academic-materials` bucket MIME list widened (images, docx, txt).

### 3. Examinations
- `examinations`: `access_type` (`free|competition`), nullable `competition_id`
  and `course_id`, `subject_id`, `attempt_limit`, `pass_mark`, `instructions`,
  `shuffle_questions`, `show_results_immediately`, `published_at`, `version`.
- `exam_type` check extended with `free`; `seconds_per_question` widened.
- `question_bank`: `question_type` (`mcq|true_false|multi_select`), `subject_id`,
  `level_id`, `points`, `correct_choice_ids`, `version`; choices 2–8.
- `examination_sessions`: nullable `registration_id`, `attempt_number`,
  `access_type`, `last_heartbeat_at`, `submitted_reason`, `client_token`,
  `device_id`; unique attempt key.
- `examination_questions`: `question_type`, `points`, `correct_choice_ids`;
  snapshot choices 2–8.
- `examination_answers`: nullable `selected_choice_id`, `answer_payload`,
  `is_correct`, `awarded_points`.
- `examination_question_links` (explicit admin question selection; falls back
  to course/subject/level matching when empty).
- `competition_rounds` (only if missing) + admin RLS.

### 4. Competitions
- `competitions`: `program_type` (`grand_premium|weekly_challenge`),
  `prize_pool_etb`, `prize_description`, `instructions`, `winner_percent`,
  `results_status`, `results_calculated_at`, `results_reviewed_at`,
  `results_published_at`, `results_published_by`, `results_review_note`,
  `version`.
- Backfill `program_type` from legacy `competition_type`
  (`grand_milestone → grand_premium`, `weekly_arena → weekly_challenge`).
- `competition_result_corrections` + audit.
- Indexes for feed/level/publication.

### 5. Notifications, audit, sync
- `notifications`: `academic_level`, `campaign_id`, `created_by`, `channel`,
  `sent_at`, `metadata`.
- `notification_campaigns` + RLS.
- `audit_logs`: `request_id`, `ip_address`, `user_agent`.
- `content_manifest` view (published materials + free exams with version/checksum).

### 6. Core RPCs
- `request_academic_level_change`, `admin_review_academic_level_change`
- `get_material_feed`, `upsert_reading_progress`, `toggle_material_bookmark`
- `get_free_exam_feed`, `start_free_examination`, `get_exam_attempt`,
  `save_exam_answer`, `submit_exam_attempt`
- `get_competition_feed`, `get_competition_leaderboard` (publication gate),
  `finalize_competition_results`, `publish_competition_results`,
  `admin_correct_competition_result`
- `admin_send_notification`, `mark_notification_read`
- `get_content_manifest`

All functions are `security definer`, `set search_path = ''`, re-check
`auth.uid()`, and grant execute only to `authenticated`.

### 7. Settings seed
Keys use underscores because `system_settings.key` rejects dots:
- `competition_grand_premium_fee_etb = 100`
- `competition_weekly_challenge_fee_etb = 10`
- `competition_grand_premium_reward_share_pct = 75`
- `competition_weekly_challenge_reward_share_pct = 75`
- `competition_grand_premium_winner_percent = 10`
- `competition_weekly_challenge_winner_percent = 10`
- `platform_currency = 'ETB'`
- `exams_default_seconds_per_question = 40`
- `exams_default_attempt_limit = 1`
- `exams_default_pass_mark = 50`
- `materials_max_upload_mb = 50`
- `notifications_default_category = 'announcement'`

Uses `on conflict (key) do nothing` so an admin's existing values are never
overwritten.

---

## 3. Objects that must be captured from the live database first

These are referenced by the current frontend but absent from checked-in SQL.
Do **not** recreate them blindly; export their `create table` / `create function`
definitions from the live project and check them in.

**Tables:** `exam_library`, `exam_library_questions`, `academic_exam_schedules`,
`competition_rounds`.

**RPCs:** `get_competition_feed`, `get_student_academic_exam_feed`,
`start_academic_exam`, `get_academic_exam_session`, `save_academic_exam_answer`,
`submit_academic_exam`, `admin_save_exam_library`, `finalize_competition_results`,
`admin_review_competition_payment`, `admin_update_refund`, `admin_update_payout`,
`admin_send_notification`, `admin_update_system_settings`,
`admin_financial_report`, `admin_open_weekly_operation`,
`admin_complete_weekly_operation_step`, `has_role(uuid, text)`.

The rebuild standardizes on `examinations` as the single exam table. If
`exam_library` / `academic_exam_schedules` exist, migrate their rows into
`examinations` and leave read-only compatibility views until the old admin screen
is retired.

---

## 4. Verification queries

```sql
-- tracks and levels
select id, name, track_id, sort_order from public.academic_levels order by sort_order;
select id, name from public.academic_tracks order by sort_order;

-- level requests
select status, count(*) from public.academic_level_change_requests group by status;

-- materials
select status, material_type, count(*) from public.academic_materials group by 1,2;
select count(*) from public.material_bookmarks;
select count(*) from public.material_reading_progress;

-- exams
select access_type, status, count(*) from public.examinations group by 1,2;
select access_type, status, count(*) from public.examination_sessions group by 1,2;
select question_type, count(*) from public.question_bank group by 1;

-- competitions
select program_type, results_status, count(*) from public.competitions group by 1,2;
select count(*) from public.competition_result_corrections;

-- notifications
select academic_level, count(*) from public.notifications group by 1;

-- RPC smoke tests (as an authenticated student)
select public.get_free_exam_feed();
select public.get_material_feed(null, null, null, null, null, 5, 0);
select public.get_competition_feed(null);

-- publication privacy (must return 0 rows for a student before publication)
select * from public.get_competition_leaderboard('<competition-uuid>');
```

---

## 5. Rollback strategy

- Every file is wrapped in a transaction; a failed statement rolls back that file.
- No data is deleted. To undo a column, `alter table ... drop column` only after
  a verified backup and explicit approval.
- Keep the previous function definitions from the live audit; restore them with
  `create or replace function` if a rollout regresses.
- The `competition_leaderboard` replacement is the only behavior change that can
  hide data from students. Test it with a published and an unpublished
  competition before deploying.

---

## 6. Post-migration checklist

- [ ] Live audit exported and archived.
- [ ] Missing tables/RPCs checked in.
- [ ] Migrations 1–7 applied in order.
- [ ] `get_competition_leaderboard` hides unpublished results from students.
- [ ] `start_free_examination` returns the same deadline after reload.
- [ ] `submit_exam_attempt` is idempotent.
- [ ] Level-change approval updates the profile and writes an audit row.
- [ ] `admin_send_notification` never inserts for another level.
- [ ] `get_content_manifest` returns only published content.
- [ ] Backup taken before the first apply.
