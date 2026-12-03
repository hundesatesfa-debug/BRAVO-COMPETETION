-- BR@VO rebuild — migration 2 of 7
-- Materials: subject/topic links, text and image materials, publish/archive
-- lifecycle, versioning, reader bookmarks and progress.
--
-- Additive and idempotent. Existing files and rows are preserved.

begin;

-- ============================================================
-- 1) academic_materials: widen the shape
-- ============================================================
alter table public.academic_materials
  alter column course_id drop not null,
  alter column object_path drop not null,
  alter column size_bytes drop not null;

alter table public.academic_materials
  add column if not exists subject_id uuid references public.subjects(id) on delete set null,
  add column if not exists topic_id uuid references public.academic_topics(id) on delete set null,
  add column if not exists academic_level text
    check (academic_level is null or public.normalize_level(academic_level) = academic_level),
  add column if not exists university_id uuid,
  add column if not exists material_type text not null default 'pdf',
  add column if not exists body_text text,
  add column if not exists status text not null default 'published',
  add column if not exists download_allowed boolean not null default true,
  add column if not exists version integer not null default 1 check (version > 0),
  add column if not exists checksum text,
  add column if not exists language text not null default 'en',
  add column if not exists published_at timestamptz,
  add column if not exists updated_by uuid references auth.users(id) on delete set null;

-- Legacy rows used `active` as the publication flag. Keep that meaning: an
-- inactive row must not become published just because `status` defaulted to
-- 'published' when the column was added.
update public.academic_materials
set status = 'archived'
where active = false and status = 'published';

-- Timestamp anything already published so the offline manifest can order it.
update public.academic_materials
set published_at = coalesce(published_at, created_at)
where status = 'published' and published_at is null;

-- Allowed material types. A link/download row may carry an external url in
-- object_path, a text row carries body_text, an image/PDF row carries a file.
do $$
begin
  alter table public.academic_materials
    drop constraint if exists academic_materials_material_type_check;
  alter table public.academic_materials
    add constraint academic_materials_material_type_check
    check (material_type in ('pdf', 'text', 'image', 'download', 'presentation', 'video', 'audio', 'link'))
    not valid;
end
$$;

-- A text material needs body_text; a file material needs object_path.
do $$
begin
  alter table public.academic_materials
    drop constraint if exists academic_materials_content_present_check;
  alter table public.academic_materials
    add constraint academic_materials_content_present_check
    check (
      (material_type = 'text' and body_text is not null)
      or (material_type <> 'text' and (object_path is not null or body_text is not null))
    )
    not valid;
end
$$;

do $$
begin
  alter table public.academic_materials
    drop constraint if exists academic_materials_status_check;
  alter table public.academic_materials
    add constraint academic_materials_status_check
    check (status in ('draft', 'published', 'archived'))
    not valid;
end
$$;

-- MIME list widened to the formats the platform now accepts.
do $$
begin
  alter table public.academic_materials
    drop constraint if exists academic_materials_mime_type_check;
  alter table public.academic_materials
    add constraint academic_materials_mime_type_check
    check (
      mime_type in (
        'application/pdf',
        'application/vnd.ms-powerpoint',
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'application/msword',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'text/plain',
        'text/markdown',
        'text/csv',
        'application/json',
        'image/jpeg',
        'image/png',
        'image/webp',
        'image/gif',
        'video/mp4',
        'audio/mpeg'
      )
    )
    not valid;
end
$$;

-- size_bytes may be null or zero for text-only rows.
do $$
begin
  alter table public.academic_materials
    drop constraint if exists academic_materials_size_bytes_check;
  alter table public.academic_materials
    add constraint academic_materials_size_bytes_check
    check (size_bytes is null or size_bytes between 0 and 52428800)
    not valid;
end
$$;

