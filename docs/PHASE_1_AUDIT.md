# BR@VO — Phase 1: Existing System Audit

**Date:** 2026-12-03
**Scope:** everything in this repository (`src/**`, `supabase/**`, root docs/config).
**Method:** static inspection only. No live database or Supabase dashboard was queried.
**Status:** read-only. No existing file was deleted or rewritten by this audit.

---

## 1. Executive summary

Five findings determine the rebuild strategy:

1. **The repository SQL is not the deployed schema.** The frontend calls **16 RPCs** and reads **4 tables** that do not exist anywhere in the checked-in SQL. Examples: `get_competition_feed`, `start_academic_exam`, `finalize_competition_results`, `exam_library`, `competition_rounds`, `academic_exam_schedules`.
2. **The schema has two competing definitions.** `SETUP.sql` defines one `competitions` shape; `PHASES_3_6_SETUP.sql` drops and recreates it with a different shape. Migration history only covers the first several phases.
3. **The frontend is a set of monoliths with no API layer.** `AdminExaminations.jsx` is 1,464 lines, `CompetitionPage.jsx` 937, `StudyRoomPage.jsx` 610, `ExamPage.jsx` 520. All data access is direct `supabase.from(...)` / `supabase.rpc(...)` inside page components.
4. **The current business model does not match the master prompt.** Competitions are `weekly_arena` / `grand_milestone`, not `grand_premium` / `weekly_challenge`; free examinations are not a first-class concept; leaderboards are visible without a publication gate; notifications are not level-targeted.
5. **Several high-value assets are reusable.** Authentication (email + phone + OTP + recovery + offline profile cache), the in-app PDF reader, the Bravos study engine, the admin shell, the design tokens, and most of the domain tables are sound foundations.

**Recommendation:** a **strangler rebuild** (new app shell + API modules + additive migrations) rather than a destructive rewrite. Do not drop tables. Reconcile the live schema first, then migrate.

---

## 2. Technology stack

| Layer | Current | Assessment |
|---|---|---|
| UI | React 19.1, React Router 7.8 | Keep |
| Build | Vite 7.1 + `vite-plugin-pwa` 2.0 | Keep |
| Icons | `lucide-react` | Keep |
| PDF | `pdfjs-dist` 6.5 | Keep; already used by the reader |
| Presentations | `@web-ppt/core` + viewer | Keep for PPT materials |
| Backend | Supabase (Postgres + Auth + Storage + PostgREST) | Keep |
| Styling | single `src/styles.css` (4,439 lines) + CSS variables | Replace with tokens + component styles |
| State | React local state + one `AuthContext` | Needs domain hooks/stores |
| API layer | none; calls scattered in pages | Must be introduced |
| Tests | none in repo | Must be added for critical flows |
| Language | JavaScript/JSX | Optional TS migration; not required for rebuild |

---

## 3. Frontend map

### 3.1 Entry points and routing

- `src/main.jsx` → `AuthProvider` → `App`.
- `src/App.jsx` defines 20 routes.
- Only two real shells:
  - `DashboardPage.jsx` for every student route (`/dashboard`, `/hub`, `/materials`, `/exams`, `/competitions`, `/study-room`, `/bravos`, `/analytics`, `/leaderboard`, `/rewards`, `/notifications`). It switches inner content by `location.pathname`.
  - `AdminPage.jsx` for `/admin/:section`.
- Consequence: route-level code splitting and deep-linking are weak; every student route loads the whole dashboard bundle.

### 3.2 Largest components (change-risk)

| File | Lines | Problem |
|---|---:|---|
| `admin/AdminExaminations.jsx` | 1,464 | Exam library, schedules, rounds, monitoring, question picker in one file |
| `CompetitionPage.jsx` | 937 | Feed, registration, payment, arena, results |
| `StudyRoomPage.jsx` | 610 | Materials, downloads, reader, sessions, wallet |
| `ExamPage.jsx` | 520 | Feed, start, answer, submit, results |
| `admin/AdminAcademics.jsx` | 516 | Courses, topics, materials, question bank |
| `AuthPage.jsx` | 478 | Registration, login, phone OTP |
| `styles.css` | 4,439 | Global; no component boundaries |

