# Supabase setup

1. Create a Supabase project and copy its project URL and publishable key to `.env.local` using `.env.example`.
2. Choose one database setup path. In the Supabase SQL Editor, run [`SETUP.sql`](SETUP.sql) for a fresh project or an existing BRAVO database missing the current profile fields. It includes the Phase 2 Study Room and Bravo Wallet schema. For a project already managed by this repository's migration history, link the project and apply pending migrations with `npx supabase@3.0.0 db push --remote`.
3. In **Authentication → URL Configuration**, set the Site URL to your production Vercel domain and add the production URL, `http://localhost:5173/welcome`, and `http://localhost:5173/reset-password` to the allowed Redirect URLs. Include equivalent redirect URLs for your deployed preview environments.
4. Email and password sign-in works with Supabase Email Auth. Keep email confirmation enabled for production. Phone and password sign-in requires the Phone provider and a configured SMS provider in Supabase Auth; SMS costs and delivery depend on that provider.
5. Register normally. All students provide a 13-digit CBE account number. Grade 12 students also provide a school name; freshmen are not asked for a school or university. The database trigger validates the profile and creates the student role; the browser cannot assign roles.

There is no shared or default admin login in a fresh project. Create an account with your own email or verified phone and password, then promote it to admin in the Supabase SQL Editor as a project owner. The app gives admin status to the account with the `admin` role; it does not create or reveal passwords.

```sql
insert into public.user_roles (user_id, role)
select id, 'admin'::public.app_role
from auth.users
where email = 'trusted-admin@example.com'
on conflict do nothing;
```

Never put a service-role key in a `VITE_` variable or browser code. Public role selection is not provided; the auth trigger assigns `student` regardless of submitted user metadata. Student IDs are optional and are visible only to the account owner and authorized administrators.

CLI v3 database commands target the local stack by default. Use `--remote` when you intend to reach the hosted project, and review its confirmation before applying migrations.

`SETUP.sql` is an idempotent SQL Editor setup for the BRAVO schema. It preserves rows, creates missing app tables, adds the student profile fields, repairs missing profile and student-role rows for existing Auth users, refreshes policies and triggers, disables unpaid student registration writes, and creates the Phase 2 study and Bravo tables. Study documents are stored in browser IndexedDB, not Supabase Storage. The session sync and wallet RPCs require the `public` schema to be available in the project's Data API settings as well as the grants in SQL. Running setup in the SQL Editor does not populate Supabase CLI migration history. Do not run `db push` against a database with an empty or mismatched migration history until that history has been reconciled; otherwise the CLI may try to recreate existing tables.

## Architecture readiness migration (December 2026)

The academic tracks, one-time onboarding, offline examination imports, shared
student materials, and online-only competition rule are defined in
[`migrations/20261203120000_learning_tracks_imports_and_shared_materials.sql`](migrations/20261203120000_learning_tracks_imports_and_shared_materials.sql).
Apply it after `SETUP.sql` (fresh project) or with `db push` (migration-managed
project). It is additive and idempotent. See
[`../docs/ARCHITECTURE_READINESS.md`](../docs/ARCHITECTURE_READINESS.md) for the
model, security notes, and the remaining UI wiring.

## Rebuild migration chain (December 2026)

The Phase 2 rebuild SQL is a second additive chain, applied in order after the
readiness migration:

| Order | File | Adds |
|---|---|---|
| 1 | `20261204090000_reference_profiles_and_level_requests.sql` | subjects, profile preferences, level-change requests, `has_role(uuid,text)`, level helpers |
| 2 | `20261204090100_materials_reading_and_versions.sql` | material types/status/versioning, bookmarks, reading progress, open-level storage reads |
| 3 | `20261204090200_examinations_free_attempts_and_question_types.sql` | free exams, attempts, question types, question links, competition rounds |
| 4 | `20261204090300_competitions_programs_publication.sql` | program types, configurable fees, results review/publication, corrections |
| 5 | `20261204090400_notifications_audit_and_sync.sql` | targeted notifications, campaigns, audit fields, content manifest |
| 6 | `20261204090500_core_rpcs.sql` | all core RPCs (level requests, materials, free exams, competitions, notifications, manifest) |
| 7 | `20261204090600_seed_configurable_settings.sql` | default fees and settings (never overwrites) |

Before applying, run [`../docs/sql/00_live_schema_audit.sql`](../docs/sql/00_live_schema_audit.sql)
and keep the output. After applying, run
[`../docs/sql/10_post_migration_verification.sql`](../docs/sql/10_post_migration_verification.sql).
The plan, assumptions, and rollback notes are in
[`../docs/SQL_IMPLEMENTATION_PLAN.md`](../docs/SQL_IMPLEMENTATION_PLAN.md).

`npm run test:sql` replays the chain in an in-process Postgres and runs the
functional tests first; see [`tests/README.md`](tests/README.md).

