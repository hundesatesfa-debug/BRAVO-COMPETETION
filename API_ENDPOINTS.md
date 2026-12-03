# API Endpoints — BRAVO Academy / BR@VO

Complete inventory of every API endpoint exposed or consumed by this repository, scanned 2026-11-25. Covers all tracked source (`src/**`), all SQL (`supabase/**`), build config, and docs. No files were changed by the scan.

**There is no hand-written backend server in this repository.** All runtime API traffic goes through one Supabase JS client created at `src/lib/supabase.js:13-20`. Endpoints are therefore Supabase-managed HTTP routes (Auth / PostgREST / Storage) plus PostgreSQL RPC functions. There is no GraphQL, tRPC, gRPC, JSON-RPC, Supabase Edge Function, webhook receiver, or custom REST server; see §15 for the negative-evidence summary.

## Evidence labels

| Label | Meaning |
|---|---|
| **CALL** | Concrete SDK call in active frontend code (file:line given). |
| **SQL** | Function, policy, or grant verified in a checked-in SQL file (file:line given). |
| **INFERRED** | HTTP route derived from standard Supabase conventions, or response shape inferred from what the UI reads. Not a literal URL in source. |
| **MISSING** | Called by the frontend (or required by SQL) but **no definition exists in the checked-in SQL**. Confirm against the live project. |
| **LEGACY** | Present in an unreferenced component; not reached by the active app. |

## 1. Base URLs, router prefixes, and auth middleware

| Prefix | Purpose | Auth ("middleware") | Defined by |
|---|---|---|---|
| `https://<project>.supabase.co` (value of `VITE_SUPABASE_URL`) | All API traffic. Publishable key from `VITE_SUPABASE_PUBLISHABLE_KEY`, fallback `VITE_SUPABASE_ANON_KEY`. | SDK attaches `apikey: <publishable key>` and `Authorization: Bearer <access token>` after sign-in. | `src/lib/supabase.js:3-20`; `.env.example:1-2` |
| `/auth/v1/*` | Supabase Auth (GoTrue): signup, login, OTP, recovery, logout. | Public for signup/login/recovery/verify; recovery-session bearer for `PUT /user`. | SDK methods listed in §2 |
| `/rest/v1/<table>` | PostgREST table CRUD. Query string carries `select=`, filters (`eq`, `in`, `gte`, `ilike`, `is`), `order`, `limit`/`range`. | RLS + table grants. `anon` has only `academic_levels` / `streams` SELECT. Everything else is `authenticated`; admin rows gated by `has_role('admin')`. | `SETUP.sql:349-356, 420-439`; migrations |
| `/rest/v1/rpc/<function>` | `POST` with a JSON body of named arguments. | Function-level `GRANT EXECUTE ... TO authenticated` + in-function `auth.uid()` / admin checks. No RPC is granted to `anon`. | §3–§12 |
| `/storage/v1/object/<bucket>/<path>` | Private bucket uploads/downloads/deletes. | `storage.objects` RLS policies; `authenticated` only. | `20261113153216_academic_materials_storage_bucket.sql:27-67` |
| `/storage/v1/object/sign/<bucket>/<path>` | Short-lived signed object URLs. | `authenticated`; admin UI only. | `AdminPayments.jsx:43` |
| `/functions/v1/*` | Supabase Edge Functions. | **None exist** — no `functions.invoke`, no `supabase/functions/` directory. | §15 |

**Response conventions:** table reads return JSON arrays of row objects; `.single()` returns one object (errors with `PGRST116` if not exactly one row); `.maybeSingle()` returns one object or `null`; `{ count: 'exact' }` exposes `count` separately (`AdminAcademics.jsx:170`). Inserts/updates/deletes return affected rows (all callers ignore them). RPC responses follow each function's `RETURNS` clause. All SDK calls resolve to `{ data, error }`.

**Authorization primitives:** `auth.uid()` for row ownership; `public.has_role(_role app_role)` (`SETUP.sql:151-164`, `SECURITY DEFINER`, `STABLE`, granted to `authenticated`) for admin checks in older policies; the React `AdminRoute` gate in `App.jsx` is UI-only and not an API boundary. Newer migrations and storage policies call `public.has_role(uuid, text)`, which is **not defined in any checked-in SQL** (`20261110192412_examination_rpc_backend.sql:20-22`; `20261113153216...sql:34,45,66`).

---

## 2. Authentication & account (REST `/auth/v1`)

All routes **INFERRED** from SDK methods; payloads are **CALL**-verified.

| Endpoint | SDK call (source) | Request | Auth | Response / behavior |
|---|---|---|---|---|
| `POST /auth/v1/signup` | `signUp` — `AuthPage.jsx:155-172` | `{ email\|phone, password, options: { data: { full_name, phone, academic_level, stream, school_name, cbe_account_number, academic_level_id, stream_id }, emailRedirectTo: origin + '/welcome' (email only) } }` | Public | `{ user, session }`; `session` may be `null` pending email confirmation or phone SMS verification. Auth trigger creates `profiles` + a `student` role (`SETUP.sql:177-248`, trigger `on_auth_user_created` at `:291-294`). |
| `POST /auth/v1/token?grant_type=password` | `signInWithPassword` — `AuthPage.jsx:195` | `{ email\|phone, password }` | Public | `{ user, session }`; app then loads profile/role/payment state (§3). |
| `POST /auth/v1/verify` | `verifyOtp` — `AuthPage.jsx:82-86`, `AccountRecoveryPage.jsx:37` | `{ phone, token: 6-digit code, type: 'sms' }` | Public | `{ user, session }`; error surfaced. |
| `POST /auth/v1/otp` | `signInWithOtp` — `AccountRecoveryPage.jsx:54, 84` | `{ phone, options: { shouldCreateUser: false } }` | Public | SMS code sent; resend uses the same call. Provider enablement is live config, not verifiable here. |
| `POST /auth/v1/recover` | `resetPasswordForEmail` — `AccountRecoveryPage.jsx:46-48` | `{ email, redirectTo: origin + '/reset-password' }` | Public | Recovery email; redirect must be allowlisted in Auth config. |
| `PUT /auth/v1/user` | `updateUser` — `AccountRecoveryPage.jsx:127` | `{ password }` (client requires ≥ 8 chars) | Recovery session bearer | `{ user }`; app refreshes account state. |
| `POST /auth/v1/logout` | `signOut` — `AuthContext.jsx:220` | none | Authenticated session | SDK clears persisted session; `error` surfaced. |
| Session restore / refresh (no fixed source route) | `getSession`, `onAuthStateChange` — `AuthContext.jsx:173, 192`; `AccountRecoveryPage.jsx:107, 111` | none | Persisted browser session | `{ data: { session } }`; `PASSWORD_RECOVERY` event enables the password form. SDK performs any token refresh internally. |

