-- BR@VO rebuild — migration 3 of 7
-- Examinations: free exams independent of competitions, attempt metadata,
-- question types, server deadlines, and competition rounds.
--
-- Additive and idempotent. Existing competition exams and sessions are kept.

begin;

-- ============================================================
-- 1) examinations: free exams and publication
-- ============================================================
alter table public.examinations
  alter column competition_id drop not null,
  alter column course_id drop not null;

alter table public.examinations
  add column if not exists access_type text not null default 'competition',
  add column if not exists description text,
  add column if not exists instructions text,
  add column if not exists subject_id uuid references public.subjects(id) on delete set null,
  add column if not exists academic_level text
    check (academic_level is null or public.normalize_level(academic_level) = academic_level),
  add column if not exists university_id uuid,
  add column if not exists attempt_limit smallint not null default 1,
  add column if not exists pass_mark numeric(5,2) not null default 50,
  add column if not exists shuffle_questions boolean not null default true,
  add column if not exists show_results_immediately boolean not null default true,
  add column if not exists published_at timestamptz,
  add column if not exists version integer not null default 1;

do $$
begin
  alter table public.examinations
    drop constraint if exists examinations_access_type_check;
  alter table public.examinations
    add constraint examinations_access_type_check
    check (access_type in ('free', 'competition')) not valid;

  alter table public.examinations
    drop constraint if exists examinations_attempt_limit_check;
  alter table public.examinations
    add constraint examinations_attempt_limit_check
    check (attempt_limit between 1 and 20) not valid;

  alter table public.examinations
    drop constraint if exists examinations_pass_mark_check;
  alter table public.examinations
    add constraint examinations_pass_mark_check
    check (pass_mark between 0 and 100) not valid;

  -- Free exams may use any duration; the old 30–45 s cap was competition-only.
  alter table public.examinations
    drop constraint if exists examinations_seconds_per_question_check;
  alter table public.examinations
    add constraint examinations_seconds_per_question_check
    check (seconds_per_question between 5 and 3600) not valid;

  -- Add the free/practice types to the legacy check.
  alter table public.examinations
    drop constraint if exists examinations_exam_type_check;
  alter table public.examinations
    add constraint examinations_exam_type_check
    check (exam_type in (
      'weekly_arena', 'grand_weekly', 'grand_final',
      'free', 'practice', 'weekly_challenge', 'grand_premium'
    )) not valid;
  -- Production has an extra legacy check (examinations_check1) that only
  -- allows the three competition types and requires week_number for
  -- grand_weekly. Replace it with the same rules plus the free/practice types.
  alter table public.examinations
    drop constraint if exists examinations_check1;
  alter table public.examinations
    drop constraint if exists examinations_legacy_week_check;
  alter table public.examinations
    add constraint examinations_legacy_week_check
    check (
      (exam_type = 'grand_weekly' and week_number between 1 and 8)
      or (exam_type in ('weekly_arena', 'grand_final') and week_number is null)
      or (exam_type in ('free', 'practice', 'weekly_challenge', 'grand_premium') and week_number is null)
    ) not valid;
end
$$;

-- Existing competition exams keep their access type; anything already
-- published (status beyond draft) gets a publication timestamp.
update public.examinations
set access_type = 'competition'
where competition_id is not null and access_type is null;

update public.examinations
set published_at = coalesce(published_at, created_at)
where status in ('scheduled', 'open', 'closed') and published_at is null;

create index if not exists examinations_free_feed_idx
  on public.examinations (access_type, status, opens_at, closes_at);
create index if not exists examinations_level_idx
  on public.examinations (academic_level, status);

-- ============================================================
-- 2) question_bank: true/false, multi-select, points
-- ============================================================
alter table public.question_bank
  alter column correct_choice_id drop not null;

alter table public.question_bank
  add column if not exists question_type text not null default 'mcq',
  add column if not exists subject_id uuid references public.subjects(id) on delete set null,
  add column if not exists level_id text
    check (level_id is null or public.normalize_level(level_id) = level_id),
  add column if not exists points numeric(6,2) not null default 1,
  add column if not exists correct_choice_ids text[],
  add column if not exists version integer not null default 1;

do $$
begin
  alter table public.question_bank
    drop constraint if exists question_bank_question_type_check;
  alter table public.question_bank
    add constraint question_bank_question_type_check
    check (question_type in ('mcq', 'true_false', 'multi_select')) not valid;

  alter table public.question_bank
    drop constraint if exists question_bank_points_check;
  alter table public.question_bank
    add constraint question_bank_points_check
    check (points > 0) not valid;

  alter table public.question_bank
    drop constraint if exists question_bank_choices_check;
  alter table public.question_bank
    add constraint question_bank_choices_check
    check (
      jsonb_typeof(choices) = 'array'
      and jsonb_array_length(choices) between 2 and 8
    ) not valid;
end
$$;

update public.question_bank
set correct_choice_ids = array[correct_choice_id]
where correct_choice_ids is null and correct_choice_id is not null;

update public.question_bank as question
set subject_id = course.subject_id,
    level_id = public.normalize_level(level.name)
from public.courses as course
left join public.academic_levels as level on level.id = course.academic_level
where course.id = question.course_id
  and (question.subject_id is null or question.level_id is null);

create index if not exists question_bank_type_idx
  on public.question_bank (question_type, active);

-- ============================================================
-- 3) examination_sessions: attempts and free exams
-- ============================================================
alter table public.examination_sessions
  alter column registration_id drop not null;