-- Backfill the new columns from what already exists.
update public.academic_materials as material
set material_type = case
      when material.mime_type = 'application/pdf' then 'pdf'
      when material.mime_type like 'image/%' then 'image'
      when material.mime_type like 'video/%' then 'video'
      when material.mime_type like 'audio/%' then 'audio'
      when material.mime_type like '%presentation%' or material.mime_type like '%powerpoint%' then 'presentation'
      else 'download'
    end
where material.material_type is null or material.material_type = 'pdf';

update public.academic_materials as material
set status = case when material.active then 'published' else 'archived' end,
    published_at = case when material.active then coalesce(material.published_at, material.created_at) else material.published_at end
where material.status is null
   or (material.status = 'published' and material.active = false)
   or (material.status = 'draft' and material.active = true);

update public.academic_materials as material
set academic_level = public.normalize_level(level.name),
    subject_id = coalesce(material.subject_id, course.subject_id)
from public.courses as course
left join public.academic_levels as level on level.id = course.academic_level
where course.id = material.course_id
  and material.academic_level is null;

update public.academic_materials
set published_at = coalesce(published_at, created_at)
where status = 'published' and published_at is null;

-- Keep the legacy `active` flag and the new `status` in sync in both
-- directions so the old admin screen keeps working.
create or replace function public.sync_material_status_active()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if new.status is null then
      new.status := case when coalesce(new.active, true) then 'published' else 'archived' end;
    end if;
    new.active := new.status = 'published';
    if new.status = 'published' then
      new.published_at := coalesce(new.published_at, pg_catalog.now());
    end if;
    return new;
  end if;

  if new.status is distinct from old.status then
    new.active := new.status = 'published';
    if new.status = 'published' then
      new.published_at := coalesce(new.published_at, pg_catalog.now());
    end if;
  elsif new.active is distinct from old.active then
    new.status := case when new.active then 'published' else 'archived' end;
  end if;

  return new;
end;
$$;

drop trigger if exists academic_materials_sync_status on public.academic_materials;
create trigger academic_materials_sync_status
before insert or update of status, active on public.academic_materials
for each row execute function public.sync_material_status_active();

create index if not exists academic_materials_feed_idx
  on public.academic_materials (status, academic_level, subject_id, course_id, created_at desc);
create index if not exists academic_materials_topic_idx
  on public.academic_materials (topic_id);
create index if not exists academic_materials_type_idx
  on public.academic_materials (material_type, status);

-- ============================================================
-- 2) Material versions
-- ============================================================
create table if not exists public.material_versions (
  id uuid primary key default gen_random_uuid(),
  material_id uuid not null references public.academic_materials(id) on delete cascade,
  version integer not null check (version > 0),
  object_path text,
  checksum text,
  size_bytes bigint check (size_bytes is null or size_bytes >= 0),
  mime_type text,
  notes text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (material_id, version)
);

create index if not exists material_versions_material_idx
  on public.material_versions (material_id, version desc);

-- ============================================================
-- 3) Reader: bookmarks and progress
-- ============================================================
create table if not exists public.material_bookmarks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  material_id uuid not null references public.academic_materials(id) on delete cascade,
  page integer not null default 1 check (page > 0),
  note text check (note is null or char_length(note) <= 1000),
  created_at timestamptz not null default now(),
  unique (user_id, material_id, page)
);

create index if not exists material_bookmarks_user_idx
  on public.material_bookmarks (user_id, created_at desc);

create table if not exists public.material_reading_progress (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  material_id uuid not null references public.academic_materials(id) on delete cascade,
  page integer not null default 1 check (page > 0),
  percent numeric(5,2) not null default 0 check (percent between 0 and 100),
  last_read_at timestamptz not null default now(),
  primary key (user_id, material_id)
);

create index if not exists material_reading_progress_user_idx
  on public.material_reading_progress (user_id, last_read_at desc);

-- ============================================================
-- 4) RLS
-- ============================================================
alter table public.academic_materials enable row level security;
alter table public.material_versions enable row level security;
alter table public.material_bookmarks enable row level security;
alter table public.material_reading_progress enable row level security;

