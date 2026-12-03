# BR@VO — Phase 2: System Blueprint

**Basis:** `docs/PHASE_1_AUDIT.md`.
**Principle:** additive, API-first, level-aware but content-open, admin-published for anything competitive.

---

## 1. Product modules

```
Identity & Access
  ├─ registration, login, OTP, recovery
  ├─ profile, academic level, stream, university
  └─ academic-level change requests

Learning
  ├─ subjects → courses → topics
  ├─ materials (PDF, text, image, download, presentation)
  ├─ reader (zoom, search, bookmarks, progress)
  └─ personal / shared student materials

Examinations
  ├─ free examinations (admin-published, all levels)
  ├─ competition examinations (online, registration-gated)
  ├─ question bank (MCQ, true/false, multi-select-ready)
  ├─ sessions, server deadlines, attempts, results
  └─ offline practice exams (student-owned)

Competitions
  ├─ Grand Premium (default 100 ETB, configurable)
  ├─ Weekly Challenge (default 10 ETB, configurable)
  ├─ registration + payment verification
  ├─ online rounds and exams
  ├─ result calculation → review → publication
  └─ audited corrections

Engagement
  ├─ Bravos study wallet (existing)
  ├─ leaderboards (published only)
  └─ notifications (level-targeted)

Administration
  ├─ students, levels, subjects, courses, topics
  ├─ materials and storage
  ├─ exams, schedules, rounds, monitoring
  ├─ competitions, payments, refunds, payouts
  ├─ results, reports, analytics
  ├─ notifications, settings, audit logs
  └─ academic-level change requests

Platform
  ├─ API contracts (PostgREST + RPC + Storage)
  ├─ content versioning and offline manifest
  ├─ security (RLS + RPC authorization)
  └─ observability and tests
```

---

## 2. Roles and permissions

| Capability | Student | Admin | Service role (server only) |
|---|:--:|:--:|:--:|
| Read own profile | ✅ | ✅ | ✅ |
| Update own allowed profile fields | ✅ | ✅ | ✅ |
| Request level change | ✅ | — | — |
| Approve/reject level change | — | ✅ | ✅ |
| Read published materials (all levels) | ✅ | ✅ | ✅ |
| Create/publish/archive materials | — | ✅ | ✅ |
| Upload own shared material | ✅ | ✅ | ✅ |
| Take free exams (all levels) | ✅ | ✅ | ✅ |
| Create/schedule free exams | — | ✅ | ✅ |
| Register for own-level competition | ✅ | — | — |
| Verify payment / refund | — | ✅ | ✅ |
| Take own-level competition exam | ✅ | — | — |
| Calculate competition results | — | ✅ | ✅ |
| Publish competition results | — | ✅ | ✅ |
| View unpublished results | — | ✅ | ✅ |
| View published leaderboard | eligible level | ✅ | ✅ |
| Send notifications | — | ✅ | ✅ |
| Read audit logs | — | ✅ | ✅ |
| Modify roles | — | — | ✅ (owner SQL only) |

**Rules enforced in SQL, not only UI:**
- Competition registration requires `profiles.academic_level = competitions.academic_level` and, for Freshman, a matching university when the competition specifies one.
- Competition notifications are inserted only for eligible students.
- Leaderboards return rows only when `competitions.results_status = 'published'`, unless the caller is an admin.
- Exam answers are never returned before submission.
- Exam deadlines come from `examination_sessions.deadline_at`; clients cannot extend them.

---

## 3. Canonical domain model

### 3.1 Identity and academic structure

```
auth.users 1─1 profiles
profiles.academic_level → academic_levels.id
profiles.academic_track → academic_tracks.id
profiles.stream → streams.id
profiles.university → universities.id (Freshman)

academic_tracks (high_school | university)
academic_levels (grade_9 … grade_12 | freshman) + track_id
subjects (name, academic_level, stream, active)
courses (code, title, subject_id, academic_level, stream, university_id)
academic_topics (course_id, title, week_number)
academic_level_change_requests (user, current, requested, status, reviewer)
```

