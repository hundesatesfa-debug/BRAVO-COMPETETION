-- BR@VO rebuild — migration 1 of 7
-- Reference data (subjects), profile preferences, and the academic-level
-- change request workflow.
--
-- Additive and idempotent. No table, column, or row is dropped.
-- Depends on: SETUP.sql / PHASES_3_6_SETUP.sql, 20261130130000_*, 20261203120000_*.

begin;

-- ============================================================
-- 1) has_role(uuid, text)
-- ============================================================
-- Several existing storage policies call has_role(auth.uid(), 'admin'),
-- but only has_role(app_role) is defined in SETUP.sql. Provide the
-- two-argument form. Do NOT add a one-argument text overload: it would make
-- the existing has_role('admin') calls ambiguous with has_role(app_role).
-- Production already defines has_role(_user_id uuid, _role text). The
-- parameter names must match exactly: CREATE OR REPLACE cannot rename an
-- input parameter of an existing function.
create or replace function public.has_role(_user_id uuid, _role text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.user_roles
    where user_id = _user_id
      and role::text = _role
  );
$$;

revoke all on function public.has_role(uuid, text) from public, anon;
grant execute on function public.has_role(uuid, text) to authenticated;

-- ============================================================
-- 1b) Level helpers
-- ============================================================
-- Defined here because the competition and material policies below depend on
-- them. Migration 6 re-declares the same definitions.
create or replace function public.normalize_level(p_level text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case lower(trim(coalesce(p_level, '')))
    when 'grade 9' then 'grade_9'
    when 'grade 10' then 'grade_10'
    when 'grade 11' then 'grade_11'
    when 'grade 12' then 'grade_12'
    when 'freshman' then 'freshman'
    when 'university freshman' then 'freshman'
    else nullif(lower(replace(trim(coalesce(p_level, '')), ' ', '_')), '')
  end;
$$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.user_roles
    where user_id = (select auth.uid())
      and role::text = 'admin'
  );
$$;

-- Production keeps profiles.academic_level_id, the clean schema keeps
-- profiles.academic_level. level_code_for_user() resolves either shape.
create or replace function public.current_level()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select public.level_code_for_user((select auth.uid()));
$$;

revoke all on function public.normalize_level(text) from public, anon;
revoke all on function public.is_admin() from public, anon;
revoke all on function public.current_level() from public, anon;
grant execute on function public.normalize_level(text) to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.current_level() to authenticated;

-- ============================================================
-- 1c) Onboarding write behind one shape-aware RPC
-- ============================================================
-- The browser must not need to know whether production stores
-- academic_level_id as bigint or as a text code. Resolve the code to whatever
-- value the column expects and update only the columns that exist.
create or replace function public.set_my_academic_level(
  p_level text,
  p_university text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_level text := public.normalize_level(p_level);
  v_level_id text;
  v_track text;
  v_university text := nullif(trim(coalesce(p_university, '')), '');
  v_sets text[] := array[]::text[];
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  if v_level is null or not exists (
    select 1 from public.academic_levels
    where public.normalize_level(name) = v_level
  ) then
    raise exception using errcode = '22023', message = 'Select a valid academic level.';
  end if;

  select id::text into v_level_id
  from public.academic_levels
  where public.normalize_level(name) = v_level
  order by id
  limit 1;

  v_track := case when v_level like 'grade%' then 'high_school' else 'university' end;

  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles' and column_name = 'academic_level'
  ) then
    v_sets := array_append(v_sets, format('academic_level = %L', v_level));
  end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles' and column_name = 'academic_level_id'
  ) then
    v_sets := array_append(v_sets, format('academic_level_id = %L', v_level_id));
  end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles' and column_name = 'academic_track'
  ) then
    v_sets := array_append(v_sets, format('academic_track = %L', v_track));
  end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles' and column_name = 'onboarding_completed'
  ) then
    v_sets := array_append(v_sets, 'onboarding_completed = true');
  end if;

  if v_university is not null then
    v_sets := array_append(v_sets, format('university = %L', v_university));
  end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles' and column_name = 'updated_at'
  ) then
    v_sets := array_append(v_sets, 'updated_at = pg_catalog.now()');
  end if;

  if array_length(v_sets, 1) is null then
    raise exception using errcode = 'P0002', message = 'Profile table has no academic level column.';
  end if;

  execute format(
    'update public.profiles set %s where id = %L',
    array_to_string(v_sets, ', '),
    v_user
  );

  return jsonb_build_object('level', v_level, 'track', v_track);
end;
$$;

