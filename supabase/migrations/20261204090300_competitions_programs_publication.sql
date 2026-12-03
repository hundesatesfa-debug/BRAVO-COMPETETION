-- BR@VO rebuild — migration 4 of 7
-- Competitions: Grand Premium and Weekly Challenge programs, configurable
-- fees, strict level targeting, and the results review/publication lifecycle.
--
-- Additive and idempotent. Existing competitions, registrations, payments,
-- results and snapshots are preserved.

begin;

-- ============================================================
-- 1) Competition programs and scheduling columns
-- ============================================================
alter table public.competitions
  add column if not exists program_type text,
  add column if not exists prize_pool_etb numeric(12,2),
  add column if not exists prize_description text,
  add column if not exists instructions text,
  add column if not exists university_id uuid,
  add column if not exists results_status text not null default 'pending',
  add column if not exists results_calculated_at timestamptz,
  add column if not exists results_reviewed_at timestamptz,
  add column if not exists results_published_at timestamptz,
  add column if not exists results_published_by uuid references auth.users(id) on delete set null,
  add column if not exists results_review_note text,
  add column if not exists version integer not null default 1;

-- Backfill the program from the legacy competition_type when that column
-- exists (the Phase 3–6 schema). The Phase 1–2 schema has no type column.
do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'competitions'
      and column_name = 'competition_type'
  ) then
    execute $sql$
      update public.competitions
      set program_type = case
        when competition_type = 'grand_milestone' then 'grand_premium'
        when competition_type = 'weekly_arena' then 'weekly_challenge'
        when competition_type in ('grand_premium', 'weekly_challenge') then competition_type
        else 'weekly_challenge'
      end
      where program_type is null
    $sql$;
  end if;
end
$$;

alter table public.competitions
  alter column program_type set default 'weekly_challenge';

update public.competitions
set program_type = 'weekly_challenge'
where program_type is null;

do $$
begin
  alter table public.competitions
    drop constraint if exists competitions_program_type_check;
  alter table public.competitions
    add constraint competitions_program_type_check
    check (program_type in ('grand_premium', 'weekly_challenge')) not valid;

  alter table public.competitions
    drop constraint if exists competitions_results_status_check;
  alter table public.competitions
    add constraint competitions_results_status_check
    check (results_status in ('pending', 'calculated', 'under_review', 'published', 'corrected'))
    not valid;

  -- The two historical schema variants used different status vocabularies.
  alter table public.competitions
    drop constraint if exists competitions_status_check;
  alter table public.competitions
    add constraint competitions_status_check
    check (status in (
      'draft', 'published', 'closed',
      'registration_open', 'registration_closed', 'active', 'completed',
      'cancelled', 'archived'
    )) not valid;

  -- Accept both the legacy and the new program names in competition_type so
  -- older admin screens do not fail when they write the new value.
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'competitions'
      and column_name = 'competition_type'
  ) then
    execute $sql$
      alter table public.competitions
        drop constraint if exists competitions_competition_type_check;
      alter table public.competitions
        add constraint competitions_competition_type_check
        check (competition_type in (
          'weekly_arena', 'grand_milestone', 'weekly_challenge', 'grand_premium'
        )) not valid
    $sql$;
  end if;

  alter table public.competitions
    drop constraint if exists competitions_version_check;
  alter table public.competitions
    add constraint competitions_version_check
    check (version > 0) not valid;
end
$$;

-- Academic level must be present for any competition that can be seen by
-- students. Keep it nullable only for legacy draft rows.
create index if not exists competitions_feed_idx
  on public.competitions (academic_level, status, registration_deadline);
create index if not exists competitions_results_status_idx
  on public.competitions (results_status, results_published_at desc);
create index if not exists competitions_program_idx
  on public.competitions (program_type, status, starts_at desc);

-- ============================================================
-- 2) Result corrections
-- ============================================================
create table if not exists public.competition_result_corrections (
  id uuid primary key default gen_random_uuid(),
  competition_id uuid not null references public.competitions(id) on delete cascade,
  result_id uuid not null references public.competition_results(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  previous_final_score numeric(5,2),
  new_final_score numeric(5,2) not null check (new_final_score between 0 and 100),
  previous_rank integer,
  new_rank integer,
  reason text not null check (char_length(trim(reason)) between 3 and 1000),
  corrected_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create index if not exists competition_result_corrections_competition_idx
  on public.competition_result_corrections (competition_id, created_at desc);
create index if not exists competition_result_corrections_result_idx
  on public.competition_result_corrections (result_id);

alter table public.competition_result_corrections enable row level security;

drop policy if exists "Admins read result corrections" on public.competition_result_corrections;
create policy "Admins read result corrections"
on public.competition_result_corrections for select to authenticated
using (public.has_role((select auth.uid()), 'admin'));

drop policy if exists "Admins write result corrections" on public.competition_result_corrections;
create policy "Admins write result corrections"
on public.competition_result_corrections for insert to authenticated
with check (public.has_role((select auth.uid()), 'admin'));

revoke all on public.competition_result_corrections from public, anon, authenticated;
grant select, insert on public.competition_result_corrections to authenticated;

-- ============================================================
-- 3) RLS: strict level targeting for the feed
-- ============================================================
-- Competition rows are level-scoped at the database boundary, not only in the
-- RPC, so a direct PostgREST read cannot leak another level's competition.
--
-- Production has `competitions_read` / `competitions_admin`, which this policy
-- deliberately does not duplicate. Those live policies are broader (any
-- non-draft row is readable), so they remain the live authority; the stricter
-- level filter here only applies to schemas that lack them. See
-- docs/LIVE_SCHEMA_COMPATIBILITY.md for the resulting production delta.
drop policy if exists "Signed-in users can read published competitions and admins can read all"
  on public.competitions;
drop policy if exists "Admins read competition results" on public.competition_results;
drop policy if exists "Students read their own competition results"
  on public.competition_results;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'competitions'
      and policyname in ('competitions_read', 'competitions_admin')
  ) then
    create policy "Signed-in users can read published competitions and admins can read all"
    on public.competitions for select to authenticated
    using (
      public.has_role((select auth.uid()), 'admin')
      or (
        status not in ('draft', 'cancelled', 'archived')
        and (
          academic_level is null
          or public.normalize_level(academic_level) = public.current_level()
        )
      )
    );
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'competition_results'
      and policyname in ('results_read', 'results_admin')
  ) then
    -- Results are never readable directly by students. All reads go through
    -- get_competition_leaderboard, which checks results_status.
    create policy "Admins read competition results"
    on public.competition_results for select to authenticated
    using (public.has_role((select auth.uid()), 'admin'));

    create policy "Students read their own competition results"
    on public.competition_results for select to authenticated
    using (
      user_id = (select auth.uid())
      and exists (
        select 1 from public.competitions as competition
        where competition.id = competition_results.competition_id
          and competition.results_status in ('published', 'corrected')
      )
    );
  end if;
end
$$;

commit;