-- Materials are open across all levels: any signed-in student may read any
-- published material. The academic level is a filter, never a lock.
--
-- Production already has `materials_read` (active rows + admins) and
-- `materials_admin` (admins). RLS is additive, so creating wider duplicates
-- here would only loosen production access for no gain. Keep the production
-- policies as the live authority and add the rebuild policies only where they
-- do not already exist (clean installs, or a schema without them).
drop policy if exists "Published materials are readable by signed-in users"
  on public.academic_materials;
drop policy if exists "Admins read all materials" on public.academic_materials;
drop policy if exists "Admins manage materials" on public.academic_materials;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'academic_materials'
      and policyname in ('materials_read', 'materials_admin')
  ) then
    create policy "Published materials are readable by signed-in users"
    on public.academic_materials for select to authenticated
    using (status = 'published');

    create policy "Admins read all materials"
    on public.academic_materials for select to authenticated
    using (public.has_role((select auth.uid()), 'admin'));

    create policy "Admins manage materials"
    on public.academic_materials for all to authenticated
    using (public.has_role((select auth.uid()), 'admin'))
    with check (public.has_role((select auth.uid()), 'admin'));
  end if;
end
$$;

drop policy if exists "Signed-in users read material versions" on public.material_versions;
create policy "Signed-in users read material versions"
on public.material_versions for select to authenticated
using (exists (
  select 1 from public.academic_materials as material
  where material.id = material_versions.material_id
    and material.status = 'published'
));

drop policy if exists "Admins manage material versions" on public.material_versions;
create policy "Admins manage material versions"
on public.material_versions for all to authenticated
using (public.has_role((select auth.uid()), 'admin'))
with check (public.has_role((select auth.uid()), 'admin'));

drop policy if exists "Students manage their own bookmarks" on public.material_bookmarks;
create policy "Students manage their own bookmarks"
on public.material_bookmarks for all to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

drop policy if exists "Students manage their own reading progress"
  on public.material_reading_progress;
create policy "Students manage their own reading progress"
on public.material_reading_progress for all to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

-- ============================================================
-- 5) Grants
-- ============================================================
revoke all on public.material_versions from public, anon, authenticated;
grant select, insert, update, delete on public.material_versions to authenticated;

revoke all on public.material_bookmarks from public, anon, authenticated;
grant select, insert, update, delete on public.material_bookmarks to authenticated;

revoke all on public.material_reading_progress from public, anon, authenticated;
grant select, insert, update, delete on public.material_reading_progress to authenticated;

-- ============================================================
-- 6) Storage: widen academic-materials and remove the level lock
-- ============================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'academic-materials',
  'academic-materials',
  false,
  52428800,
  array[
    'application/pdf',
    'application/vnd.ms-powerpoint',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'text/plain', 'text/markdown', 'text/csv', 'application/json',
    'image/jpeg', 'image/png', 'image/webp', 'image/gif',
    'video/mp4', 'audio/mpeg'
  ]
)
on conflict (id) do update
set name = excluded.name,
    public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

-- Replace the level-restricted read policy from 20261113153216.
drop policy if exists "Students and admins can read academic materials" on storage.objects;
create policy "Students and admins can read academic materials"
on storage.objects for select to authenticated
using (
  bucket_id = 'academic-materials'
  and (
    public.has_role((select auth.uid()), 'admin')
    or exists (
      select 1
      from public.academic_materials as material
      where material.object_path = storage.objects.name
        and material.status = 'published'
    )
  )
);

drop policy if exists "Admins can update academic materials" on storage.objects;
create policy "Admins can update academic materials"
on storage.objects for update to authenticated
using (
  bucket_id = 'academic-materials'
  and public.has_role((select auth.uid()), 'admin')
)
with check (
  bucket_id = 'academic-materials'
  and public.has_role((select auth.uid()), 'admin')
);

commit;
