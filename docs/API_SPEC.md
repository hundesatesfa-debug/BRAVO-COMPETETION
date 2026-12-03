# BR@VO — API Specification (v2 target)

**Status:** target contract for the rebuild. It documents what exists, what is missing from the repository, and what the additive SQL in `supabase/migrations/20261204*` implements.
**Backend:** Supabase (PostgREST + PostgreSQL RPC + Storage + GoTrue). No custom server is required.
**Consumers:** the web app now, the Android app later. Both use the same contracts.

---

## 1. Conventions

| Item | Rule |
|---|---|
| Base URL | `https://<project>.supabase.co` (`VITE_SUPABASE_URL`) |
| Auth header | `apikey: <publishable key>` + `Authorization: Bearer <access token>` |
| Content type | `application/json` |
| IDs | UUID v4 (`gen_random_uuid()`) |
| Timestamps | ISO-8601 UTC (`timestamptz`) |
| Money | `numeric(12,2)`, currency `ETB` |
| Pagination | `limit` (default 20, max 100) + `offset`; feeds also return `total` |
| Ordering | explicit `order` on every list endpoint |
| Errors | `{ code, message, details?, hint? }` from PostgREST/RPC |
| Idempotency | `client_token` on exam submissions; unique constraints on payments/registrations |
| Versioning | `version` + `checksum` on materials/exams; `get_content_manifest(since)` |

### Error mapping

| SQLSTATE | Meaning | Client action |
|---|---|---|
| `42501` | not authenticated / not authorized | sign in or show forbidden |
| `P0002` | not found | show empty/404 state |
| `55000` | invalid state (closed, not published, expired) | show state message |
| `23505` | duplicate (already registered, pending request) | show existing state |
| `22023` | validation error | show field error |
| `PGRST116` | `.single()` found 0 or >1 | treat as not found |

### Authorization model

- **RLS** protects direct table reads/writes.
- **`SECURITY DEFINER` RPCs** enforce business rules and re-check `auth.uid()` and admin role.
- Admin check used everywhere:
  ```sql
  exists (select 1 from public.user_roles
          where user_id = auth.uid() and role = 'admin')
  ```
- The React `AdminRoute` is presentation only; it is never the security boundary.

---

## 2. Authentication (GoTrue)

| Endpoint | Method | Purpose | Notes |
|---|---|---|---|
| `/auth/v1/signup` | POST | register (email or phone) | metadata: `full_name`, `academic_level`, `academic_level_id`, `stream`, `stream_id`, `school_name`, `university`, `cbe_account_number` |
| `/auth/v1/token?grant_type=password` | POST | login | email or phone |
| `/auth/v1/verify` | POST | SMS OTP | `{ phone, token, type: 'sms' }` |
| `/auth/v1/otp` | POST | resend OTP | `shouldCreateUser: false` |
| `/auth/v1/recover` | POST | email recovery | redirect `/reset-password` |
| `PUT /auth/v1/user` | PUT | set new password | recovery session |
| `/auth/v1/logout` | POST | sign out | clear local session |

**Android:** store the session in secure storage (Keystore/EncryptedSharedPreferences). Never reuse browser `localStorage`. Never store the service-role key.

---

## 3. Profiles and academic level

### 3.1 Read profile

`GET /rest/v1/profiles?id=eq.<uid>&select=*`

Returns the caller's profile (RLS: own row or admin). Key fields:
`id, full_name, academic_level, academic_level_id, academic_track, stream, school_name, university, department, academic_year, account_status, onboarding_completed, preferred_theme`.

### 3.2 Update allowed profile fields

`PATCH /rest/v1/profiles?id=eq.<uid>`

Allowed columns are restricted by grant: `full_name`, `avatar_url`, `preferred_theme`, `preferred_language`. Academic level is **not** writable here.

### 3.3 Request a level change

`POST /rest/v1/rpc/request_academic_level_change`

```json
{ "p_requested_level": "grade_10", "p_reason": "Promoted to Grade 10" }
```

Response:
```json
{ "id": "uuid", "status": "pending", "requested_level": "grade_10" }
```

Errors: `23505` if a pending request already exists; `22023` for an invalid or identical level.

### 3.4 List my requests

`GET /rest/v1/academic_level_change_requests?user_id=eq.<uid>&order=created_at.desc`

RLS: own rows.

### 3.5 Admin review

`POST /rest/v1/rpc/admin_review_academic_level_change`

```json
{ "p_request_id": "uuid", "p_decision": "approved", "p_note": "Verified" }
```

`p_decision` ∈ `approved | rejected`. On approval the profile level/track are updated and an audit row is written. Admin only.

### 3.6 Admin list

