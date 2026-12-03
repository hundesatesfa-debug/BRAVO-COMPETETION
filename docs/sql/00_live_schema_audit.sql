-- BR@VO live schema audit (READ-ONLY)
-- Run in the Supabase SQL Editor and export each result set.
-- This script changes nothing. It is the source of truth before any migration.
-- Tested against PostgreSQL 15+ (Supabase).

-- 1) Public tables, RLS, and approximate row counts
select
  c.relname as table_name,
  c.relrowsecurity as rls_enabled,
  c.relforcerowsecurity as rls_forced,
  coalesce(s.n_live_tup, 0) as approx_rows,
  pg_size_pretty(pg_total_relation_size(c.oid)) as total_size
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
left join pg_stat_user_tables s on s.relid = c.oid
where n.nspname = 'public' and c.relkind = 'r'
order by c.relname;

-- 2) Columns
select
  table_name, ordinal_position, column_name, data_type,
  is_nullable, column_default
from information_schema.columns
where table_schema = 'public'
order by table_name, ordinal_position;

-- 3) Constraints
select
  conrelid::regclass as table_name,
  conname,
  contype,
  pg_get_constraintdef(oid) as definition
from pg_constraint
where connamespace = 'public'::regnamespace
order by conrelid::regclass::text, conname;

-- 4) Indexes
select
  tablename, indexname, indexdef
from pg_indexes
where schemaname = 'public'
order by tablename, indexname;

-- 5) RLS policies
select
  schemaname, tablename, policyname, permissive, roles, cmd,
  qual, with_check
from pg_policies
where schemaname = 'public'
order by tablename, policyname;

-- 6) Functions (public schema)
select
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as arguments,
  pg_get_function_result(p.oid) as returns,
  p.prosecdef as security_definer,
  p.provolatile as volatility,
  p.proacl as grants
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
order by p.proname, arguments;

-- 7) Function bodies (export separately; can be large)
-- select p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
-- from pg_proc p join pg_namespace n on n.oid = p.pronamespace
-- where n.nspname = 'public'
-- order by p.proname;

-- 8) Table grants
select table_name, grantee, privilege_type
from information_schema.role_table_grants
where table_schema = 'public'
  and grantee in ('anon', 'authenticated', 'service_role')
order by table_name, grantee, privilege_type;

-- 9) Storage buckets
select id, name, public, file_size_limit, allowed_mime_types, created_at
from storage.buckets
order by id;

-- 10) Storage policies
select policyname, cmd, roles, qual, with_check
from pg_policies
where schemaname = 'storage' and tablename = 'objects'
order by policyname;

-- 11) Drift check: objects referenced by the frontend but missing from repo SQL
select expected.name, expected.kind,
  case
    when expected.kind = 'table' then to_regclass('public.' || expected.name) is not null
    else exists (
      select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = expected.name
    )
  end as exists_in_live_db
from (values
  ('exam_library', 'table'),
  ('exam_library_questions', 'table'),
  ('academic_exam_schedules', 'table'),
  ('competition_rounds', 'table'),
  ('get_competition_feed', 'function'),
  ('get_student_academic_exam_feed', 'function'),
  ('start_academic_exam', 'function'),
  ('get_academic_exam_session', 'function'),
  ('save_academic_exam_answer', 'function'),
  ('submit_academic_exam', 'function'),
  ('admin_save_exam_library', 'function'),
  ('finalize_competition_results', 'function'),
  ('admin_review_competition_payment', 'function'),
  ('admin_update_refund', 'function'),
  ('admin_update_payout', 'function'),
  ('admin_send_notification', 'function'),
  ('admin_update_system_settings', 'function'),
  ('admin_financial_report', 'function'),
  ('admin_open_weekly_operation', 'function'),
  ('admin_complete_weekly_operation_step', 'function')
) as expected(name, kind)
order by expected.kind, expected.name;

-- 12) Key-table column presence (for the rebuild migrations)
select expected.table_name, expected.column_name,
  exists (
    select 1 from information_schema.columns c
    where c.table_schema = 'public'
      and c.table_name = expected.table_name
      and c.column_name = expected.column_name
  ) as exists_in_live_db