### 3.3 Reusable UI assets

- `components/StudyDocumentViewer.jsx` (528 lines): PDF rendering, page navigation, zoom, in-document search, progress, dark/light reading — the core of the required reader.
- `components/DesignSystem.jsx`: `KpiCard`, `Sidebar`, `TrendChart`, `BarChart`, `RadialGauge`, `ProgressTrack`, mobile frames.
- `components/UI.jsx`: brand, loading screen, notices.
- `context/AuthContext.jsx`: session restore, profile + role loading, offline profile cache, suspension handling.
- `lib/studyStore.js` (381) + `lib/studySync.js` (140): offline-first IndexedDB study sessions and Bravos sync.
- `lib/importers/*` and `lib/offlineExams.js`: offline question import foundation.

### 3.4 Theme / design system state

- Theme switching exists: `data-theme="light|dark"` plus `prefers-color-scheme`.
- Current palette: green-tinted backgrounds and **amber/gold** accent (`--accent: #f2a516`).
- Master prompt asks for **deep navy / charcoal with blue + cyan accents**.
- No spacing scale, typography scale, component tokens, motion tokens, or empty-state library.

---

## 4. Database map

### 4.1 Tables defined in checked-in SQL

**Phase 1–2 (`SETUP.sql`):**
`academic_levels`, `streams`, `profiles`, `user_roles`, `competitions`, `competition_registrations`, `study_documents_metadata`, `study_sessions`, `weekly_bravo_balances`, `daily_streak_registry`, `weekly_document_activity`, `bravo_transactions`, `study_sync_logs`.

**Phase 3–6 (`PHASES_3_6_SETUP.sql`):**
`competitions` (recreated), `competition_registrations` (recreated), `payments`, `payment_receipts`, `financial_transactions`, `refunds`, `courses`, `academic_topics`, `academic_materials`, `question_bank`, `examinations`, `examination_sessions`, `examination_questions`, `examination_answers`, `competition_result_snapshots`, `competition_results`, `payouts`, `notifications`, `audit_logs`, `system_settings`, `weekly_operations`, `weekly_operation_steps`.

**Migrations add:** `universities`, `profiles.academic_level_id/stream_id/account_status`, exam RPCs, academic-materials bucket, performance/leaderboard functions, and the December readiness tables (`academic_tracks`, `offline_examinations`, `student_materials`, `competition_imports`).

### 4.2 Tables the frontend reads but the repo never creates

| Table | Used by | Impact |
|---|---|---|
| `exam_library` | `AdminExaminations.jsx:172,401` | Admin exam library |
| `exam_library_questions` | `AdminExaminations.jsx:270` | Question selection |
| `academic_exam_schedules` | `AdminExaminations.jsx:188,444,525` | Scheduling |
| `competition_rounds` | `AdminExaminations.jsx:193,497,545` | Multi-round competitions |

These must be captured from the live database before any migration. If they are absent, the corresponding admin screens are already broken.

### 4.3 RPC drift — called by the frontend, missing from checked-in SQL

