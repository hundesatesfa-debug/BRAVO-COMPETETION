-- BR@VO architecture readiness: academic tracks, one-time onboarding,
-- offline (imported) examinations, shared student materials, and the
-- online-only competition rule.
--
-- This migration is additive and idempotent. It never drops user data.
-- Apply with:
--   npx supabase@3.0.0 db push --remote
-- or paste into the Supabase SQL Editor.

begin;

-- ============================================================
-- 1) Academic tracks (High School / University)
-- ============================================================
create table if not exists public.academic_tracks (
  id text primary key check (id in ('high_school', 'university')),
  name text not null unique,
  sort_order smallint not null unique check (sort_order > 0)
);

insert into public.academic_tracks (id, name, sort_order)
values ('high_school', 'High School', 1), ('university', 'University', 2)
on conflict (id) do update
set name = excluded.name, sort_order = excluded.sort_order;

alter table public.academic_levels
  add column if not exists track_id text references public.academic_tracks(id),
  add column if not exists sort_order smallint;

-- Production only has Grade 12 and Freshman. Add the missing high-school
-- levels so Grade 9-11 can be selected. `id` is bigint in production and text
-- in the clean schema, so only supply it for the text shape.
do $$
declare
  v_id_type text;
begin
  select data_type into v_id_type
  from information_schema.columns
  where table_schema = 'public' and table_name = 'academic_levels'
    and column_name = 'id';

  if v_id_type = 'bigint' then
    insert into public.academic_levels (name, sort_order)
    select wanted.name, wanted.sort_order
    from (values
      ('Grade 9', 1::smallint),
      ('Grade 10', 2::smallint),
      ('Grade 11', 3::smallint),
      ('Grade 12', 4::smallint),
      ('University Freshman', 5::smallint)
    ) as wanted(name, sort_order)
    where not exists (
      select 1 from public.academic_levels as existing
      where public.normalize_level(existing.name) = public.normalize_level(wanted.name)
    );
  else
    insert into public.academic_levels (id, name, sort_order)
    select wanted.id, wanted.name, wanted.sort_order
    from (values
      ('grade_9', 'Grade 9', 1::smallint),
      ('grade_10', 'Grade 10', 2::smallint),
      ('grade_11', 'Grade 11', 3::smallint),
      ('grade_12', 'Grade 12', 4::smallint),
      ('freshman', 'University Freshman', 5::smallint)
    ) as wanted(id, name, sort_order)
    where not exists (
      select 1 from public.academic_levels as existing
      where public.normalize_level(existing.name) = public.normalize_level(wanted.name)
    );
  end if;
end
$$;

-- Backfill ordering for rows that predate sort_order.
update public.academic_levels
set sort_order = case public.normalize_level(name)
  when 'grade_9' then 1
  when 'grade_10' then 2
  when 'grade_11' then 3
  when 'grade_12' then 4
  when 'freshman' then 5
  else 100
end
where sort_order is null;

update public.academic_levels
set track_id = case
  when public.normalize_level(name) like 'grade%' then 'high_school'
  else 'university'
end
where track_id is null;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.academic_levels'::regclass
      and conname = 'academic_levels_track_id_not_null'
  ) then
    alter table public.academic_levels
      add constraint academic_levels_track_id_not_null check (track_id is not null) not valid;
  end if;
end
$$;

create index if not exists academic_levels_track_sort_idx
  on public.academic_levels (track_id, sort_order);

-- ============================================================
-- 2) Profile track + one-time onboarding flag
-- ============================================================
-- The backfill runs only when the column is first added. Existing accounts are
-- treated as already onboarded so nobody is forced through the new flow after
-- a deployment; only accounts created afterwards start at false.
do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles'
      and column_name = 'academic_track'
  ) then
    alter table public.profiles
      add column academic_track text references public.academic_tracks(id);

    -- Derive the track from whichever classification column exists:
    -- production keeps academic_level_id, the clean schema keeps
    -- academic_level. The helper resolves both.
    if exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'profiles'
        and column_name = 'academic_level_id'
    ) then
      update public.profiles
      set academic_track = case
        when public.level_code_for_user(profiles.id) like 'grade%' then 'high_school'
        else 'university'
      end
      where academic_track is null;
    else
      update public.profiles
      set academic_track = case
        when lower(academic_level) like 'grade%' then 'high_school'
        else 'university'
      end
      where academic_track is null;
    end if;
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles'
      and column_name = 'onboarding_completed'
  ) then
    alter table public.profiles
      add column onboarding_completed boolean not null default false;

    update public.profiles set onboarding_completed = true;
  end if;
end
$$;