---

## 3. Profiles, roles & reference data (REST `/rest/v1`)

| Endpoint | SDK call (source) | Request / query | Auth (RLS + grant) | Response |
|---|---|---|---|---|
| `GET /rest/v1/profiles` | `AuthContext.jsx:72-76` | `select=*&id=eq.<uid>` + `.single()` | `authenticated`; own row or admin (`SETUP.sql:367-370`) | One profile object; consumed fields include `academic_level`, `academic_level_id`, `stream`, `stream_id`, `phone`, `school_name`, `cbe_account_number`. |
| `GET /rest/v1/profiles` | `AuthContext.jsx:58-62` (called `:101, :104`) | `select=name&id=eq.<id>` + `.maybeSingle()` | Same | One object or `null`; `name` used to resolve level/stream labels. |
| `GET /rest/v1/profiles` | `AdminAudit.jsx:23`, `AdminExaminations.jsx:141`, `AdminPayments.jsx:34`, `AdminResults.jsx:42` | `select=id,full_name[,phone][,academic_level_id,stream_id]&id=in.(...)` | `authenticated`; admin read policy | Array of profiles, mapped by `id`. |
| `GET /rest/v1/profiles` | `AdminStudents.jsx:20-21` | `select=id,full_name,phone,university,department,academic_level_id,stream_id,created_at,school_name&order=created_at.desc&limit=300`, optional `full_name=ilike.%q%` | `authenticated`; admin read | Array. (`account_status` / `account_status_note` used by the suspension UI come from the separate self-load `select=*` at `AuthContext.jsx:72-76` → `App.jsx:17,25`.) |
| `GET /rest/v1/profiles` | `AdminNotifications.jsx:16` | `select=id,full_name,account_status&account_status=eq.active&order=full_name` | `authenticated`; admin read | Array of notification recipients. |
| `PATCH /rest/v1/profiles` | `DashboardPage.jsx:59-62` | body `{ full_name: string }`, `id=eq.<uid>` | `authenticated`; own row; **column grant only `full_name, avatar_url`** (`SETUP.sql:428-430`) | Affected rows ignored; UI calls `refreshAccount`. |
| `GET /rest/v1/user_roles` | `AuthContext.jsx:78-81` | `select=role&user_id=eq.<uid>` | `authenticated`; own row or admin (`SETUP.sql:380-383`); no client writes | Array of roles; `admin` wins over `student` default. |
| `GET /rest/v1/user_roles` | `AdminNotifications.jsx:17`, `AdminStudents.jsx:29` | `select=user_id&role=eq.student` | `authenticated`; admin read | Array of student IDs. |
| `GET /rest/v1/academic_levels` | `AuthContext.jsx:101`, `AdminStudents.jsx:30`, `AdminAcademics.jsx:154` | `select=id,name` (+ `order=id`) | **Public** (`anon` + `authenticated`), `using (true)` (`SETUP.sql:357-359`) | Array of `{ id, name }`. |
| `GET /rest/v1/streams` | `AuthContext.jsx:104`, `AdminStudents.jsx:31`, `AdminAcademics.jsx:155` | `select=id,name` (+ `order=id`) | **Public**, `using (true)` (`SETUP.sql:362-364`) | Array of `{ id, name }`. |
| `POST /rest/v1/rpc/has_role` | Not called by frontend; used by policies | `{ _role: 'admin' \| 'student' }` | `GRANT EXECUTE TO authenticated`; revoked from `public, anon` (`SETUP.sql:441-442`) | `boolean` — **SQL** (`SETUP.sql:151-164`). |

**Trigger-only functions (not endpoints):** `public.handle_new_user()` (`SETUP.sql:177-248`) and `public.set_updated_at()` (`SETUP.sql:166-174`) are explicitly revoked from all client roles (`SETUP.sql:443-444`) and fire only from `on_auth_user_created`, `profiles_set_updated_at`, and `competitions_set_updated_at` (`SETUP.sql:281-294`).

---

## 4. Study Room & Bravo wallet

