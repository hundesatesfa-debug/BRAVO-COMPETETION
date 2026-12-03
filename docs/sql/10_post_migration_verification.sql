-- BR@VO post-migration verification (READ-ONLY)
-- Run after applying 20261204090000 … 20261204090600.
-- Every check below either selects a result or raises an exception; nothing is
-- inserted, updated or deleted.

-- 1) Required tables
with expected(name) as (
  values
    ('subjects'),
    ('academic_level_change_requests'),
    ('material_versions'),
    ('material_bookmarks'),
    ('material_reading_progress'),
    ('examination_question_links'),
    ('competition_rounds'),
    ('competition_result_corrections'),
    ('notification_campaigns')
)
select expected.name, to_regclass('public.' || expected.name) is not null as exists
from expected
order by expected.name;

-- 2) Required columns
with expected(tbl, col) as (
  values
    ('profiles', 'preferred_theme'),
    ('profiles', 'preferred_language'),
    ('profiles', 'last_active_at'),
    ('courses', 'subject_id'),
    ('academic_materials', 'subject_id'),
    ('academic_materials', 'topic_id'),
    ('academic_materials', 'material_type'),
    ('academic_materials', 'status'),
    ('academic_materials', 'version'),
    ('academic_materials', 'checksum'),
    ('examinations', 'access_type'),
    ('examinations', 'attempt_limit'),
    ('examinations', 'published_at'),
    ('examinations', 'version'),
    ('question_bank', 'question_type'),
    ('question_bank', 'correct_choice_ids'),
    ('examination_sessions', 'attempt_number'),
    ('examination_sessions', 'access_type'),
    ('examination_sessions', 'client_token'),
    ('examination_answers', 'answer_payload'),
    ('competitions', 'program_type'),
    ('competitions', 'results_status'),
    ('competitions', 'results_published_at'),
    ('notifications', 'academic_level'),
    ('notifications', 'campaign_id'),
    ('audit_logs', 'request_id')
)
select expected.tbl, expected.col,
  exists (
    select 1 from information_schema.columns c
    where c.table_schema = 'public'
      and c.table_name = expected.tbl
      and c.column_name = expected.col
  ) as exists
from expected
order by expected.tbl, expected.col;

-- 3) Required functions
with expected(name) as (
  values
    ('has_role'),
    ('normalize_level'),
    ('is_admin'),
    ('current_level'),
    ('request_academic_level_change'),
    ('admin_review_academic_level_change'),
    ('get_material_feed'),
    ('upsert_reading_progress'),
    ('toggle_material_bookmark'),
    ('get_free_exam_feed'),
    ('start_free_examination'),
    ('get_exam_attempt'),
    ('save_exam_answer'),
    ('submit_exam_attempt'),
    ('get_competition_feed'),
    ('get_competition_leaderboard'),
    ('finalize_competition_results'),
    ('publish_competition_results'),
    ('admin_correct_competition_result'),
    ('admin_send_notification'),
    ('mark_notification_read'),
    ('get_content_manifest'),
    ('get_student_academic_exam_feed'),
    ('start_academic_exam'),
    ('get_academic_exam_session'),
    ('save_academic_exam_answer'),
    ('submit_academic_exam')
)
select expected.name,
  exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = expected.name
  ) as exists
from expected
order by expected.name;

-- 4) RLS enabled on the new tables
select c.relname as table_name, c.relrowsecurity as rls_enabled
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname in (
    'subjects', 'academic_level_change_requests', 'material_versions',
    'material_bookmarks', 'material_reading_progress',
    'examination_question_links', 'competition_rounds',
    'competition_result_corrections', 'notification_campaigns'
  )
order by c.relname;

-- 5) Configurable defaults
select key, value
from public.system_settings
where key in (
  'competition_grand_premium_fee_etb',
  'competition_weekly_challenge_fee_etb',
  'competition_grand_premium_reward_share_pct',
  'competition_weekly_challenge_reward_share_pct',
  'platform_currency',
  'exams_default_seconds_per_question',
  'exams_default_attempt_limit',
  'exams_default_pass_mark',
  'materials_max_upload_mb'
)
order by key;

-- 6) Data integrity checks
select 'duplicate pending level requests' as check_name, count(*) as rows
from (
  select user_id from public.academic_level_change_requests
  where status = 'pending'
  group by user_id having count(*) > 1
) as duplicates
union all
select 'free exams without a level', count(*)
from public.examinations
where access_type = 'free' and academic_level is null
union all
select 'competitions without a level', count(*)
from public.competitions
where status not in ('draft', 'cancelled', 'archived') and academic_level is null
union all
select 'published results without a timestamp', count(*)
from public.competitions
where results_status = 'published' and results_published_at is null;

-- 7) The leaderboard function must contain the publication gate.
select
  p.proname,
  pg_get_functiondef(p.oid) like '%results_status%' as checks_results_status,
  pg_get_functiondef(p.oid) like '%published%' as checks_published
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname = 'get_competition_leaderboard';

-- 8) Functions that must be SECURITY DEFINER
select p.proname, p.prosecdef as security_definer
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'get_material_feed', 'start_free_examination', 'get_exam_attempt',
    'save_exam_answer', 'submit_exam_attempt', 'get_competition_feed',
    'get_competition_leaderboard', 'finalize_competition_results',
    'publish_competition_results', 'admin_send_notification',
    'request_academic_level_change', 'admin_review_academic_level_change'
  )
order by p.proname;

-- 9) Hard assertions (raise if a prerequisite is missing)
do $$
begin
  if to_regclass('public.academic_level_change_requests') is null then
    raise exception 'Missing table academic_level_change_requests';
  end if;
  if to_regclass('public.examination_question_links') is null then
    raise exception 'Missing table examination_question_links';
  end if;
  if not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'get_competition_leaderboard'
  ) then
    raise exception 'Missing function get_competition_leaderboard';
  end if;
  if not exists (
    select 1 from public.system_settings
    where key = 'competition_grand_premium_fee_etb'
  ) then
    raise exception 'Missing seeded setting competition_grand_premium_fee_etb';
  end if;
end
$$;