`GET /rest/v1/academic_level_change_requests?status=eq.pending&select=*,profiles(full_name,academic_level)&order=created_at.asc`

---

## 4. Reference data

| Endpoint | Auth | Returns |
|---|---|---|
| `GET /rest/v1/academic_tracks` | public | `id, name, sort_order` |
| `GET /rest/v1/academic_levels` | public | `id, name, track_id, sort_order` |
| `GET /rest/v1/streams` | public | `id, name` |
| `GET /rest/v1/universities?active=eq.true` | authenticated | `id, name` |
| `GET /rest/v1/subjects?active=eq.true` | authenticated | `id, name, academic_level, stream` |
| `GET /rest/v1/courses?active=eq.true` | authenticated | `id, code, title, subject_id, academic_level, stream, university_id` |
| `GET /rest/v1/academic_topics?active=eq.true` | authenticated | `id, course_id, title, week_number` |

Writes are admin-only through RLS policies.

---

## 5. Materials and reader

### 5.1 Feed

`POST /rest/v1/rpc/get_material_feed`

```json
{
  "p_level": "grade_10",
  "p_subject": null,
  "p_course": null,
  "p_topic": null,
  "p_type": "pdf",
  "p_limit": 24,
  "p_offset": 0
}
```

Response:
```json
{
  "items": [{
    "id": "uuid",
    "title": "Physics Unit 1",
    "description": "...",
    "material_type": "pdf",
    "mime_type": "application/pdf",
    "size_bytes": 12345,
    "object_path": "grade_10/...",
    "academic_level": "grade_10",
    "subject_id": "uuid",
    "course_id": "uuid",
    "topic_id": "uuid",
    "version": 3,
    "checksum": "sha256:...",
    "download_allowed": true,
    "published_at": "2026-12-03T...",
    "created_at": "..."
  }],
  "total": 42
}
```

**Access rule:** published materials from **all** levels are readable. `p_level` is a filter, not an authorization gate.

### 5.2 Material detail

`GET /rest/v1/academic_materials?id=eq.<id>&status=eq.published&select=*`

RLS: published rows readable by authenticated users; drafts only by admins.

### 5.3 Reading progress

`POST /rest/v1/rpc/upsert_reading_progress`

```json
{ "p_material_id": "uuid", "p_page": 12, "p_percent": 18.5 }
```

### 5.4 Bookmarks

`POST /rest/v1/rpc/toggle_material_bookmark`

```json
{ "p_material_id": "uuid", "p_page": 12, "p_note": "Definition" }
```

Response: `{ "bookmarked": true }`.

`GET /rest/v1/material_bookmarks?user_id=eq.<uid>&order=created_at.desc`

### 5.5 Student-shared materials

`POST /rest/v1/student_materials` with
`{ title, description, object_path, file_name, mime_type, size_bytes, academic_level, visibility }`.

Upload first: `POST /storage/v1/object/student-materials/<uid>/<uuid>-<name>`.

Feed filter: `All / My Own / Others` + grade, implemented in `src/lib/materials.js` and the SQL view/RPC.

### 5.6 Admin material writes

| Action | Endpoint |
|---|---|
| Create/update | `POST/PATCH /rest/v1/academic_materials` (admin RLS) |
| Upload/replace file | `POST /storage/v1/object/academic-materials/<path>` (admin) |
| Publish/archive | `PATCH academic_materials { status }` |
| Version history | `GET /rest/v1/material_versions?material_id=eq.<id>` |

---

## 6. Examinations

### 6.1 Free exam feed

`POST /rest/v1/rpc/get_free_exam_feed` → `{ "items": [...] }`

Each item: `id, title, description, academic_level, subject_id, course_id, question_count, seconds_per_question, opens_at, closes_at, attempt_limit, status, my_attempts, best_score`.

### 6.2 Start / resume

`POST /rest/v1/rpc/start_free_examination`

```json
{ "p_examination_id": "uuid" }
```

Returns the attempt envelope (see 6.4). Reopening returns the **same** session and deadline. If the deadline passed, the session is marked `expired` and a new attempt is allowed only if `attempt_limit` permits.

### 6.3 Save answer

`POST /rest/v1/rpc/save_exam_answer`

```json
{ "p_session_id": "uuid", "p_position": 3, "p_choice_id": "B" }
```

Rejected after `deadline_at + reconnect_grace_seconds`.

### 6.4 Attempt envelope

`POST /rest/v1/rpc/get_exam_attempt` → 