| Endpoint | SDK call (source) | Request / query | Auth | Response |
|---|---|---|---|---|
| `POST /rest/v1/study_documents_metadata` (upsert) | `studySync.js:33-35`, `47-49`, `78-80` | Row or batch ≤100: `{ id, user_id, title, file_name, file_type, size_bytes, last_opened_at, created_at, updated_at, deleted_at }`; `onConflict: 'id'` | `authenticated`; own rows only; SELECT/INSERT/UPDATE granted, **DELETE not granted** (`SETUP.sql:570-616`) | Array of upserted rows (ignored). File bytes stay in IndexedDB. |
| `POST /rest/v1/rpc/sync_study_sessions` | `studySync.js:99-101` | `{ p_sessions: [{ id, document_id, started_at, ended_at, active_seconds, interaction_count, pages_viewed }] }`, batches ≤25 | `authenticated`; function enforces `auth.uid()`, ownership, ≤25, advisory lock (`SETUP.sql:619-876`) | **SQL-verified jsonb** `{ accepted_session_ids: uuid[], flagged_session_ids: uuid[], awarded_bravos: number }` (`SETUP.sql:872-876`). |
| `POST /rest/v1/rpc/get_bravo_wallet` | `studySync.js:122` (wrapped by `BravoWalletPage.jsx`, `StudentOverview.jsx`, `DashboardPage.jsx`); `StudyRoomPage.jsx:380` | `{}` | `authenticated`; `auth.uid()` required (`SETUP.sql:888, 892-894`) | **SQL-verified jsonb** `{ cycle_start, cycle_ends_at, study_seconds, study_bravos, unique_document_bravos, consistency_bravos, total_bravos, weekly_cap: 100, recent_transactions: [{ id, category, description, amount, created_at }] (≤20) }` (`SETUP.sql:896-927`). |
| `GET /rest/v1/study_sessions` | `studySync.js:140-147` | `select=active_seconds,started_at,validation_status&user_id=eq.<uid>&validation_status=eq.accepted&started_at=gte.<now-7d>&order=started_at.desc&limit=250` | `authenticated`; own rows (`SETUP.sql:588-590`); SELECT only | Array of rows. |
| `GET /rest/v1/daily_streak_registry` | `studySync.js:148-153` | `select=study_date,active_seconds,qualifying&user_id=eq.<uid>&order=study_date.desc&limit=35` | `authenticated`; own rows (`SETUP.sql:598-600`); SELECT only | Array of rows. |
| `GET /rest/v1/weekly_bravo_balances`, `GET /rest/v1/bravo_transactions` | Not called directly (data comes from `get_bravo_wallet`) | — | `authenticated`; own-row SELECT (`SETUP.sql:593-605`) | Arrays if queried directly. |
| `GET /rest/v1/weekly_document_activity`, `GET /rest/v1/study_sync_logs` | Not called | — | RLS enabled, **no policies and no grants** → denied | None. |

---

## 5. Academic content, question bank & materials storage

| Endpoint | SDK call (source) | Request / query | Auth | Response |
|---|---|---|---|---|
| `GET /rest/v1/academic_materials` (student) | `StudyRoomPage.jsx:205-207` | `select=id,title,description,object_path,mime_type,size_bytes,courses(code,title)&active=eq.true&order=created_at.desc&limit=200` | `authenticated`; no table policy in checked-in SQL — relies on deployed SQL/Storage policy | Array; nested `courses.code`, `courses.title`. |
| `GET /rest/v1/academic_materials` (admin) | `AdminAcademics.jsx:157` | `select=*&order=created_at.desc&limit=300` | `authenticated`; admin expected | Array. |
| `POST /rest/v1/academic_materials` | `AdminAcademics.jsx:249-252` | `{ course_id, title, description, object_path, mime_type, size_bytes, created_by }`; upload is rolled back if insert fails | `authenticated`; admin expected | Array (ignored). |
| `PATCH /rest/v1/academic_materials` | `AdminAcademics.jsx:265` | `{ active }`, `id=eq.<id>` | `authenticated`; admin expected | Array (ignored). |
| `DELETE /rest/v1/academic_materials` | `AdminAcademics.jsx:273-275` | `id=eq.<id>` (Storage object removed first at `:273`) | `authenticated`; admin expected | Array (ignored). |
| `GET /rest/v1/courses` | `AdminAcademics.jsx:153`; `AdminExaminations.jsx:174-178` | `select=*&order=title` or `select=id,code,title,academic_level,stream&active=eq.true&order=title` | `authenticated`; no checked-in policy | Array. |
| `POST /rest/v1/courses` | `AdminAcademics.jsx:211-217` | `{ code, title, academic_level, stream, created_by }` | `authenticated`; admin expected | Array (ignored). |
| `GET /rest/v1/academic_topics` | `AdminAcademics.jsx:156` | `select=*&order=week_number&order=title` | `authenticated`; no checked-in policy | Array. |
| `POST /rest/v1/academic_topics` | `AdminAcademics.jsx:230` | `{ course_id, title, week_number, created_by }` | `authenticated`; admin expected | Array (ignored). |
| `GET /rest/v1/question_bank` | `AdminAcademics.jsx:170-177`; `AdminExaminations.jsx:236-244` | `select=*, count=exact`, optional `prompt=ilike`, `course_id/topic_id/difficulty/active` filters, `range(start,end)`; exam picker selects `id,prompt,choices,correct_choice_id,explanation,difficulty,topic_id,course_id` with `course_id` + `active=true`, limit 500 | `authenticated`; **admin-only** via permissive + restrictive policies (`20261110192412...sql:62-87`) | `{ data: rows, count }`. Contains answer keys — must not be exposed to students. |
| `POST /rest/v1/question_bank` | `AdminAcademics.jsx:313, 385` | Single row or batch: `{ course_id, topic_id, prompt, choices: [{ id, text }], correct_choice_id, explanation, difficulty, active, created_by }` | `authenticated`; admin-only policies | Array (ignored). |
| `PATCH /rest/v1/question_bank` | `AdminAcademics.jsx:312, 330` | Full payload by `id=eq.<id>`, or `{ active }` by `id` | `authenticated`; admin-only policies | Array (ignored). |
| `POST /storage/v1/object/academic-materials/<course_id>/<uuid>-<filename>` | `AdminAcademics.jsx:247` | File (PDF / PPT / PPTX, ≤50 MiB) with `contentType`, `upsert: false` | `authenticated`; admin-only INSERT policy (`20261113153216...sql:27-35`) | `{ data: { path } }` (only `error` consumed). |
| `DELETE /storage/v1/object/academic-materials` | `AdminAcademics.jsx:254, 273` | body `{ prefix/object paths }` via `.remove([objectPath])` | `authenticated`; admin-only DELETE policy (`20261113153216...sql:59-67`) | Array of removed paths. |
| `GET /storage/v1/object/academic-materials/<object_path>` | `StudyRoomPage.jsx:262` | `object_path` from `academic_materials` | `authenticated`; SELECT policy requires active material whose course level/stream matches the student's profile, or admin (`20261113153216...sql:37-57`) | `Blob`, converted to local `File`. Bucket is **private** (`public = false`, 50 MiB limit, MIME allowlist — `:3-25`). |