revoke all on function public.set_my_academic_level(text, text) from public, anon;
grant execute on function public.set_my_academic_level(text, text) to authenticated;

-- ============================================================
-- 2) Subjects
-- ============================================================
-- The hierarchy becomes: academic level -> subject -> course -> topic.
-- Subjects are optional: courses that predate this table keep subject_id null.
create table if not exists public.subjects (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) between 2 and 120),
  code text check (code is null or char_length(trim(code)) between 2 and 24),
  academic_level text
    check (academic_level is null or public.normalize_level(academic_level) = academic_level),
  stream text
    check (stream is null or public.normalize_stream(stream) = stream),
  description text check (description is null or char_length(description) <= 1000),
  sort_order smallint not null default 100 check (sort_order > 0),
  active boolean not null default true,
  created_by uuid references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists subjects_level_stream_active_idx
  on public.subjects (academic_level, stream, active, sort_order);

create unique index if not exists subjects_level_name_unique
  on public.subjects (coalesce(academic_level, ''), lower(trim(name)));

alter table public.courses
  add column if not exists subject_id uuid references public.subjects(id) on delete set null;

create index if not exists courses_subject_active_idx
  on public.courses (subject_id, active);

-- ============================================================
-- 3) Profile preferences and activity
-- ============================================================
alter table public.profiles
  add column if not exists preferred_theme text not null default 'system',
  add column if not exists preferred_language text not null default 'en',
  add column if not exists last_active_at timestamptz;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.profiles'::regclass
      and conname = 'profiles_preferred_theme_check'
  ) then
    alter table public.profiles
      add constraint profiles_preferred_theme_check
      check (preferred_theme in ('system', 'light', 'dark')) not valid;
  end if;
end
$$;

-- ============================================================
-- 3b) Registration and competition eligibility across both shapes
-- ============================================================
-- Production hardcodes level ids 1 (Grade 12) and 2 (Freshman), so Grade 9-11
-- can never register. Resolve the level and stream by name instead, and write
-- whichever profile columns the schema actually has. No column is added here.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  requested_name text := trim(coalesce(new.raw_user_meta_data ->> 'full_name', ''));
  requested_level text := public.normalize_level(
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'academic_level'), ''), 'freshman')
  );
  requested_stream text := public.normalize_stream(
    nullif(trim(coalesce(new.raw_user_meta_data ->> 'stream', '')), '')
  );
  requested_phone text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'phone_number', new.phone, '')), '');
  requested_school text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'school_name', '')), '');
  requested_university text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'university', '')), '');
  requested_department text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'department', '')), '');
  requested_cbe text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'cbe_account_number', '')), '');
  requested_year_text text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'academic_year', '')), '');
  requested_student_id text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'student_id', '')), '');
  requested_year smallint;
  v_level_id text;
  v_stream_id text;
  v_track text;
  v_columns text[] := array['id', 'full_name'];
  v_values text[] := array['$1', '$2'];