```json
{
  "session": {
    "id": "uuid",
    "status": "in_progress",
    "started_at": "...",
    "deadline_at": "...",
    "remaining_seconds": 412,
    "total_questions": 20,
    "score": null
  },
  "questions": [
    { "position": 1, "prompt": "...", "choices": [{"id":"A","text":"..."}] }
  ],
  "answers": { "1": "B" }
}
```

**No `correct_choice_id` or explanation is returned while `status = 'in_progress'`.** After submission, if `show_results_immediately`, correctness and explanations are included.

### 6.5 Submit

`POST /rest/v1/rpc/submit_exam_attempt`

```json
{ "p_session_id": "uuid" }
```

Response:
```json
{ "session_id": "uuid", "status": "submitted", "score": 82.5, "correct_count": 33, "total_questions": 40 }
```

Idempotent: a second call returns the same result. Answers saved after the deadline are ignored; the server scores only persisted answers.

### 6.6 History

`GET /rest/v1/examination_sessions?user_id=eq.<uid>&order=started_at.desc&select=id,examination_id,status,score,started_at,submitted_at`

### 6.7 Competition exams

Existing RPCs remain for paid competitions:
`start_examination`, `get_examination_session`, `submit_examination_answer`, `submit_examination`.
They already enforce registration eligibility and server deadlines.

### 6.8 Offline exams

`offline_examinations` / `offline_exam_questions` / `offline_exam_attempts` are student-owned. Local grading is allowed; sync via the manifest and attempt RPCs in Phase 6.

---

## 7. Competitions

### 7.1 Feed

`POST /rest/v1/rpc/get_competition_feed`

```json
{ "p_level": "grade_10" }
```

- Non-admin: **only** competitions for the caller's own level. `p_level` is ignored for students and honoured only for admins, so a student can never read another level's competitions even by changing the request.
- Returns registration status and `results_status`, but **no result rows**.

### 7.2 Register

`POST /rest/v1/rpc/register_for_competition` (target) or direct insert under RLS.

Backend checks:
- competition `status = 'registration_open'` and now ≤ `registration_deadline`;
- `profiles.academic_level = competitions.academic_level`;
- Freshman university match when `university_id` is set;
- no duplicate registration.

### 7.3 Payment

`POST /rest/v1/rpc/submit_competition_payment` (target) or insert into `payments` + `payment_receipts`.

`amount_etb` must equal the competition's `entry_fee_etb` (server-side check).

### 7.4 Results lifecycle

| Step | RPC | Auth | Effect |
|---|---|---|---|
| Calculate | `finalize_competition_results(p_competition_id)` | admin | writes snapshot/results, `results_status='calculated'`, no publication |
| Review | `PATCH competitions { results_status: 'under_review' }` | admin | no student visibility |
| Publish | `publish_competition_results(p_competition_id)` | admin | `results_status='published'`, timestamp, notifications |
| Correct | `admin_correct_competition_result(...)` | admin | audited score change + re-rank, `results_status='corrected'` |

### 7.5 Leaderboard

`POST /rest/v1/rpc/get_competition_leaderboard`

```json
{ "p_competition_id": "uuid" }
```

Returns rows **only if** `results_status = 'published'` (or the caller is an admin). Non-eligible students receive an empty set, even if they know the ID.

Response rows: `rank, user_id, student_name, final_score, is_winner, reward_amount_etb`.

---

## 8. Notifications

| Endpoint | Auth | Purpose |
|---|---|---|
| `GET /rest/v1/notifications?user_id=eq.<uid>&order=created_at.desc` | own | inbox |
| `POST /rest/v1/rpc/mark_notification_read` | own | set `read_at` |
| `POST /rest/v1/rpc/admin_send_notification` | admin | targeted campaign |
| `GET /rest/v1/notification_campaigns` | admin | campaign history |

`admin_send_notification` body:

```json
{
  "p_title": "Grade 10 Weekly Challenge",
  "p_body": "Registration closes Friday.",
  "p_category": "competition",
  "p_level": "grade_10",
  "p_competition_id": "uuid",
  "p_user_ids": null
}
```

Recipients are resolved server-side: active students, matching level (and university when the competition specifies one). The client cannot supply an arbitrary audience list unless it is an explicit admin override (`p_user_ids`).

---

## 9. Payments and finance

| Endpoint | Auth | Purpose |
|---|---|---|
| `GET /rest/v1/payments?user_id=eq.<uid>` | own | payment history |
| `GET /rest/v1/payments?status=eq.pending` | admin | verification queue |
| `POST /rest/v1/rpc/admin_review_competition_payment` | admin | verify/reject |
| `POST /rest/v1/rpc/admin_update_refund` | admin | refund state |
| `POST /rest/v1/rpc/admin_update_payout` | admin | payout state |
| `GET /rest/v1/rpc/admin_financial_report` | admin | revenue/refund/payout totals |