---

## 6. Competitions & registrations

| Endpoint | SDK call (source) | Request / query | Auth | Response |
|---|---|---|---|---|
| `POST /rest/v1/rpc/get_competition_feed` | `CompetitionPage.jsx`, `StudentResultsPage.jsx` | `{}` | `authenticated`; **MISSING** SQL definition; both callers now fall back to `GET /rest/v1/competitions` | **INFERRED** array or `{ competitions: [] }`; normalized by `src/lib/competitionFeed.js:1-14`, which flattens `registration.id` / `registration.status`. UI consumes `id, title, competition_type, status, registration_opens_at, registration_deadline, starts_at, ends_at, entry_fee_etb, participant_limit/minimum_participants, academic_level, stream, university_id, registration_id, registration_status`. |
| `GET /rest/v1/system_settings` | `CompetitionPage.jsx:143-149` | `select=key,value&key=in.(telebirr_instructions,cbe_birr_instructions)` | `authenticated`; no checked-in policy | Array of `{ key, value }` used as payment instructions. |
| `GET /rest/v1/payments` (student) | `CompetitionPage.jsx:151-157` | `select=id,registration_id,method,amount_etb,transaction_reference,status,review_note,submitted_at&user_id=eq.<uid>&order=submitted_at.asc` | `authenticated`; **no student SELECT policy in checked-in SQL** (only admin policy at `20261109120000...sql:133-137`) | Array mapped by `registration_id`. |
| `POST /rest/v1/competition_registrations` | `CompetitionPage.jsx` `register()` | `{ competition_id, user_id, status: 'awaiting_payment' }` | `authenticated`; category-checked INSERT policy in `20261130130000...sql` | Row inserted. Replaces the missing `register_for_competition` RPC. |
| `PATCH /rest/v1/competition_registrations` | `CompetitionPage.jsx` `withdraw()` / `requestRefund()` | `{ status: 'withdrawn' \| 'refund_pending' }` with `id=eq.<id>&user_id=eq.<uid>` | `authenticated`; own-row update policy required | Result ignored. Replaces the two missing registration RPCs. |
| `GET /rest/v1/competitions` (admin) | `AdminCompetitions.jsx`; `AdminResults.jsx:32`; `AdminWeeklyOperations.jsx:30` | `select=*&order=starts_at.desc`; weekly mode adds `competition_type=eq.weekly_arena&order=ends_at.desc` | `authenticated`; own read policy for published/closed + admin CRUD (`SETUP.sql:386-408`) | Array. |
| `POST /rest/v1/competitions` / `PATCH /rest/v1/competitions` | `AdminCompetitions.jsx` `save()` / `changeStatus()` | Draft fields including `academic_level, stream, university_id` and `status` patch | `authenticated`; admin INSERT/UPDATE policies in `SETUP.sql:391-400` | Result ignored. Replaces the missing `admin_save_competition` and `admin_set_competition_status` RPCs. |
| `POST /rest/v1/payments` | `CompetitionPage.jsx` `submitPayment()` | `{ registration_id, competition_id, user_id, method, amount_etb, transaction_reference, receipt_object_path, receipt_mime_type, receipt_size_bytes, status: 'pending' }` | `authenticated`; INSERT policy required; receipt columns added in `20261130130000...sql` | Result ignored. Replaces the missing `submit_competition_payment` RPC. |
| `POST /rest/v1/rpc/get_competition_leaderboard` | `LeaderboardPage.jsx`; `AdminResults.jsx`; `StudentResultsPage.jsx` | `{ p_competition_id: uuid }` | `SECURITY DEFINER`; defined in `20261130130000...sql` | Array of `{ rank, user_id, student_name, final_score, is_winner, reward_amount_etb }`. |

---

## 7. Payments, receipts, refunds & payouts