-- Keep the derived track in sync with the academic level, whichever column the
-- schema uses. to_jsonb() lets one function read either representation.
create or replace function public.set_profile_academic_track()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_raw text := to_jsonb(new) ->> 'academic_level_id';
  v_level text;
begin
  if v_raw is not null and exists (
    select 1 from public.academic_levels where id::text = v_raw
  ) then
    select public.normalize_level(name) into v_level
    from public.academic_levels where id::text = v_raw;
  else
    v_level := public.normalize_level(
      coalesce(to_jsonb(new) ->> 'academic_level', v_raw)
    );
  end if;

  if v_level is not null then
    new.academic_track := case
      when v_level like 'grade%' then 'high_school'
      else 'university'
    end;
  end if;

  return new;
end;
$$;

do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles'
      and column_name = 'academic_level_id'
  ) then
    execute 'drop trigger if exists profiles_set_academic_track on public.profiles';
    execute 'create trigger profiles_set_academic_track
      before insert or update of academic_level_id on public.profiles
      for each row execute function public.set_profile_academic_track()';
  elsif exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles'
      and column_name = 'academic_level'
  ) then
    execute 'drop trigger if exists profiles_set_academic_track on public.profiles';
    execute 'create trigger profiles_set_academic_track
      before insert or update of academic_level on public.profiles
      for each row execute function public.set_profile_academic_track()';
  end if;
end
$$;

-- ============================================================
-- 3) Competitions are online-only
-- ============================================================
do $$
begin
  if to_regclass('public.competitions') is not null then
    alter table public.competitions
      add column if not exists delivery_mode text not null default 'online';

    alter table public.competitions
      drop constraint if exists competitions_delivery_mode_check;
    alter table public.competitions
      add constraint competitions_delivery_mode_check
      check (delivery_mode = 'online') not valid;

    alter table public.competitions
      add column if not exists allows_offline_attempts boolean not null default false;

    alter table public.competitions
      drop constraint if exists competitions_offline_attempts_check;
    alter table public.competitions
      add constraint competitions_offline_attempts_check
      check (allows_offline_attempts = false) not valid;
  end if;
end
$$;