begin
  if char_length(requested_name) not between 1 and 100 then
    raise exception 'Please enter a valid full name.';
  end if;

  if requested_level is null then
    raise exception 'Please select a valid academic level.';
  end if;

  select id::text into v_level_id
  from public.academic_levels
  where public.normalize_level(name) = requested_level
  order by id
  limit 1;

  if v_level_id is null then
    raise exception 'Please select a valid academic level.';
  end if;

  v_track := case when requested_level like 'grade%' then 'high_school' else 'university' end;

  if requested_stream is not null then
    select id::text into v_stream_id
    from public.streams
    where public.normalize_stream(name) = requested_stream
    order by id
    limit 1;

    if v_stream_id is null then
      raise exception 'Please select a valid academic stream.';
    end if;
  end if;

  if requested_level like 'grade%' then
    if requested_school is null or char_length(requested_school) not between 2 and 150 then
      raise exception 'Please enter a valid school name.';
    end if;
  else
    requested_school := null;
  end if;

  if requested_university is not null and char_length(requested_university) not between 2 and 150 then
    raise exception 'Please enter a valid university name.';
  end if;
  if requested_department is not null and char_length(requested_department) not between 2 and 120 then
    raise exception 'Please enter a valid department.';
  end if;
  if requested_phone is not null and requested_phone !~ '^\+251[79][0-9]{8}$' then
    raise exception 'Please enter a valid Ethiopian mobile number.';
  end if;

  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'profiles'
               and column_name = 'cbe_account_number') then
    if requested_cbe is not null and requested_cbe !~ '^[0-9]{13}$' then
      raise exception 'Please enter a valid 13-digit CBE account number.';
    end if;
  end if;

  if requested_year_text is not null then
    if requested_year_text !~ '^[1-8]$' then
      raise exception 'Academic year must be between 1 and 8.';
    end if;
    requested_year := requested_year_text::smallint;
  end if;

  if requested_student_id is not null and char_length(requested_student_id) not between 1 and 80 then
    raise exception 'Student ID must be 80 characters or fewer.';
  end if;

  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'profiles'
               and column_name = 'academic_level_id') then
    v_columns := array_append(v_columns, 'academic_level_id');
    v_values := array_append(v_values, quote_literal(v_level_id));
  end if;

  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'profiles'
               and column_name = 'academic_level') then
    v_columns := array_append(v_columns, 'academic_level');
    v_values := array_append(v_values, quote_literal(requested_level));
  end if;

  if v_stream_id is not null and exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'profiles'
               and column_name = 'stream_id') then
    v_columns := array_append(v_columns, 'stream_id');
    v_values := array_append(v_values, quote_literal(v_stream_id));
  end if;

  if requested_stream is not null and exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'profiles'
               and column_name = 'stream') then
    v_columns := array_append(v_columns, 'stream');
    v_values := array_append(v_values, quote_literal(requested_stream));
  end if;

  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'profiles'
               and column_name = 'academic_track') then
    v_columns := array_append(v_columns, 'academic_track');
    v_values := array_append(v_values, quote_literal(v_track));
  end if;

  if requested_phone is not null then
    v_columns := array_append(v_columns, 'phone');
    v_values := array_append(v_values, quote_literal(requested_phone));
  end if;
  if requested_school is not null then
    v_columns := array_append(v_columns, 'school_name');
    v_values := array_append(v_values, quote_literal(requested_school));
  end if;
  if requested_university is not null then
    v_columns := array_append(v_columns, 'university');
    v_values := array_append(v_values, quote_literal(requested_university));
  end if;
  if requested_department is not null then
    v_columns := array_append(v_columns, 'department');
    v_values := array_append(v_values, quote_literal(requested_department));
  end if;

  if requested_cbe is not null and exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'profiles'
               and column_name = 'cbe_account_number') then
    v_columns := array_append(v_columns, 'cbe_account_number');
    v_values := array_append(v_values, quote_literal(requested_cbe));
  end if;

  if requested_year is not null and exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'profiles'
               and column_name = 'academic_year') then
    v_columns := array_append(v_columns, 'academic_year');
    v_values := array_append(v_values, requested_year::text);
  end if;

  if requested_student_id is not null and exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'profiles'
               and column_name = 'student_id') then
    v_columns := array_append(v_columns, 'student_id');
    v_values := array_append(v_values, quote_literal(requested_student_id));
  end if;

  execute format(
    'insert into public.profiles (%s) values (%s)',
    array_to_string(v_columns, ', '),
    array_to_string(v_values, ', ')
  )
  using new.id, requested_name;

  insert into public.user_roles (user_id, role)
  values (new.id, 'student');

  return new;
end;
$$;