### 3.2 Learning content

```
academic_materials
  id, title, description, course_id(nullable), subject_id, topic_id,
  material_type(pdf|text|image|download|presentation),
  body_text (for text notes), object_path, mime_type, size_bytes,
  status(draft|published|archived), download_allowed, version, checksum,
  academic_level, university_id, created_by, published_at

material_versions        (material_id, version, object_path, checksum)
material_bookmarks       (user_id, material_id, page, note)
material_reading_progress(user_id, material_id, page, percent, last_read_at)
student_materials        (student-owned, private|shared — from Dec 2026)
```

Access rule: any authenticated student may read any **published** material from any level. `academic_level` is a filter, never a lock.

### 3.3 Examinations

```
question_bank
  id, course_id, subject_id, topic_id, prompt, choices(jsonb 2–8),
  correct_choice_id, correct_choice_ids[], question_type(mcq|true_false|multi_select),
  explanation, difficulty, points, active, version, created_by

examinations
  id, access_type(free|competition), competition_id(nullable), course_id(nullable),
  subject_id, title, description, instructions, exam_type, question_count,
  seconds_per_question, opens_at, closes_at, attempt_limit, pass_mark,
  shuffle_questions, show_results_immediately, published_at,
  status(draft|scheduled|open|closed|cancelled), version, created_by

examination_sessions
  id, examination_id, registration_id(nullable), user_id, access_type,
  attempt_number, status(in_progress|submitted|expired|cancelled),
  started_at, deadline_at, last_heartbeat_at, submitted_at, submitted_reason,
  score, correct_count, total_questions, client_token, device_id

examination_questions (snapshot per session, no answer leakage before submit)
examination_answers   (selected_choice_id, answer_payload, is_correct, awarded_points)
offline_examinations / offline_exam_questions / offline_exam_attempts (student-owned)
```

**Timer contract:** `deadline_at = started_at + question_count × seconds_per_question`, capped by `examinations.closes_at`. Answer writes are rejected after `deadline_at + reconnect_grace`. Submission after the deadline is accepted only for answers saved before it. Reopening returns the same session and deadline.

### 3.4 Competitions

```
competitions
  id, title, description, program_type(grand_premium|weekly_challenge),
  academic_level (NOT NULL), university_id, entry_fee_etb, prize_pool_etb,
  prize_description, instructions, participant_limit, minimum_participants,
  registration_opens_at, registration_deadline, starts_at, ends_at,
  status(draft|registration_open|registration_closed|active|completed|cancelled|archived),
  results_status(pending|calculated|under_review|published|corrected),
  results_calculated_at, results_reviewed_at, results_published_at,
  results_published_by, version, created_by

competition_registrations (status, eligible_at, disqualified_reason)
competition_rounds        (round_number, exam_library_id/examination_id, opens_at, closes_at, status)
payments                  (registration, method, amount, reference, status, reviewer)
refunds, payouts, financial_transactions
competition_result_snapshots
competition_results       (scores, rank, winner, reward)
competition_result_corrections (old/new score, reason, corrected_by, approved_by)
competition_imports       (admin uploads to Storage)
```

**Programs and fees:**
- `grand_premium` → default 100 ETB
- `weekly_challenge` → default 10 ETB
- Defaults live in `system_settings` (`competition.grand_premium.fee_etb`, `competition.weekly_challenge.fee_etb`). `entry_fee_etb` is a per-competition snapshot, never hardcoded in app logic.

**Result lifecycle (separate operations):**
1. `finalize_competition_results(competition_id)` → compute scores + ranks, write snapshot/results, set `results_status='calculated'`. Does not publish.
2. Admin reviews; may set `under_review` and request corrections.
3. `publish_competition_results(competition_id)` → set `published`, timestamp, actor, audit log.
4. `correct_competition_result(...)` → audited correction; sets `corrected`, requires re-publication if already published.