| Endpoint | SDK call (source) | Request / query | Auth | Response |
|---|---|---|---|---|
| `POST /storage/v1/object/payment-receipts/<uid>/<registration_id>/<uuid>-<filename>` | `CompetitionPage.jsx:429-435` | File (JPEG/PNG/WEBP/PDF, ≤5 MiB) with `contentType`, `cacheControl: '3600'`, `upsert: false` | `authenticated`; bucket policy **not in checked-in SQL** — treat as private | `{ data: { path } }`; path is passed to the payment RPC. |
| `POST /rest/v1/rpc/submit_competition_payment` | `CompetitionPage.jsx:443-453` | `{ p_registration_id: uuid, p_method: 'telebirr' \| 'cbe_birr', p_transaction_reference: string, p_receipt_path: string, p_mime_type: string, p_size_bytes: number }` | `authenticated`; **MISSING** SQL definition | Result ignored; on error the uploaded object is deleted (`CompetitionPage.jsx:456-458`). No provider API is called — payment is a manual transfer plus reference/receipt. |
| `DELETE /storage/v1/object/payment-receipts` | `CompetitionPage.jsx:456-458` | `.remove([path])` rollback | `authenticated` | Array (ignored). |
| `GET /rest/v1/payments` (admin) | `AdminPayments.jsx:26` | `select=*&order=submitted_at.desc&limit=300` | `authenticated`; admin-only SELECT (`20261109120000...sql:127-137`) | Array with `id, user_id, competition_id, status, amount_etb, method, transaction_reference, submitted_at, review_note`. |
| `GET /rest/v1/payment_receipts` (admin) | `AdminPayments.jsx:36` | `select=payment_id,object_path,mime_type&payment_id=in.(...)` | `authenticated`; no checked-in policy | Array keyed by `payment_id`. |
| `POST /storage/v1/object/sign/payment-receipts/<object_path>` | `AdminPayments.jsx:43` | `createSignedUrl(object_path, 300)` | `authenticated`; admin UI | `{ data: { signedUrl } }`, 5-minute expiry. |
| `POST /rest/v1/rpc/admin_review_competition_payment` | `AdminPayments.jsx:53` | `{ p_payment_id: uuid, p_decision: 'verified' \| 'rejected', p_note: string \| null }` | `authenticated`; admin expected; **MISSING** SQL definition | Result ignored. |
| `GET /rest/v1/refunds` (admin) | `AdminPayments.jsx:25` | `select=*&order=created_at.desc&limit=300` | `authenticated`; no checked-in policy | Array with `id, user_id, competition_id, status, requested_at, external_reference, note, review_note`. |
| `POST /rest/v1/rpc/admin_update_refund` | `AdminPayments.jsx:60-62` | `{ p_refund_id: uuid, p_status: string, p_reference: string \| null, p_note: string \| null }` | `authenticated`; admin expected; **MISSING** SQL definition | Result ignored. |
| `GET /rest/v1/payouts` (student & admin) | `StudentResultsPage.jsx:33` (`user_id=eq.<uid>`, `order=created_at.desc`); `AdminResults.jsx:33` (`select=*`, `order=created_at.desc`, `limit=500`) | see calls | `authenticated`; admin-only SELECT policy in checked-in SQL (`20261109120000...sql:139-143`); **no student policy** | Array; consumed `id, result_id, competition_id, user_id, amount_etb, status, transaction_reference, paid_at, note`. |
| `POST /rest/v1/rpc/admin_update_payout` | `AdminResults.jsx:70-72` | `{ p_payout_id: uuid, p_status: string, p_reference: string \| null, p_note: string \| null }` | `authenticated`; admin expected; **MISSING** SQL definition | Result ignored. |

---

## 8. Examinations — student (academic exam flow used by the current UI)

**Five RPCs in this table are CALL-verified and MISSING from the checked-in SQL** (no `academic_exam_*` / `exam_library` definitions exist in any `.sql` file). The sixth, `record_examination_signal`, is documented but not called by the active UI and is SQL-defined (§8 below). Verify signatures and response shapes on the live database before use.

| Endpoint | SDK call (source) | Request | Auth | Response expected by the caller |
|---|---|---|---|---|
| `POST /rest/v1/rpc/get_student_academic_exam_feed` | `ExamPage.jsx:53-55` | `{}` | `authenticated` | Array or `{ exams: [] }`; consumed `schedule_id, session_id, session_status, title, description, course_title, opens_at, closes_at, question_count`. |
| `POST /rest/v1/rpc/start_academic_exam` | `ExamPage.jsx:86-91` | `{ p_schedule_id: uuid }` | `authenticated` | `{ session_id }` (then passed to the session RPC). |
| `POST /rest/v1/rpc/get_academic_exam_session` | `ExamPage.jsx:103-105` | `{ p_session_id: uuid }` | `authenticated` | `{ session_id, status, started_at, deadline_at, questions: [{ position, prompt, choices, selected_choice_id }], score, correct_count, total_questions }`. |
| `POST /rest/v1/rpc/save_academic_exam_answer` | `ExamPage.jsx:139-146` | `{ p_session_id: uuid, p_position: number, p_selected_choice_id: string }` | `authenticated` | Result ignored; local choice updated. |
| `POST /rest/v1/rpc/submit_academic_exam` | `ExamPage.jsx:183-188` | `{ p_session_id: uuid }` | `authenticated` | Object merged into session; `status`, `score`, `correct_count`, `total_questions` consumed. |
| `POST /rest/v1/rpc/record_examination_signal` | Documented in `BACKEND_API_DOCUMENTATION.md:125`; **no active call found** | `{ p_session_id, p_signal: 'tab_hidden' \| 'window_blur' \| 'connection_lost' }` | `authenticated`; SQL definition exists (below) | `void`. |

### SQL-defined examination RPCs not called by the current frontend

These are fully defined, granted to `authenticated`, and still exposed by `/rest/v1/rpc/*`, but `ExamPage.jsx` uses the academic-exam names above instead. They belong to the older competition-exam system. Source: `supabase/migrations/20261110192412_examination_rpc_backend.sql`.

| Endpoint | Signature / returns | Request | Auth | Response (SQL-verified) | Source |
|---|---|---|---|---|---|
| `POST /rest/v1/rpc/get_student_exam_feed` | `()` → `jsonb` | `{}` | `auth.uid()` required; suspended profiles rejected; published competitions only | `{ examinations: [...], exams: [...] }`; each item `{ id, title, exam_type, week_number, question_count, seconds_per_question, opens_at, closes_at, allow_previous_navigation, window_open, session_id, session_status, score, course_id, course_code, course_title, course: {...}, competition_id, competition_title, competition: {...}, registration_id, registration_status, registration: {...} }` | `:111-233` |
| `POST /rest/v1/rpc/start_examination` | `(uuid)` → `jsonb` | `{ p_examination_id: uuid }` | `auth.uid()`; not suspended; published competition; `eligible` registration; within schedule | Same session object as below | `:374-545` |
| `POST /rest/v1/rpc/get_examination_session` | `(uuid)` → `jsonb` | `{ p_session_id: uuid }` | `auth.uid()`; session must belong to caller; auto-expires past grace | `{ id, status, started_at, deadline_at, server_now, total_questions, questions: [{ position, starts_at, deadline_at, prompt, choices: [{ id, text }], selected_choice_id }] }` | `:235-372` |
| `POST /rest/v1/rpc/submit_examination_answer` | `(uuid, smallint, text)` → `void` | `{ p_session_id, p_position, p_choice_id }` | `auth.uid()`; ownership; in-progress/eligible/active; choice + time window validated | No payload | `:547-650` |
| `POST /rest/v1/rpc/submit_examination` | `(uuid)` → `jsonb` | `{ p_session_id: uuid }` | `auth.uid()`; ownership; idempotent for submitted/expired | `{ id, status, score, correct_count, total_questions, submitted_at, server_now }` | `:652-753` |
| `POST /rest/v1/rpc/record_examination_signal` | `(uuid, text)` → `void` | `{ p_session_id, p_signal }` | `auth.uid()`; whitelisted signals; ownership | No payload; appends de-duplicated `risk_flags`, increments `interruption_count` | `:755-830` |