-- Production defines this RPC with hardcoded level ids; the clean schema had
-- no equivalent. Provide one implementation for both shapes, resolving
-- eligibility through the helpers above.
create or replace function public.register_for_competition(p_competition_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $body$
declare
        v_user_id uuid := auth.uid();
        v_competition public.competitions%rowtype;
        v_profile public.profiles%rowtype;
        v_registration_id uuid;
        v_registration_count integer;
        v_level text;
        v_stream text;
      begin
        if v_user_id is null then
          raise exception 'You must sign in to reserve a place.';
        end if;

        select * into v_competition
        from public.competitions
        where id = p_competition_id
        for update;

        if not found then
          raise exception 'Competition not found.';
        end if;

        if v_competition.status <> 'registration_open' then
          raise exception 'Registration is not currently open.';
        end if;

        if now() < v_competition.registration_opens_at then
          raise exception 'Registration has not opened yet.';
        end if;

        if v_competition.registration_deadline is not null
           and now() > v_competition.registration_deadline then
          raise exception 'The registration deadline has passed.';
        end if;

        if v_competition.starts_at is not null
           and now() >= v_competition.starts_at then
          raise exception 'This competition has already started.';
        end if;

        select * into v_profile
        from public.profiles
        where id = v_user_id;

        if not found then
          raise exception 'Complete your student profile before registering.';
        end if;

        if v_profile.account_status <> 'active' then
          raise exception 'Your account is not active.';
        end if;

        v_level := public.level_code_for_user(v_user_id);
        v_stream := public.stream_code_for_user(v_user_id);

        if v_level is null or v_stream is null then
          raise exception 'Complete your academic level and stream in your profile.';
        end if;

        if v_level <> public.normalize_level(v_competition.academic_level)
           or v_stream <> public.normalize_stream(v_competition.stream) then
          raise exception 'You are not eligible for this competition.';
        end if;

        select id into v_registration_id
        from public.competition_registrations
        where competition_id = p_competition_id
          and user_id = v_user_id;

        if found then
          return v_registration_id;
        end if;

        if v_competition.participant_limit is not null then
          select count(*)::integer into v_registration_count
          from public.competition_registrations
          where competition_id = p_competition_id;

          if v_registration_count >= v_competition.participant_limit then
            raise exception 'This competition has reached its participant limit.';
          end if;
        end if;

        insert into public.competition_registrations (
          competition_id, user_id, status
        )
        values (
          p_competition_id, v_user_id, 'awaiting_payment'
        )
        returning id into v_registration_id;

        return v_registration_id;
      end;
$body$;

revoke all on function public.register_for_competition(uuid) from public, anon;
grant execute on function public.register_for_competition(uuid) to authenticated;

-- ============================================================
-- 4) Academic level change requests
-- ============================================================
create table if not exists public.academic_level_change_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  current_level text not null
    check (public.normalize_level(current_level) = current_level),
  requested_level text not null
    check (public.normalize_level(requested_level) = requested_level),
  current_stream text
    check (current_stream is null or public.normalize_stream(current_stream) = current_stream),
  requested_stream text
    check (requested_stream is null or public.normalize_stream(requested_stream) = requested_stream),
  current_university text,
  requested_university text,
  reason text check (reason is null or char_length(reason) <= 1000),
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  reviewer_id uuid references auth.users(id) on delete set null,
  review_note text check (review_note is null or char_length(review_note) <= 1000),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists level_change_requests_user_idx
  on public.academic_level_change_requests (user_id, created_at desc);
create index if not exists level_change_requests_status_idx
  on public.academic_level_change_requests (status, created_at asc);

-- One open request per student at a time.
create unique index if not exists level_change_requests_one_pending
  on public.academic_level_change_requests (user_id)
  where status = 'pending';

drop trigger if exists level_change_requests_set_updated_at
  on public.academic_level_change_requests;
create trigger level_change_requests_set_updated_at
before update on public.academic_level_change_requests
for each row execute function public.set_updated_at();

-- ============================================================
-- 5) RLS
-- ============================================================
alter table public.subjects enable row level security;
alter table public.academic_level_change_requests enable row level security;

drop policy if exists "Subjects are readable by signed-in users" on public.subjects;
create policy "Subjects are readable by signed-in users"
on public.subjects for select to authenticated
using (true);

drop policy if exists "Admins manage subjects" on public.subjects;
create policy "Admins manage subjects"
on public.subjects for all to authenticated
using (public.has_role((select auth.uid()), 'admin'))
with check (public.has_role((select auth.uid()), 'admin'));

drop policy if exists "Students read their own level change requests"
  on public.academic_level_change_requests;
create policy "Students read their own level change requests"
on public.academic_level_change_requests for select to authenticated
using (user_id = (select auth.uid()));

drop policy if exists "Students create their own level change requests"
  on public.academic_level_change_requests;
create policy "Students create their own level change requests"
on public.academic_level_change_requests for insert to authenticated
with check (
  user_id = (select auth.uid())
  and status = 'pending'
  and reviewer_id is null
  and reviewed_at is null
);

drop policy if exists "Students cancel their own pending requests"
  on public.academic_level_change_requests;
create policy "Students cancel their own pending requests"
on public.academic_level_change_requests for update to authenticated
using (user_id = (select auth.uid()) and status = 'pending')
with check (user_id = (select auth.uid()));

drop policy if exists "Admins read all level change requests"
  on public.academic_level_change_requests;
create policy "Admins read all level change requests"
on public.academic_level_change_requests for select to authenticated
using (public.has_role((select auth.uid()), 'admin'));

drop policy if exists "Admins review level change requests"
  on public.academic_level_change_requests;
create policy "Admins review level change requests"
on public.academic_level_change_requests for update to authenticated
using (public.has_role((select auth.uid()), 'admin'))
with check (public.has_role((select auth.uid()), 'admin'));

-- ============================================================
-- 6) Grants
-- ============================================================
revoke all on public.subjects from public, anon, authenticated;
grant select, insert, update, delete on public.subjects to authenticated;

revoke all on public.academic_level_change_requests from public, anon, authenticated;
grant select, insert, update on public.academic_level_change_requests to authenticated;

commit;
