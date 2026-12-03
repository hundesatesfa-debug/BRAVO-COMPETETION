# BR@VO Architecture Readiness

**Scope:** the web app in this repository (`BRAA`) and its Supabase schema.
**Goal:** make the codebase structurally ready for the mobile feature set —
one-time track/grade onboarding, grade filtering, offline PDF-to-Exam imports,
and online-only competitions with an admin upload tab.

---

## 1. Readiness matrix

| Capability | Before | Blocker | Now |
|---|---|---|---|
| One-time track + grade onboarding | `/welcome` selected a level in local state only | No persisted flag, no track concept | `profiles.academic_track`, `profiles.onboarding_completed`, `src/lib/onboarding.js`, route guard |
| High School / University tracks | Flat `academic_levels` | No grouping | `academic_tracks` + `academic_levels.track_id`, `ACADEMIC_TRACKS` |
| Grade filtering (All / Own / Others / All Grades) | None | No shared material model | `student_materials` + `src/lib/materials.js` |
| Offline PDF-to-Exam converter | No import flow | Exams were competition-bound and admin-owned | `offline_examinations`, `offline_exam_questions`, `src/lib/importers/*` |
| Online-only competitions | No delivery flag | Nothing enforced the rule | `competitions.delivery_mode` constrained to `online` |
| Competition (Online) admin import | No upload path | Only an academic-materials bucket existed | `competition-uploads` bucket + `competition_imports` + `src/lib/competitionUploads.js` |
| Cross-device offline exam sync | N/A | No tables | `offline_examinations` / questions / attempts, owner RLS |

---

## 2. Target data model

```
academic_tracks (high_school | university)
  └─ academic_levels.track_id (grade_9 … grade_12 | freshman)
       ├─ profiles.academic_track / onboarding_completed
       ├─ student_materials.academic_level
       └─ offline_examinations.academic_level

competitions
  ├─ delivery_mode = 'online'  (CHECK: only online)
  └─ competition_imports (admin uploads, storage: competition-uploads)

offline_examinations (owner_id)
  ├─ offline_exam_questions (position, prompt, choices, answer)
  ├─ offline_exam_attempts (answers, score, timing)
  └─ exam_imports (provenance + parser warnings)

student_materials (owner_id, visibility: private | shared)
  └─ storage bucket: student-materials/<auth.uid()>/...
```

**Why a separate offline-exam model instead of reusing `examinations`?**
The competitive `examinations` / `question_bank` tables are deliberately locked
down: `question_bank` is admin-only and `examination_sessions` requires a paid
competition registration. Imported practice exams are student-owned, graded
locally, and must work offline. Reusing the competitive tables would either
weaken the answer-key RLS or force fake competitions/registrations. The
separate model keeps both paths clean.

---

## 3. What was added

### Database — `supabase/migrations/20261203120000_learning_tracks_imports_and_shared_materials.sql`

- `academic_tracks` reference table and `academic_levels.track_id`.
- `profiles.academic_track` + `profiles.onboarding_completed` (existing accounts
  are backfilled as complete; new accounts start at `false`).
- Trigger `profiles_set_academic_track` keeps the track derived from the level.
- `competitions.delivery_mode` with `CHECK (delivery_mode = 'online')` and
  `allows_offline_attempts = false`.
- `offline_examinations`, `offline_exam_questions`, `offline_exam_attempts`,
  `exam_imports` with owner-scoped RLS.
- `student_materials` with `private` / `shared` visibility and owner RLS.
- `competition_imports` for the admin online-import tab.
- Storage buckets `student-materials` and `competition-uploads` with
  folder-scoped policies.
- Grants for every new table.

The migration is additive and idempotent. It does not drop data.

### Frontend domain modules

| File | Responsibility |
|---|---|
| `src/lib/academic.js` | Tracks, level aliases, `trackForLevel`, `levelsForTrack`, `defaultLevelForTrack` |
| `src/lib/onboarding.js` | `needsOnboarding`, `completeOnboarding`, offline marker, column-missing fallback |
| `src/lib/materials.js` | Normalised material shape and the `All / Own / Others` + grade filters |
| `src/lib/importers/index.js` | Format detection and `parseQuestionSheet(file)` |
| `src/lib/importers/pdf.js` | Browser-side PDF text extraction (lazy `pdfjs-dist`) |
| `src/lib/importers/csv.js` / `txt.js` / `json.js` | Format parsers |
| `src/lib/importers/normalize.js` | One question contract, answer resolution, warnings |
| `src/lib/offlineExams.js` | Save/load/delete imported exams and attempts, offline-first |
| `src/lib/competitionUploads.js` | Validate/upload/list/delete online competition sources |