alter table public.examination_sessions
  add column if not exists attempt_number smallint not null default 1,
  add column if not exists access_type text not null default 'competition',
  add column if not exists last_heartbeat_at timestamptz,
  add column if not exists submitted_reason text,
  add column if not exists client_token text,
  add column if not exists device_id text,
  add column if not exists expired_at timestamptz;

do $$
begin
  alter table public.examination_sessions
    drop constraint if exists examination_sessions_attempt_number_check;
  alter table public.examination_sessions
    add constraint examination_sessions_attempt_number_check
    check (attempt_number between 1 and 20) not valid;

  alter table public.examination_sessions
    drop constraint if exists examination_sessions_access_type_check;
  alter table public.examination_sessions
    add constraint examination_sessions_access_type_check
    check (access_type in ('free', 'competition')) not valid;
end
$$;

create unique index if not exists examination_sessions_attempt_unique
  on public.examination_sessions (examination_id, user_id, attempt_number);

create unique index if not exists examination_sessions_client_token_unique
  on public.examination_sessions (client_token)
  where client_token is not null;

create index if not exists examination_sessions_user_status_idx
  on public.examination_sessions (user_id, status, started_at desc);

-- ============================================================
-- 4) examination_questions: question types and points
-- ============================================================
alter table public.examination_questions
  add column if not exists question_type text not null default 'mcq',
  add column if not exists points numeric(6,2) not null default 1,
  add column if not exists correct_choice_ids text[];

do $$
begin
  alter table public.examination_questions
    drop constraint if exists examination_questions_choices_snapshot_check;
  alter table public.examination_questions
    add constraint examination_questions_choices_snapshot_check
    check (
      jsonb_typeof(choices_snapshot) = 'array'
      and jsonb_array_length(choices_snapshot) between 2 and 8
    ) not valid;
end
$$;

update public.examination_questions
set correct_choice_ids = array[correct_choice_id]
where correct_choice_ids is null and correct_choice_id is not null;

-- ============================================================
-- 5) examination_answers: multi-select payloads and scoring
-- ============================================================
alter table public.examination_answers
  alter column selected_choice_id drop not null;

alter table public.examination_answers
  add column if not exists answer_payload jsonb,
  add column if not exists is_correct boolean,
  add column if not exists awarded_points numeric(6,2);

-- ============================================================
-- 6) Examination question pool
-- ============================================================
-- Explicit question selection for admin-authored exams. When an exam has no
-- links, start_free_examination falls back to course/subject/level matching.
create table if not exists public.examination_question_links (
  examination_id uuid not null references public.examinations(id) on delete cascade,
  question_id uuid not null references public.question_bank(id) on delete restrict,
  position smallint not null check (position > 0),
  points numeric(6,2) check (points is null or points > 0),
  created_at timestamptz not null default now(),
  primary key (examination_id, question_id),
  unique (examination_id, position)
);

create index if not exists examination_question_links_question_idx
  on public.examination_question_links (question_id);

alter table public.examination_question_links enable row level security;

drop policy if exists "Admins manage examination question links"
  on public.examination_question_links;
create policy "Admins manage examination question links"
on public.examination_question_links for all to authenticated
using (public.has_role((select auth.uid()), 'admin'))
with check (public.has_role((select auth.uid()), 'admin'));

revoke all on public.examination_question_links from public, anon, authenticated;
grant select, insert, update, delete on public.examination_question_links to authenticated;

-- ============================================================
-- 7) Competition rounds
-- ============================================================
create table if not exists public.competition_rounds (
  id uuid primary key default gen_random_uuid(),
  competition_id uuid not null references public.competitions(id) on delete cascade,
  round_number smallint not null check (round_number between 1 and 20),
  examination_id uuid references public.examinations(id) on delete set null,
  title text,
  opens_at timestamptz,
  closes_at timestamptz,
  status text not null default 'draft'
    check (status in ('draft', 'scheduled', 'open', 'closed', 'cancelled')),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (competition_id, round_number)
);

create index if not exists competition_rounds_competition_idx
  on public.competition_rounds (competition_id, round_number);

drop trigger if exists competition_rounds_set_updated_at on public.competition_rounds;
create trigger competition_rounds_set_updated_at
before update on public.competition_rounds
for each row execute function public.set_updated_at();

alter table public.competition_rounds enable row level security;

-- Production already has `competition_rounds_admin` and a stricter
-- `competition_rounds_student_read` (eligible registration required). Add the
-- rebuild policies only where those production policies are absent.
drop policy if exists "Admins manage competition rounds" on public.competition_rounds;
drop policy if exists "Students read rounds of visible competitions" on public.competition_rounds;

do $do$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'competition_rounds'
      and policyname in ('competition_rounds_admin', 'competition_rounds_student_read')
  ) then
    create policy "Admins manage competition rounds"
    on public.competition_rounds for all to authenticated
    using (public.has_role((select auth.uid()), 'admin'))
    with check (public.has_role((select auth.uid()), 'admin'));

    create policy "Students read rounds of visible competitions"
    on public.competition_rounds for select to authenticated
    using (exists (
      select 1 from public.competitions as competition
      where competition.id = competition_rounds.competition_id
        and competition.status not in ('draft', 'cancelled', 'archived')
    ));
  end if;
end
$do$;

revoke all on public.competition_rounds from public, anon, authenticated;
grant select, insert, update, delete on public.competition_rounds to authenticated;

commit;