from (values
  ('profiles', 'academic_track'),
  ('profiles', 'onboarding_completed'),
  ('profiles', 'account_status'),
  ('competitions', 'program_type'),
  ('competitions', 'results_status'),
  ('competitions', 'results_published_at'),
  ('examinations', 'access_type'),
  ('examinations', 'competition_id'),
  ('examination_sessions', 'registration_id'),
  ('examination_sessions', 'attempt_number'),
  ('question_bank', 'question_type'),
  ('academic_materials', 'status'),
  ('academic_materials', 'material_type'),
  ('academic_materials', 'subject_id'),
  ('notifications', 'academic_level'),
  ('audit_logs', 'request_id')
) as expected(table_name, column_name)
order by expected.table_name, expected.column_name;

-- 13) Orphaned / suspicious data (read-only checks)
-- Uses notices and guards on table/column existence because this runs against
-- the pre-migration database, where some columns do not exist yet.
do $$
declare
  n bigint;
begin
  if to_regclass('public.competitions') is not null then
    execute 'select count(*) from public.competitions where academic_level is null' into n;
    raise notice 'competitions without level: %', n;
  end if;

  if to_regclass('public.profiles') is not null
     and exists (
       select 1 from information_schema.columns
       where table_schema = 'public' and table_name = 'profiles'
         and column_name = 'academic_level'
     ) then
    execute 'select count(*) from public.profiles where academic_level is null' into n;
    raise notice 'profiles without level: %', n;
  else
    raise notice 'profiles.academic_level missing (drift)';
  end if;

  if to_regclass('public.examinations') is not null
     and exists (
       select 1 from information_schema.columns
       where table_schema = 'public' and table_name = 'examinations'
         and column_name = 'access_type'
     ) then
    execute $q$
      select count(*) from public.examinations
      where competition_id is null and coalesce(access_type, 'competition') <> 'free'
    $q$ into n;
    raise notice 'examinations without competition and not free: %', n;
  end if;

  if to_regclass('public.competition_results') is not null
     and to_regclass('public.competition_result_snapshots') is not null then
    execute $q$
      select count(*)
      from public.competition_results r
      left join public.competition_result_snapshots s on s.id = r.snapshot_id
      where s.id is null
    $q$ into n;
    raise notice 'results without snapshot: %', n;
  end if;
end
$$;

-- 14) Duplicate registration / payment references
do $$
declare
  n bigint;
begin
  if to_regclass('public.competition_registrations') is not null then
    execute $q$
      select count(*) from (
        select competition_id, user_id
        from public.competition_registrations
        group by competition_id, user_id
        having count(*) > 1
      ) as duplicates
    $q$ into n;
    raise notice 'duplicate registrations: %', n;
  end if;

  if to_regclass('public.payments') is not null
     and exists (
       select 1 from information_schema.columns
       where table_schema = 'public' and table_name = 'payments'
         and column_name = 'transaction_reference'
     ) then
    execute $q$
      select count(*) from (
        select transaction_reference
        from public.payments
        group by transaction_reference
        having count(*) > 1
      ) as duplicates
    $q$ into n;
    raise notice 'duplicate payment references: %', n;
  end if;
end
$$;

-- 15) Foreign keys without a supporting index (performance check)
select
  conrelid::regclass as table_name,
  conname,
  pg_get_constraintdef(oid) as definition
from pg_constraint
where connamespace = 'public'::regnamespace
  and contype = 'f'
  and not exists (
    select 1 from pg_index i
    where i.indrelid = conrelid
      and i.indisvalid
      and (i.indkey::int2[])[0:array_length(conkey, 1) - 1] = conkey
  )
order by conrelid::regclass::text, conname;

-- 16) Definitions of functions that exist only in the live database.
-- Export this result and check the definitions into the repo before applying
-- the rebuild migrations, so the replacements can be reviewed.
select
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as arguments,
  pg_get_functiondef(p.oid) as definition
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'get_competition_feed',
    'get_student_academic_exam_feed',
    'start_academic_exam',
    'get_academic_exam_session',
    'save_academic_exam_answer',
    'submit_academic_exam',
    'admin_save_exam_library',
    'finalize_competition_results',
    'admin_review_competition_payment',
    'admin_update_refund',
    'admin_update_payout',
    'admin_send_notification',
    'admin_update_system_settings',
    'admin_financial_report',
    'admin_open_weekly_operation',
    'admin_complete_weekly_operation_step',
    'get_competition_leaderboard'
  )
order by p.proname;

-- 17) Columns of the live-only examination tables. The rebuild references
-- these by name, so their shape must be known before the migrations run.
select
  table_name, ordinal_position, column_name, data_type,
  is_nullable, column_default
from information_schema.columns
where table_schema = 'public'
  and table_name in (
    'exam_library',
    'exam_library_questions',
    'academic_exam_schedules'
  )
order by table_name, ordinal_position;