Grants/revokes for all six: `20261110192412...sql:832-844` (revoked from `public, anon`; granted to `authenticated`). Exam session rows: direct `SELECT` is admin-only with a restrictive admin guard (`:91-109`); `examination_questions`, `examination_answers`, and `examinations` have no client grants.

---

## 9. Examinations & quizzes — admin/academic builder

| Endpoint | SDK call (source) | Request / query | Auth | Response |
|---|---|---|---|---|
| `POST /rest/v1/rpc/admin_save_exam_library` | `AdminExaminations.jsx:355-361` | `{ p_exam: { id?, title, description, course_id, question_count, seconds_per_question, reconnect_grace_seconds, allow_previous_navigation }, p_question_ids: uuid[] }` | `authenticated`; admin expected; **MISSING** SQL definition | `data` used as created exam ID (`AdminExaminations.jsx:383`). |
| `GET /rest/v1/exam_library` | `AdminExaminations.jsx:169-172` | `select=*&order=created_at.desc` | **MISSING** table in checked-in SQL | Array; `id, title, description, course_id, question_count, seconds_per_question, status, reconnect_grace_seconds, allow_previous_navigation`. |
| `PATCH /rest/v1/exam_library` | `AdminExaminations.jsx:398-402` | `{ status, updated_at }`, `id=eq.<id>` + `status=eq.<old status>` | admin expected; **MISSING** table | Array (ignored). |
| `GET /rest/v1/exam_library_questions` | `AdminExaminations.jsx:267-271` | `select=question_id,position&exam_id=eq.<id>&order=position` | admin expected; **MISSING** table | Array. |
| `GET /rest/v1/academic_exam_schedules` | `AdminExaminations.jsx:185-188` | `select=*&order=opens_at.desc` | admin expected; **MISSING** table | Array; `id, title, exam_library_id, access_mode, opens_at, closes_at, status`. |
| `POST /rest/v1/academic_exam_schedules` | `AdminExaminations.jsx:441-450` | `{ exam_library_id, title, access_mode, opens_at, closes_at, status: 'draft' }` | admin expected; **MISSING** table | Array (ignored). |
| `PATCH /rest/v1/academic_exam_schedules` | `AdminExaminations.jsx:522-525` | `{ status, updated_at }`, `id=eq.<id>` | admin expected; **MISSING** table | Array (ignored). |
| `GET /rest/v1/competition_rounds` | `AdminExaminations.jsx:190-193` | `select=*&order=created_at.desc` | admin expected; table exists only in the proposed rebuild (`ARCHITECTURE_ASSESSMENT.md:518-540`), **not in checked-in migration SQL** | Array; `id, competition_id, exam_library_id, round_number, title, opens_at, closes_at, status`. |
| `POST /rest/v1/competition_rounds` | `AdminExaminations.jsx:494-504` | `{ competition_id, exam_library_id, round_number, title, opens_at, closes_at, status: 'draft' }` | admin expected; **MISSING** table | Array (ignored). |
| `PATCH /rest/v1/competition_rounds` | `AdminExaminations.jsx:542-545` | `{ status, updated_at }`, `id=eq.<id>` | admin expected; **MISSING** table | Array (ignored). |
| `GET /rest/v1/examinations` (monitoring) | `AdminExaminations.jsx:117-120` | `select=*&order=opens_at.desc` | admin expected; no checked-in policy | Array. |
| `GET /rest/v1/examination_sessions` (monitoring) | `AdminExaminations.jsx:122-126` | `select=*&order=started_at.desc&limit=250` | admin-only SELECT + restrictive guard (`20261110192412...sql:94-109`) | Array; `id, user_id, examination_id, started_at, status, deadline_at, interruption_count, risk_flags, score`. |
| `POST /rest/v1/rpc/admin_save_examination` | Not called by current UI; **SQL-defined** | `{ p_exam: { id?, competition_id, course_id, exam_type, week_number?, title, question_count, seconds_per_question, opens_at, closes_at, reconnect_grace_seconds, allow_previous_navigation } }` | `auth.uid()` + `has_role(auth.uid(),'admin')` (two-arg form, **undefined** in repo); draft-only edits (`20261111182550...sql:5-237`) | Scalar `uuid` (saved exam ID). |
| `POST /rest/v1/rpc/admin_set_exam_status` | Not called by current UI; **SQL-defined** | `{ p_exam_id: uuid, p_status: 'scheduled' \| 'open' \| 'closed' \| 'cancelled' }` | Same two-arg admin check; validated transitions (`20261111182550...sql:239-292`) | `void`. |

---

## 10. Results, leaderboard & rewards