### Wiring

- `src/App.jsx`: `ProtectedRoute` redirects to `/welcome` only when
  `needsOnboarding(account)` is explicitly true. A missing column (older
  deployment) never traps existing users.
- `src/pages/WelcomePage.jsx`: track → grade selection, university field,
  persistence, and navigation.
- `src/context/AuthContext.jsx`: carries `academic_track` and
  `onboarding_completed` through online and offline profile caches.

---

## 4. Data flow

### One-time onboarding
```
register / offline login
   → profiles.onboarding_completed = false
   → ProtectedRoute → /welcome
   → choose track (high_school | university) → choose grade
   → completeOnboarding()
       ├─ localStorage marker (works offline)
       ├─ profiles.academic_level + academic_level_id + academic_track
       └─ profiles.onboarding_completed = true
   → refreshAccount() → /dashboard
```

### Offline PDF-to-Exam
```
file input (.pdf .txt .csv .json)
   → parseQuestionSheet(file)          (browser only)
   → { prompt, choices, correctChoiceId, explanation, difficulty }[]
   → saveOfflineExamination()
       ├─ localStorage mirror (offline-first)
       └─ offline_examinations + offline_exam_questions (when online)
   → local timer + local grading
   → saveOfflineAttempt() (optional sync)
```

### Online competition import
```
admin picks competition + any file
   → validateCompetitionUpload()
   → storage.from('competition-uploads').upload(...)
   → competition_imports row
   → arena can list sources; competitions remain delivery_mode = 'online'
```

---

## 5. Security model

- **Competitive answer keys stay admin-only.** `question_bank` policies are not
  touched. Student imports live in `offline_exam_questions`, readable only by
  the owner.
- **Onboarding cannot be forged into a role.** It writes only profile fields;
  `user_roles` remains admin-controlled.
- **Materials** are owner-writable. Shared rows are readable by authenticated
  users; private rows only by the owner. Files are private-bucket objects under
  `student-materials/<auth.uid()>/`.
- **Competition uploads** are admin-write. Students can read published sources.
- **Offline attempts** are owner-scoped; admins can read exams for support.

---

## 6. Rollout checklist

1. Back up the Supabase project (Dashboard → Database → Backups).
2. Apply the migration:
   ```bash
   npx supabase@3.0.0 db push --remote
   ```
   or paste the file into the SQL Editor.
3. Verify:
   ```sql
   select id, track_id from public.academic_levels order by sort_order;
   select column_name from information_schema.columns
   where table_schema = 'public' and table_name = 'profiles'
     and column_name in ('academic_track', 'onboarding_completed');
   select conname from pg_constraint
   where conrelid = 'public.competitions'::regclass
     and conname = 'competitions_delivery_mode_check';
   ```
4. Confirm new sign-ups land on `/welcome`, and existing accounts go straight
   to `/dashboard`.
5. Wire the remaining UI (see below).

---

## 7. Remaining UI work (foundations are ready)

These are presentation tasks; no schema or contract changes are required.

1. **Home track pill** — show `account.profile.academic_track` and link to
   `/welcome` for changes.
2. **Workspace filters** — call `filterMaterials` with
   `MATERIAL_SCOPES` + `gradeFilterOptions(levels)`.
3. **PDF & Exam Importer page** — call `parseQuestionSheet`, preview
   `questions`/`warnings`, then `saveOfflineExamination`.
4. **Offline exam runner** — local timer + local grading; call
   `saveOfflineAttempt` when online.
5. **Admin Competition (Online) tab** — call `uploadCompetitionSource` and
   `listCompetitionImports`; render a clear "online only" notice.
6. **Shared materials upload** — reuse `student-materials` bucket and insert a
   `student_materials` row with `visibility = 'shared'`.

---

## 8. Open architectural risk

The repository still contains **two competing competition schemas**:
`SETUP.sql` (statuses `draft/published/closed`) and `PHASES_3_6_SETUP.sql`
(statuses `draft/registration_open/...`, drops and recreates tables). The
frontend and this migration are written to tolerate both, but the deployed
shape should be reconciled before the next large feature. Recommended: adopt
the migration history as the single source of truth and retire the
drop-and-recreate setup script.
