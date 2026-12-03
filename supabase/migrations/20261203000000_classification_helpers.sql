-- BR@VO live-compatibility helpers (migration 0 of 7)
--
-- Production and the checked-in SETUP.sql model academic levels differently:
-- production stores profiles.academic_level_id (bigint -> academic_levels.id),
-- the clean schema stores profiles.academic_level (text code). The rebuild
-- must work on both without adding a duplicated column, so these helpers
-- normalise whichever representation is present and are the single place that
-- knows the difference.
--
-- Additive and idempotent. Reads only; it does not change any table.

begin;

-- ============================================================
-- 1) Normalised codes
-- ============================================================
create or replace function public.normalize_level(p_level text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case lower(trim(coalesce(p_level, '')))
    when 'grade 9' then 'grade_9'
    when 'grade_9' then 'grade_9'
    when 'grade 10' then 'grade_10'
    when 'grade_10' then 'grade_10'
    when 'grade 11' then 'grade_11'
    when 'grade_11' then 'grade_11'
    when 'grade 12' then 'grade_12'
    when 'grade_12' then 'grade_12'
    when 'freshman' then 'freshman'
    when 'university freshman' then 'freshman'
    when 'university_freshman' then 'freshman'
    else nullif(lower(replace(trim(coalesce(p_level, '')), ' ', '_')), '')
  end;
$$;

create or replace function public.normalize_stream(p_stream text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case lower(trim(coalesce(p_stream, '')))
    when 'natural' then 'natural_science'
    when 'natural science' then 'natural_science'
    when 'natural_science' then 'natural_science'
    when 'social' then 'social_science'
    when 'social science' then 'social_science'
    when 'social_science' then 'social_science'
    else nullif(lower(replace(trim(coalesce(p_stream, '')), ' ', '_')), '')
  end;
$$;

-- ============================================================
-- 2) Profile classification, whichever column the schema has
-- ============================================================
-- Production: academic_level_id / stream_id (bigint).
-- Clean schema: academic_level / stream (text code).
-- A dynamic statement keeps the other shape from failing to compile.
create or replace function public.level_code_for_user(p_user_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_code text;
begin
  if p_user_id is null then
    return null;
  end if;

  if exists (
    select 1 from pg_catalog.pg_attribute
    where attrelid = 'public.profiles'::regclass
      and attname = 'academic_level_id'
      and not attisdropped
  ) then
    execute $sql$
      select public.normalize_level(level.name)
      from public.profiles as profile
      left join public.academic_levels as level on level.id = profile.academic_level_id
      where profile.id = $1
    $sql$
    into v_code
    using p_user_id;
  else
    execute $sql$
      select public.normalize_level(profile.academic_level)
      from public.profiles as profile
      where profile.id = $1
    $sql$
    into v_code
    using p_user_id;
  end if;

  return v_code;
end;
$$;

create or replace function public.stream_code_for_user(p_user_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_code text;
begin
  if p_user_id is null then
    return null;
  end if;

  if exists (
    select 1 from pg_catalog.pg_attribute
    where attrelid = 'public.profiles'::regclass
      and attname = 'stream_id'
      and not attisdropped
  ) then
    execute $sql$
      select public.normalize_stream(stream.name)
      from public.profiles as profile
      left join public.streams as stream on stream.id = profile.stream_id
      where profile.id = $1
    $sql$
    into v_code
    using p_user_id;
  else
    execute $sql$
      select public.normalize_stream(profile.stream)
      from public.profiles as profile
      where profile.id = $1
    $sql$
    into v_code
    using p_user_id;
  end if;

  return v_code;
end;
$$;

-- ============================================================
-- 3) set_updated_at() exists in the clean schema only
-- ============================================================
-- Production names the same trigger function bravo_set_updated_at(). The
-- rebuild migrations use set_updated_at(), so provide an identical function
-- when it is absent. If it is already present its body is the same.
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = pg_catalog.now();
  return new;
end;
$$;

-- ============================================================
-- 4) Grants
-- ============================================================
revoke all on function public.normalize_level(text) from public, anon;
revoke all on function public.normalize_stream(text) from public, anon;
revoke all on function public.level_code_for_user(uuid) from public, anon;
revoke all on function public.stream_code_for_user(uuid) from public, anon;
revoke all on function public.set_updated_at() from public, anon;

grant execute on function public.normalize_level(text) to authenticated;
grant execute on function public.normalize_stream(text) to authenticated;
grant execute on function public.level_code_for_user(uuid) to authenticated;
grant execute on function public.stream_code_for_user(uuid) to authenticated;

commit;