| Endpoint | SDK call (source) | Request / query | Auth | Response |
|---|---|---|---|---|
| `POST /rest/v1/rpc/get_competition_leaderboard` | `StudentResultsPage.jsx:51`; `AdminResults.jsx:53` | `{ p_competition_id: uuid }` | `authenticated`; **MISSING** SQL definition | **INFERRED** array with `rank, student_name, is_winner, final_score, reward_amount_etb`. |
| `GET /rest/v1/competition_results` (student) | `StudentResultsPage.jsx:32` | `select=*&user_id=eq.<uid>&order=finalized_at.desc` | `authenticated`; no student policy in checked-in SQL | Array; `id, competition_id, rank_number, final_score, is_winner, reward_amount_etb, finalized_at`. |
| `GET /rest/v1/competition_results` (admin) | `AdminResults.jsx:34` | `select=*&order=finalized_at.desc&limit=1000` | admin expected; no checked-in policy | Array. |
| `POST /rest/v1/rpc/finalize_competition_results` | `AdminResults.jsx:63` | `{ p_competition_id: uuid }` | admin expected; **MISSING** SQL definition | Scalar displayed as result-snapshot ID. |
| `POST /rest/v1/rpc/get_bravo_wallet` | see §4 | `{}` | `authenticated` | Wallet JSON (§4). |

---

## 11. Notifications

| Endpoint | SDK call (source) | Request / query | Auth | Response |
|---|---|---|---|---|
| `GET /rest/v1/notifications` | `NotificationsPage.jsx:20` | `select=*&user_id=eq.<uid>&order=created_at.desc&limit=100` | `authenticated`; RLS enabled but **no policy in checked-in SQL** (`PHASES_3_6_SETUP.sql:420`) | Array; `id, title, body, category, related_id, read_at, created_at`. |
| `PATCH /rest/v1/notifications` (one) | `NotificationsPage.jsx:30` | `{ read_at: ISO timestamp }`, `id=eq.<id>` | `authenticated`; policy/grant missing in checked-in SQL | Array (ignored); local row updated. |
| `PATCH /rest/v1/notifications` (all unread) | `NotificationsPage.jsx:38` | `{ read_at: ISO timestamp }`, `user_id=eq.<uid>` + `read_at=is.null` | same | Array (ignored); page reloads. |
| `POST /rest/v1/rpc/admin_send_notification` | `AdminNotifications.jsx:27-29` | `{ p_user_id: uuid \| null, p_title: string, p_body: string, p_category: string }` | `authenticated`; admin expected; **MISSING** SQL definition | Scalar recipient count (UI interpolates `data` as a number). |

No notification RPC/trigger exists in checked-in SQL; delivery depends on live database code.

---

## 12. Admin operations

| Endpoint | SDK call (source) | Request / query | Auth | Response |
|---|---|---|---|---|
| `POST /rest/v1/rpc/admin_dashboard_metrics` | `AdminOverview.jsx:24` | `{}` | `authenticated`; **SQL-verified** `auth.uid()` + one-arg `has_role('admin')`, `SECURITY INVOKER` (`20261109120000...sql:151-261`) | **SQL-verified jsonb** `{ total_students, active_students, weekly_participants, grand_participants, pending_payments, verified_payments, gross_verified_revenue_etb, reward_liabilities_etb, pending_payouts, recent_activity: [{ id, action, entity_type, actor_name, created_at }] (≤5) }` (`:248-259`). |
| `POST /rest/v1/rpc/admin_financial_report` | `AdminReports.jsx:26` | `{ p_from: ISO timestamp \| null, p_to: ISO timestamp \| null }` | `authenticated`; admin expected; **MISSING** SQL definition | **INFERRED** `{ verified_entry_revenue_etb, paid_payouts_etb, paid_refunds_etb, outstanding_payouts_etb, pending_refunds_etb, by_competition: [{ competition_id, title, competition_type, verified_entries_etb, reward_pool_etb, platform_allocation_etb, paid_out_etb, refunds_etb }] }`. |
| `GET /rest/v1/system_settings` (admin) | `AdminSettings.jsx:21` | `select=key,value&key=in.(telebirr_instructions,cbe_birr_instructions,support_email,support_phone,terms_url,privacy_url,minimum_weekly_participants)` | `authenticated`; admin UI; no checked-in policy | Array of `{ key, value }`. |
| `POST /rest/v1/rpc/admin_update_system_settings` | `AdminSettings.jsx:31` | `{ p_settings: { [key]: value } }` with the seven keys above | `authenticated`; admin expected; **MISSING** SQL definition | Result ignored. |
| `GET /rest/v1/audit_logs` | `AdminAudit.jsx:16-18` | `select=*&order=created_at.desc&limit=500`, optional `entity_type=eq.<filter>` | `authenticated`; admin-only SELECT (`20261109120000...sql:145-149`) | Array; `id, created_at, actor_id, action, entity_type, entity_id, details`. |
| `GET /rest/v1/weekly_operations` | `AdminWeeklyOperations.jsx:31` | `select=*&order=created_at.desc` | `authenticated`; no checked-in policy | Array; `id, competition_id, status`. |
| `GET /rest/v1/weekly_operation_steps` | `AdminWeeklyOperations.jsx:38` | `select=*&operation_id=eq.<id>&order=step_order` | `authenticated`; no checked-in policy | Array; `step_key, step_order, status, notes, linked_competition_id`. |
| `POST /rest/v1/rpc/admin_open_weekly_operation` | `AdminWeeklyOperations.jsx:48` | `{ p_competition_id: uuid }` | admin expected; **MISSING** SQL definition | Scalar operation ID (selected by UI). |
| `POST /rest/v1/rpc/admin_complete_weekly_operation_step` | `AdminWeeklyOperations.jsx:55-60` | `{ p_operation_id: uuid, p_step_key: 'settlement' \| 'payouts' \| 'archive' \| 'registration' \| 'bravo_cycle', p_notes: string \| null, p_linked_competition_id: uuid \| null }` | admin expected; **MISSING** SQL definition | Result ignored. |
| `GET /rest/v1/universities`, `POST/PATCH/DELETE /rest/v1/universities`, `HEAD /rest/v1/courses` | `AdminUniversities.jsx`; `AdminAcademics.jsx`; `AdminCompetitions.jsx` | `{ name, code }`, `{ active }`, `university_id=eq.<id>` with `count: 'exact', head: true`; delete blocked when courses exist | `authenticated`; `universities` table seeded and managed by `20261130130000...sql` | Arrays / `count`. |