| RPC | Caller |
|---|---|
| `get_competition_feed` | `CompetitionPage.jsx:133` |
| `get_student_academic_exam_feed` | `ExamPage.jsx:72`, `analytics.js:154` |
| `start_academic_exam` | `ExamPage.jsx:106` |
| `get_academic_exam_session` | `ExamPage.jsx:122` |
| `save_academic_exam_answer` | `ExamPage.jsx:159` |
| `submit_academic_exam` | `ExamPage.jsx:203` |
| `admin_save_exam_library` | `AdminExaminations.jsx:358` |
| `finalize_competition_results` | `AdminResults.jsx` |
| `admin_review_competition_payment` | `AdminPayments.jsx` |
| `admin_update_refund` | `AdminPayments.jsx` |
| `admin_update_payout` | `AdminResults.jsx` |
| `admin_send_notification` | `AdminNotifications.jsx` |
| `admin_update_system_settings` | `AdminSettings.jsx` |
| `admin_financial_report` | `AdminReports.jsx` |
| `admin_open_weekly_operation` | `AdminWeeklyOperations.jsx` |
| `admin_complete_weekly_operation_step` | `AdminWeeklyOperations.jsx` |

**Also missing:** `public.has_role(uuid, text)` — used by newer policies but not defined in checked-in SQL.

**Defined but apparently unused:** `start_examination`, `submit_examination_answer`, `submit_examination`, `get_examination_session`, `get_student_exam_feed`, `record_examination_signal`. The frontend uses the `academic_*` variants instead. This is schema drift, not dead code to delete.

### 4.4 Relationship and policy gaps

| Area | Gap |
|---|---|
| Academic level changes | No request/approval table; profiles are directly editable by the owner |
| Materials | `academic_materials.course_id` is mandatory; no subject/topic index, no text/image types, no draft/archive, no versioning |
| Reader | No bookmarks or reading-progress tables |
| Free exams | `examinations.competition_id NOT NULL`; sessions require an eligible registration; RPCs reject non-competition exams |
| Question types | `question_bank.choices` must have exactly 4; no true/false or multi-select |
| Competition programs | Types are `weekly_arena`/`grand_milestone`; no configurable program catalog |
| Results publication | `get_competition_leaderboard` returns results for any non-draft competition; **no publication gate** |
| Notification targeting | `notifications` is per-user only; no campaign/audience level |
| Results corrections | No audited correction workflow |
| Offline sync | No content manifest/version endpoint |
| Audit | No triggers for level changes, publication, or material changes |

### 4.5 Security observations

- RLS is enabled on most tables, but `PHASES_3_6_SETUP.sql` defines **no policies** for its tables. Relying on RLS-enabled-with-no-policy means deny-all for clients, which may explain why some screens depend on RPCs.
- `competition_results` is directly readable by authenticated users per the checked-in policies; publication must be enforced in a view/RPC, not only in UI.
- The `AdminRoute` in `App.jsx` is UI-only; every admin action must also be authorized in SQL.
- No service-role key is present in frontend code. Keep it that way.
- The offline profile cache stores role/account status locally; it must never be used for server authorization.

---

## 5. Feature matrix against the master prompt

| Requirement | Current state | Verdict |
|---|---|---|
| Five levels, mandatory at registration | Yes (`academic_levels`, AuthPage) | ✅ Reuse |
| Academic level change request + admin approval | No | ❌ Build |
| Materials open across all levels | Partially (course list is not gated) | ⚠️ Formalize |
| Subject → course → topic hierarchy | Courses + topics; no subjects | ⚠️ Extend |
| PDF / text / image / download materials | PDF/PPT only | ⚠️ Extend |
| Integrated reader (zoom, search, bookmarks, progress) | Reader exists; bookmarks/progress persistence missing | ⚠️ Extend |
| Admin material lifecycle (draft/publish/archive/replace) | Upload + hide/show + delete | ⚠️ Extend |
| Free examinations independent of competitions | No | ❌ Build |
| MCQ + true/false + other formats | MCQ only, exactly 4 choices | ❌ Extend |
| Server-persisted exam deadline | Competition exam RPC does it; free exams do not exist | ⚠️ Generalize |
| Offline exam architecture | Foundation added Dec 2026 | ✅ Foundation |
| Two competition programs with configurable fees | Two types exist, but different names; fee per row | ⚠️ Rename + settings |
| Strict level-only eligibility | Feed filters by level, but backend rules are partial | ⚠️ Enforce |
| Level-targeted notifications | No | ❌ Build |
| Private results until admin publishes | No | ❌ Build (critical) |
| Audited result corrections | No | ❌ Build |
| Admin dashboard breadth | Broad but monolithic and partly broken | ⚠️ Rebuild UI |
| Design system (navy/cyan, motion, tokens) | Amber/green palette, global CSS | ❌ Rebuild |
| API-first for Android | No API layer; direct SDK calls | ❌ Introduce |
| Content versioning for offline | No | ❌ Build |
| Automated tests | None | ❌ Add |