### 3.5 Notifications

```
notifications (user_id, title, body, category, academic_level, campaign_id,
               related_id, read_at, created_at)
notification_campaigns (title, body, category, audience_level, audience_track,
                        audience_university, status, scheduled_at, sent_at, created_by)
```

`admin_send_notification` resolves recipients server-side: active students, matching level/track/university, optionally only competition participants. The client never supplies the recipient list.

### 3.6 Platform

```
system_settings (key, value jsonb, updated_by, updated_at)
audit_logs (actor_id, action, entity_type, entity_id, details, request_id, created_at)
content_manifest (material_id/exam_id, version, checksum, updated_at)  — view or RPC
```

---

## 4. Navigation

### Student

```
Home
  ├─ My level card + “Switch level” (Grade 9–12, Freshman)
  ├─ Continue reading
  ├─ Recent materials
  ├─ Available free exams
  ├─ Upcoming eligible competitions
  ├─ Recent performance
  └─ Notifications

Learn
  ├─ Materials (All levels / My level / My files / Shared)
  ├─ Reader
  ├─ Bookmarks
  └─ Study progress / Bravos

Exams
  ├─ Free exams
  ├─ My attempts
  └─ Results & feedback

Compete
  ├─ Competitions (own level only)
  ├─ Registration & payment
  ├─ Live arena
  └─ Published leaderboards

Account
  ├─ Profile
  ├─ Academic level change request
  ├─ Notifications
  ├─ Wallet & payments
  └─ Settings (theme, preferences)
```

### Admin

```
Overview
People
  ├─ Students
  ├─ Student details
  └─ Level change requests
Academics
  ├─ Levels & tracks
  ├─ Universities & streams
  ├─ Subjects
  ├─ Courses
  └─ Topics
Content
  ├─ Materials
  ├─ Material versions / storage
  └─ Question bank
Assessment
  ├─ Free examinations
  ├─ Competition examinations
  ├─ Schedules & rounds
  └─ Live monitoring
Competitions
  ├─ Programs
  ├─ Competitions
  ├─ Registrations
  ├─ Results review
  └─ Publications
Finance
  ├─ Payment verification
  ├─ Refunds
  ├─ Payouts
  └─ Reports
Operations
  ├─ Notifications
  ├─ Weekly operations
  ├─ Settings
  └─ Audit logs
```

---

## 5. Frontend architecture

```
src/
  app/
    App.jsx, router.jsx, providers.jsx
    guards/ (RequireAuth, RequireAdmin, RequireOnboarding)
  components/
    ui/ (Button, Input, Select, Dialog, Table, Tabs, Toast, Skeleton, EmptyState)
    layout/ (AppShell, StudentNav, AdminNav, Topbar)
    data/ (KpiCard, TrendChart, BarChart, RadialGauge, StatusPill)
  features/
    auth/ (api.js, hooks.js, pages/)
    profile/ (api.js, level-requests/)
    academics/ (api.js, admin/)
    materials/ (api.js, pages/, reader/, bookmarks/)
    exams/ (api.js, pages/, runner/, results/)
    competitions/ (api.js, pages/, registration/, admin/)
    notifications/ (api.js, pages/)
    payments/ (api.js, admin/)
    admin/ (overview/, students/, settings/, audit/)
  lib/
    supabase.js
    api/ (client.js, errors.js, pagination.js, contracts.js)
    offline/ (manifest.js, examStore.js, sync.js)
    theme.js
  styles/
    tokens.css, base.css, utilities.css
```

**Rules:**
- Pages never call `supabase.from` directly; they call `features/*/api.js`.
- Every API module returns a typed shape and throws a normalized `ApiError`.
- Business rules live in SQL/RPC, not in UI conditionals.
- Route-level lazy loading per module.
- No hardcoded levels, fees, or competition types; read reference data/settings.

---

## 6. API-first layering