-- ============================================================
-- 4) Offline examinations (PDF/CSV/JSON/TXT imports)
-- ============================================================
-- Competitive examinations stay online and admin-owned. Imported practice
-- examinations are owned by the student and graded locally; these tables only
-- store the portable copy so a student can move between devices.
create table if not exists public.offline_examinations (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title text not null check (char_length(trim(title)) between 1 and 160),
  description text check (description is null or char_length(description) <= 2000),
  academic_track text references public.academic_tracks(id),
  academic_level text
    check (academic_level is null or public.normalize_level(academic_level) = academic_level),
  university_id uuid,
  duration_seconds integer not null default 0 check (duration_seconds between 0 and 86400),
  question_count integer not null default 0 check (question_count between 0 and 500),
  source_type text not null default 'manual'
    check (source_type in ('manual', 'pdf', 'txt', 'csv', 'json')),
  source_file_name text,
  status text not null default 'ready' check (status in ('draft', 'ready', 'archived')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists offline_examinations_owner_idx
  on public.offline_examinations (owner_id, created_at desc);

create table if not exists public.offline_exam_questions (
  id uuid primary key default gen_random_uuid(),
  examination_id uuid not null references public.offline_examinations(id) on delete cascade,
  position smallint not null check (position > 0),
  prompt text not null check (char_length(trim(prompt)) between 1 and 5000),
  choices jsonb not null check (jsonb_typeof(choices) = 'array' and jsonb_array_length(choices) between 2 and 8),
  correct_choice_id text not null,
  explanation text,
  difficulty text not null default 'standard'
    check (difficulty in ('introductory', 'standard', 'advanced')),
  created_at timestamptz not null default now(),
  unique (examination_id, position)
);

create table if not exists public.offline_exam_attempts (
  id uuid primary key default gen_random_uuid(),
  examination_id uuid not null references public.offline_examinations(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  score numeric(5,2) check (score is null or score between 0 and 100),
  correct_count integer check (correct_count is null or correct_count >= 0),
  answers jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists offline_exam_attempts_user_idx
  on public.offline_exam_attempts (user_id, created_at desc);

-- A record of every import so the UI can show provenance and warnings.
create table if not exists public.exam_imports (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  offline_examination_id uuid references public.offline_examinations(id) on delete set null,
  competition_id uuid,
  source_type text not null
    check (source_type in ('pdf', 'txt', 'csv', 'json', 'docx', 'pptx', 'image')),
  source_file_name text not null,
  storage_path text,
  status text not null default 'parsed'
    check (status in ('uploaded', 'parsed', 'imported', 'failed')),
  question_count integer not null default 0 check (question_count >= 0),
  warnings jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists exam_imports_owner_idx
  on public.exam_imports (owner_id, created_at desc);

-- ============================================================
-- 5) Student-shared materials (My Own / Others' Materials)
-- ============================================================
create table if not exists public.student_materials (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title text not null check (char_length(trim(title)) between 1 and 160),
  description text check (description is null or char_length(description) <= 1000),
  object_path text not null unique,
  file_name text not null check (char_length(trim(file_name)) between 1 and 255),
  mime_type text not null check (char_length(trim(mime_type)) between 1 and 160),
  size_bytes bigint not null check (size_bytes between 1 and 52428800),
  academic_track text references public.academic_tracks(id),
  academic_level text
    check (academic_level is null or public.normalize_level(academic_level) = academic_level),
  university_id uuid,
  visibility text not null default 'shared' check (visibility in ('private', 'shared')),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists student_materials_feed_idx
  on public.student_materials (active, academic_track, academic_level, created_at desc);
create index if not exists student_materials_owner_idx
  on public.student_materials (owner_id, created_at desc);

-- ============================================================
-- 6) Competition (online) import records
-- ============================================================
create table if not exists public.competition_imports (
  id uuid primary key default gen_random_uuid(),
  competition_id uuid not null,
  uploaded_by uuid not null default auth.uid() references auth.users(id) on delete cascade,
  file_name text not null check (char_length(trim(file_name)) between 1 and 255),
  object_path text not null unique,
  mime_type text,
  size_bytes bigint check (size_bytes is null or size_bytes >= 0),
  status text not null default 'uploaded'
    check (status in ('uploaded', 'processing', 'parsed', 'failed')),
  notes jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists competition_imports_competition_idx
  on public.competition_imports (competition_id, created_at desc);

-- Optional foreign keys: the referenced tables exist in both setup paths, but
-- guard them so the migration still applies to a partially provisioned project.
do $$
begin
  if to_regclass('public.competitions') is not null
    and not exists (
      select 1 from pg_constraint
      where conrelid = 'public.competition_imports'::regclass
        and conname = 'competition_imports_competition_fk'
    ) then
    alter table public.competition_imports
      add constraint competition_imports_competition_fk
      foreign key (competition_id) references public.competitions(id) on delete cascade;
  end if;

  if to_regclass('public.competitions') is not null
    and not exists (
      select 1 from pg_constraint
      where conrelid = 'public.exam_imports'::regclass
        and conname = 'exam_imports_competition_fk'
    ) then
    alter table public.exam_imports
      add constraint exam_imports_competition_fk
      foreign key (competition_id) references public.competitions(id) on delete set null;
  end if;

  if to_regclass('public.universities') is not null then
    if not exists (
      select 1 from pg_constraint
      where conrelid = 'public.offline_examinations'::regclass
        and conname = 'offline_examinations_university_fk'
    ) then
      alter table public.offline_examinations
        add constraint offline_examinations_university_fk
        foreign key (university_id) references public.universities(id) on delete set null;
    end if;

    if not exists (
      select 1 from pg_constraint
      where conrelid = 'public.student_materials'::regclass
        and conname = 'student_materials_university_fk'
    ) then
      alter table public.student_materials
        add constraint student_materials_university_fk
        foreign key (university_id) references public.universities(id) on delete set null;
    end if;
  end if;
end
$$;

-- ============================================================
-- 7) Row level security
-- ============================================================
alter table public.academic_tracks enable row level security;
alter table public.offline_examinations enable row level security;
alter table public.offline_exam_questions enable row level security;
alter table public.offline_exam_attempts enable row level security;
alter table public.exam_imports enable row level security;
alter table public.student_materials enable row level security;
alter table public.competition_imports enable row level security;

drop policy if exists "Academic tracks are readable by everyone" on public.academic_tracks;
create policy "Academic tracks are readable by everyone"
on public.academic_tracks for select to anon, authenticated
using (true);

-- Offline examinations: owners read and write; admins may read for support.
drop policy if exists "Owners manage their offline examinations" on public.offline_examinations;
create policy "Owners manage their offline examinations"
on public.offline_examinations for all to authenticated
using (owner_id = (select auth.uid()))
with check (owner_id = (select auth.uid()));

drop policy if exists "Admins read offline examinations" on public.offline_examinations;
create policy "Admins read offline examinations"
on public.offline_examinations for select to authenticated
using (exists (
  select 1 from public.user_roles
  where user_id = (select auth.uid()) and role = 'admin'
));

drop policy if exists "Owners manage offline examination questions" on public.offline_exam_questions;
create policy "Owners manage offline examination questions"
on public.offline_exam_questions for all to authenticated
using (exists (
  select 1 from public.offline_examinations as exam
  where exam.id = offline_exam_questions.examination_id
    and exam.owner_id = (select auth.uid())
))
with check (exists (
  select 1 from public.offline_examinations as exam
  where exam.id = offline_exam_questions.examination_id
    and exam.owner_id = (select auth.uid())
));

drop policy if exists "Owners manage their offline attempts" on public.offline_exam_attempts;
create policy "Owners manage their offline attempts"
on public.offline_exam_attempts for all to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

drop policy if exists "Owners manage their exam imports" on public.exam_imports;
create policy "Owners manage their exam imports"
on public.exam_imports for all to authenticated
using (owner_id = (select auth.uid()))
with check (owner_id = (select auth.uid()));

-- Shared materials: everyone signed in can read public shared files; owners
-- keep full control of their rows; admins can moderate.
drop policy if exists "Authenticated users read shared student materials" on public.student_materials;
create policy "Authenticated users read shared student materials"
on public.student_materials for select to authenticated
using (
  owner_id = (select auth.uid())
  or (active and visibility = 'shared')
  or exists (
    select 1 from public.user_roles
    where user_id = (select auth.uid()) and role = 'admin'
  )
);

drop policy if exists "Students add their own materials" on public.student_materials;
create policy "Students add their own materials"
on public.student_materials for insert to authenticated
with check (owner_id = (select auth.uid()));

drop policy if exists "Students update their own materials" on public.student_materials;
create policy "Students update their own materials"
on public.student_materials for update to authenticated
using (owner_id = (select auth.uid()))
with check (owner_id = (select auth.uid()));

drop policy if exists "Students delete their own materials" on public.student_materials;
create policy "Students delete their own materials"
on public.student_materials for delete to authenticated
using (owner_id = (select auth.uid()));

drop policy if exists "Admins manage competition imports" on public.competition_imports;
create policy "Admins manage competition imports"
on public.competition_imports for all to authenticated
using (exists (
  select 1 from public.user_roles
  where user_id = (select auth.uid()) and role = 'admin'
))
with check (exists (
  select 1 from public.user_roles
  where user_id = (select auth.uid()) and role = 'admin'
));

-- ============================================================
-- 8) Grants
-- ============================================================
revoke all on public.academic_tracks from public, anon, authenticated;
grant select on public.academic_tracks to anon, authenticated;

revoke all on public.offline_examinations, public.offline_exam_questions,
  public.offline_exam_attempts, public.exam_imports, public.student_materials
from public, anon, authenticated;
grant select, insert, update, delete on public.offline_examinations,
  public.offline_exam_questions, public.offline_exam_attempts, public.exam_imports,
  public.student_materials
to authenticated;

revoke all on public.competition_imports from public, anon, authenticated;
grant select, insert, update, delete on public.competition_imports to authenticated;

-- ============================================================
-- 9) Storage buckets
-- ============================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'student-materials',
  'student-materials',
  false,
  52428800,
  array[
    'application/pdf',
    'application/vnd.ms-powerpoint',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'image/jpeg', 'image/png', 'image/webp'
  ]
)
on conflict (id) do update
set name = excluded.name,
    public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'competition-uploads',
  'competition-uploads',
  false,
  104857600,
  array[
    'application/pdf',
    'application/vnd.ms-powerpoint',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'text/csv', 'application/json', 'text/plain',
    'image/jpeg', 'image/png', 'image/webp'
  ]
)
on conflict (id) do update
set name = excluded.name,
    public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Students manage their own material files" on storage.objects;
create policy "Students manage their own material files"
on storage.objects for all to authenticated
using (
  bucket_id = 'student-materials'
  and (storage.foldername(name))[1] = (select auth.uid())::text
)
with check (
  bucket_id = 'student-materials'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);

drop policy if exists "Authenticated users read shared material files" on storage.objects;
create policy "Authenticated users read shared material files"
on storage.objects for select to authenticated
using (
  bucket_id = 'student-materials'
  and exists (
    select 1 from public.student_materials as material
    where material.object_path = storage.objects.name
      and material.active
      and material.visibility = 'shared'
  )
);

drop policy if exists "Admins manage competition uploads" on storage.objects;
create policy "Admins manage competition uploads"
on storage.objects for all to authenticated
using (
  bucket_id = 'competition-uploads'
  and exists (
    select 1 from public.user_roles
    where user_id = (select auth.uid()) and role = 'admin'
  )
)
with check (
  bucket_id = 'competition-uploads'
  and exists (
    select 1 from public.user_roles
    where user_id = (select auth.uid()) and role = 'admin'
  )
);

drop policy if exists "Authenticated users read competition uploads" on storage.objects;
create policy "Authenticated users read competition uploads"
on storage.objects for select to authenticated
using (bucket_id = 'competition-uploads');

commit;