---

## 13. Legacy / unreferenced table access (still exposed if the components are mounted)

`src/components/CompetitionWorkspace.jsx`, `css-parts/part-*.txt`, and `supabase/bravo_database_schema.sql` were removed as dead code. `src/pages/admin/AdminUniversities.jsx` is active and manages the seeded `universities` table. `BACKEND_API_DOCUMENTATION.md` also documents older exam RPC names (`get_student_exam_feed`, `start_examination`, `get_examination_session`, `submit_examination_answer`, `submit_examination`, `record_examination_signal`, `admin_save_examination`, `admin_set_exam_status`); those signatures are verified in SQL and listed in §8–§9. The doc's claim that no profile write exists is stale — `DashboardPage.jsx` performs a direct `PATCH`.

---

## 14. Client-side routes (not API endpoints)

React Router with `BrowserRouter` at `src/main.jsx:10`; routes at `src/App.jsx:38-55`:

`/`, `/login`, `/register`, `/forgot-password`, `/reset-password`, `/welcome`, `/dashboard`, `/study-room`, `/materials`, `/bravos`, `/competitions`, `/exams`, `/leaderboard`, `/rewards`, `/notifications`, `/admin`, `/admin/:section`, `*`.

`AdminPage.jsx:23-39` maps `:section` to `overview`, `students`, `competitions`, `payments`, `refunds`, `academics`, `examinations`, `monitoring`, `results`, `payouts`, `reports`, `weekly-operations`, `notifications`, `settings`, `audit`. `vercel.json:7-12` rewrites `/(.*)` → `/index.html`; there is no API proxy. `vite.config.js` has no `server.proxy`. These paths are SPA navigation only; the service worker's `navigateFallbackDenylist` regex mentioning `functions|rest|storage|realtime` (`vite.config.js:52`) merely avoids caching API-looking URLs.

---

## 15. Endpoint surfaces that do not exist

Verified absent across all tracked source, SQL, and config:

- **No custom REST server / serverless API** — no `api/`, `pages/api/`, `server/`, `functions/`, `workers/` directories; no `app.get`, `router.post`, `@app.route`, `Deno.serve`, `createServer`, or `handler(req,res)` definitions.
- **No Supabase Edge Functions** — `supabase/` contains only SQL, docs, `config.toml`, `.temp`; no `functions.invoke` or `/functions/v1/`.
- **No GraphQL / tRPC / gRPC / JSON-RPC** — zero matches for `graphql`, `gql`, `apollo`, `urql`, `trpc`, `grpc`, `jsonrpc` in source or dependencies.
- **No raw HTTP integrations** — zero `fetch(`, `axios`, `XMLHttpRequest`, `WebSocket`, `EventSource`, `sendBeacon`, or Realtime `channel()` calls in `src/`. The CBE receipt URL at `CompetitionPage.jsx:979` is placeholder text, not a request.
- **No payment-provider or webhook API calls** — Telebirr/CBE are manual instructions loaded from `system_settings`.
- **No exposed views, `COMMENT ON` API docs, sequence grants, or `[api]` schema config** — `supabase/config.toml:1` contains only `project_id`. Docs require enabling the `public` schema in hosted Data API settings (`supabase/README.md:23`, `SUPABASE_SQL_EDITOR.md:26`).
- **No secrets** — only `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` exist in `.env.local` / `.env.example`; no service-role or provider credentials.

---

## 16. Contract gaps to resolve before relying on this list

1. **Frontend/SQL drift:** `get_competition_feed`, `finalize_competition_results`, `admin_review_competition_payment`, `admin_update_refund`, `admin_update_payout`, `admin_financial_report`, `admin_send_notification`, `admin_update_system_settings`, `admin_open_weekly_operation`, `admin_complete_weekly_operation_step` and all six academic-exam RPCs have **no checked-in SQL definition**. Competition registration, refund, payment submission, competition save/status changes now use direct REST writes; `get_competition_leaderboard` is defined in `20261130130000...sql`.
2. **Inverse drift:** the six competition-exam RPCs and two admin exam RPCs are SQL-defined and granted but **not called by the current UI**.
3. **Missing database objects referenced by SQL/frontend:** `exam_library`, `exam_library_questions`, `academic_exam_schedules`, `competition_rounds` remain absent from checked-in migrations. `public.has_role(uuid, text)`, `profiles.account_status`, `universities`, `courses.university_id`, `competitions.university_id`, and payment receipt columns are added by `20261130130000...sql`.
4. **Conflicting schemas:** `SETUP.sql` (Phase 1–2) and `PHASES_3_6_SETUP.sql` (Phase 3–6, destructive `drop ... cascade` at `:9-15`) define incompatible `competitions` / `competition_registrations` shapes; `supabase/SUPABASE_SQL_EDITOR.md:14` warns not to run the latter to fix schema-cache errors.
5. **RLS gaps:** checked-in SQL enables RLS without policies for payments (student read), notifications, refunds, results, payouts (student read), academic content, weekly operations, and most Phase 3–6 tables. Those endpoints work in the UI only if additional deployed policies exist.
6. **Schema cache:** `notify pgrst, 'reload schema';` is present after `SETUP.sql:448`, `20261109120000...sql:267`, `20261111182550...sql:299`, and `20261130130000...sql`, but absent after the exam-backend and storage migrations.

Live-project introspection was out of scope; treat the deployed Data API schema, function signatures, RLS policies, and bucket policies as the source of truth.