---

## 6. What to preserve

**Keep as-is (no destructive change):**
- `auth.users`, `profiles`, `user_roles` and the registration trigger.
- `payments`, `payment_receipts`, `refunds`, `financial_transactions`, `payouts`, `competition_registrations`, `competition_results`, `competition_result_snapshots`, `audit_logs`.
- `competitions` rows and their history.
- `academic_levels`, `streams`, `universities`.
- Study/Bravos tables (`study_documents_metadata`, `study_sessions`, `weekly_bravo_balances`, `daily_streak_registry`, `weekly_document_activity`, `bravo_transactions`, `study_sync_logs`).
- `academic_materials` files in the `academic-materials` bucket.
- RLS intent and grants; extend, don't replace.

**Reuse in the new frontend:**
- `AuthContext` (session, offline profile, suspension).
- `StudyDocumentViewer` (promote to `features/reader`).
- `lib/studyStore.js`, `lib/studySync.js`, `lib/importers/*`, `lib/offlineExams.js`.
- `DesignSystem` primitives (restyle, don't rewrite logic).
- Admin shell/navigation structure (reorganize sections).

**Retire only after migration proof:**
- The route-switching `DashboardPage` monolith.
- `CompetitionPage` and `AdminExaminations` internals (split into features).
- The 4,439-line global stylesheet (replace gradually).
- Any table that live audit proves unused — with explicit authorization.

---

## 7. Data-preservation plan

1. **Back up first:** Supabase Dashboard → Database → Backups; additionally `pg_dump` schema + data.
2. **Capture live schema** with `docs/sql/00_live_schema_audit.sql`.
3. **Diff** live schema against this repo; add every missing table/RPC to version control before changing anything.
4. **Additive migrations only** until the new frontend is live.
5. **Dual-read/dual-write** during transition where a table is renamed (views first, then migrate, then drop the view only after approval).
6. **No `drop table` / `drop column` in the rebuild migrations.** Deprecate with comments and a later, separately approved cleanup migration.

---

## 8. Recommended rebuild strategy

**Strangler, in this order:**

1. **Reconcile SQL** (audit → capture missing objects → check in).
2. **Introduce the API/domain layer** (`src/features/*/api.js`, `src/lib/api/*`) so pages stop calling Supabase directly.
3. **Build the new app shell** (role-aware routes, layout, theme tokens) beside the old one.
4. **Port student modules** one at a time: auth/profile → materials/reader → free exams → competitions → notifications/results.
5. **Port admin modules** one at a time: academics → materials → exams → competitions/results → payments → settings/audit.
6. **Cut over route by route** behind a flag; keep the old page accessible until its replacement passes tests.
7. **Add Android-facing contracts** (content manifest, sync RPCs) once the web data model is stable.

Avoid a big-bang rewrite: the database drift means the first priority is truth, not new screens.

---

## 9. Immediate next actions

1. Run `docs/sql/00_live_schema_audit.sql` in the Supabase SQL Editor and export the result.
2. Add the 4 missing tables and 16 missing RPC definitions to version control (from the live database).
3. Decide the canonical exam model: `examinations` (recommended) with compatibility views for `exam_library` / `academic_exam_schedules` during transition.
4. Apply the additive migrations in `docs/SQL_IMPLEMENTATION_PLAN.md` in order.
5. Begin the new frontend shell only after steps 1–4 are verified.