These admin RPCs exist in the deployed project but **not in the checked-in SQL**. Capture them with the live audit before modifying.

---

## 10. Admin endpoints

| Area | Endpoint |
|---|---|
| Dashboard metrics | `POST /rest/v1/rpc/admin_dashboard_metrics` |
| Students | `GET /rest/v1/profiles`, `PATCH account_status` |
| Level requests | `GET /rest/v1/academic_level_change_requests`, review RPC |
| Subjects/courses/topics | table CRUD under admin RLS |
| Materials | table CRUD + Storage |
| Exam library | `admin_save_exam_library` (missing in repo) |
| Schedules/rounds | `academic_exam_schedules`, `competition_rounds` (missing in repo) |
| Free exams | `examinations` (admin RLS) |
| Competitions | table CRUD + `finalize/publish` RPCs |
| Notifications | `admin_send_notification` |
| Settings | `admin_update_system_settings` (missing in repo) |
| Audit | `GET /rest/v1/audit_logs?order=created_at.desc` |
| Weekly ops | `admin_open_weekly_operation`, `admin_complete_weekly_operation_step` (missing in repo) |

---

## 11. Storage

| Bucket | Public | Write | Read |
|---|---|---|---|
| `academic-materials` | no | admin | authenticated, published rows |
| `student-materials` | no | owner (`<uid>/...`) | owner + shared rows |
| `competition-uploads` | no | admin | authenticated |
| `payment-receipts` | no | owner | owner + admin |

Use signed URLs for downloads; never expose a service key.

---

## 12. Offline sync (Android)

### 12.1 Manifest

`POST /rest/v1/rpc/get_content_manifest`

```json
{ "p_since": "2026-12-01T00:00:00Z" }
```

Response:
```json
{
  "server_time": "...",
  "materials": [{ "id": "...", "version": 4, "checksum": "sha256:...", "object_path": "...", "updated_at": "..." }],
  "exams": [{ "id": "...", "version": 2, "updated_at": "..." }],
  "deleted": [{ "entity": "material", "id": "..." }]
}
```

### 12.2 Local exam rules

- Store questions, choices, and the local deadline.
- Persist answers on every change.
- On reconnect, submit with `client_token`; the server rejects duplicates.
- Reconcile by `version` + `updated_at`; server wins on conflict.

---

## 13. Current vs target — endpoint status

| Contract | Status |
|---|---|
| Auth, profiles, roles | ✅ deployed; SQL checked in |
| `get_competition_feed` | ✅ implemented in `20261204090500_core_rpcs.sql` (replaces the deployed version) |
| `get_student_academic_exam_feed`, `start_academic_exam`, `get_academic_exam_session`, `save_academic_exam_answer`, `submit_academic_exam` | ✅ compatibility wrappers over the new free-exam RPCs |
| `get_competition_leaderboard` | ✅ publication gate implemented |
| `finalize_competition_results`, `publish_competition_results`, `admin_correct_competition_result` | ✅ implemented |
| `admin_send_notification`, `mark_notification_read` | ✅ implemented |
| Free exams, level requests, bookmarks, progress, manifest | ✅ implemented (`request_academic_level_change`, `admin_review_academic_level_change`, `get_free_exam_feed`, `start_free_examination`, `get_exam_attempt`, `save_exam_answer`, `submit_exam_attempt`, `get_material_feed`, `upsert_reading_progress`, `toggle_material_bookmark`, `get_content_manifest`) |
| `admin_*` finance/settings/weekly RPCs | ⚠️ still missing from the repo; capture from the live database (`docs/sql/00_live_schema_audit.sql`) |
| `exam_library`, `exam_library_questions`, `academic_exam_schedules` | ⚠️ still missing from the repo; capture from the live database |

### Configurable settings keys

`system_settings.key` only allows `^[a-z][a-z0-9_]{1,63}$`, so keys use underscores:

`competition_grand_premium_fee_etb`, `competition_weekly_challenge_fee_etb`,
`competition_grand_premium_reward_share_pct`, `competition_weekly_challenge_reward_share_pct`,
`competition_grand_premium_winner_percent`, `competition_weekly_challenge_winner_percent`,
`platform_currency`, `exams_default_seconds_per_question`, `exams_default_attempt_limit`,
`exams_default_pass_mark`, `materials_max_upload_mb`, `notifications_default_category`.

---

## 14. Change log

| Date | Change |
|---|---|
| 2026-12-03 | v2 contract: tracks/onboarding, offline exams, shared materials |
| 2026-12-04 | Free exams, level requests, competition publication gate, targeted notifications, content manifest |