```
Android / Web UI
      │
      ▼
Feature API modules (src/features/*/api.js)  ──►  Supabase JS / HTTP
      │                                              │
      ▼                                              ▼
Contracts & validation                      PostgREST + RPC + Storage
                                                     │
                                                     ▼
                                              RLS + SECURITY DEFINER
                                                     │
                                                     ▼
                                              PostgreSQL
```

- **Authentication:** Supabase GoTrue (email/phone/password, OTP, recovery). Android uses secure storage for the session; never reuse the browser cache.
- **Reads/writes:** PostgREST for simple own-row CRUD under RLS; **RPCs** for anything with business rules (exam timing, registration eligibility, result publication, notifications, payments).
- **Storage:** private buckets; signed URLs for authorized reads.
- **Versioning:** every material/exam carries `version` + `checksum`; `get_content_manifest(since)` returns changed published objects.
- **Errors:** stable SQLSTATEs mapped by the client (`42501` forbidden, `P0002` not found, `55000` invalid state, `23505` duplicate, `22023` validation).

Full contracts: `docs/API_SPEC.md`.

---

## 7. Design system direction

### Tokens

```
Dark
  bg          #070d18
  surface     #0d1626
  surface-2   #121f33
  border      #1e304d
  text        #e6eefc
  muted       #8fa3c0
  primary     #3b82f6
  primary-2   #22d3ee
  success     #34d399
  warning     #fbbf24
  danger      #f87171

Light
  bg          #f5f7fb
  surface     #ffffff
  surface-2   #eef2f8
  border      #dbe3ef
  text        #0f1b2d
  muted       #5b6b82
  primary     #1d4ed8
  primary-2   #0891b2
```

- Typography: one geometric sans for UI, one readable serif/sans for long-form reading; 1.25 scale.
- Spacing: 4/8/12/16/24/32/48/64.
- Radius: 10/14/20; shadows: 1 ambient + 1 key light.
- Motion: 120–240 ms ease-out; page fade/slide 8–12 px; charts draw once; respect `prefers-reduced-motion`.
- Components: button, field, select, tabs, dialog, sheet, toast, skeleton, empty state, table, pagination, status pill, progress, chart card.
- Reader: dedicated dark/light surface, page rail, zoom, search, bookmark, progress, full-screen.

### Do not
- Use decorative gradients on every card.
- Animate layout-affecting properties.
- Hide business state behind color alone.
- Ship text-heavy dashboards.

---

## 8. Delivery phases

| Phase | Deliverable | Gate |
|---|---|---|
| 1 | Audit (this doc) | Live schema captured |
| 2 | Blueprint + API spec + SQL plan | Approved |
| 3 | Design tokens + UI kit + app shell | Theme + responsive nav |
| 4 | Student: auth/profile → materials/reader → free exams → competitions → notifications | Each module tested |
| 5 | Admin: academics → materials → exams → competitions/results → payments → settings/audit | Each module tested |
| 6 | API hardening, offline manifest, Android contracts | Contract tests |
| 7 | Performance, accessibility, security, end-to-end | Release checklist |

---

## 9. Non-functional requirements

- **Security:** RLS on every table; `SECURITY DEFINER` RPCs with explicit `search_path`; no service key in clients; admin checks in SQL.
- **Performance:** route-level code splitting; paginated feeds; indexes on `(status, level, created_at)` and `(user_id, created_at)`; no N+1 in admin tables.
- **Reliability:** idempotent submissions (`client_token`, unique attempt keys); server-side deadlines; no duplicate results.
- **Accessibility:** WCAG AA contrast, keyboard navigation, focus states, semantic landmarks.
- **Offline:** IndexedDB cache for materials/exams; manifest sync; conflict resolution by `updated_at`/`version`.
- **Observability:** audit logs for admin actions; error boundaries; structured client errors.
- **Testing:** SQL tests for RLS/RPCs; component tests for reader/exam runner; E2E for registration → exam → result → publication.
