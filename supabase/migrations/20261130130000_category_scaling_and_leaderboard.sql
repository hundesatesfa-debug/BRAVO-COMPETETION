do $$
declare
  level_constraint text;
begin
  for level_constraint in
    select conname
    from pg_constraint
    where conrelid = 'public.academic_levels'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) like '%grade_12%'
  loop
    execute format('alter table public.academic_levels drop constraint %I', level_constraint);
  end loop;
end $$;

alter table public.academic_levels
  drop constraint if exists academic_levels_id_check;

alter table public.academic_levels
  add constraint academic_levels_id_check
  check (id in ('grade_9', 'grade_10', 'grade_11', 'grade_12', 'freshman'));

update public.academic_levels set sort_order = sort_order + 100;

-- track_id is added by the later learning-tracks migration. Set it when the
-- column already exists so replaying this file does not violate
-- academic_levels_track_id_not_null.
do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'academic_levels'
      and column_name = 'track_id'
  ) then
    execute $sql$
      insert into public.academic_levels (id, name, sort_order, track_id)
      values
        ('grade_9', 'Grade 9', 1, 'high_school'),
        ('grade_10', 'Grade 10', 2, 'high_school'),
        ('grade_11', 'Grade 11', 3, 'high_school'),
        ('grade_12', 'Grade 12', 4, 'high_school'),
        ('freshman', 'University Freshman', 5, 'university')
      on conflict (id) do update
      set name = excluded.name,
          sort_order = excluded.sort_order,
          track_id = excluded.track_id
    $sql$;
  else
    insert into public.academic_levels (id, name, sort_order)
    values
      ('grade_9', 'Grade 9', 1),
      ('grade_10', 'Grade 10', 2),
      ('grade_11', 'Grade 11', 3),
      ('grade_12', 'Grade 12', 4),
      ('freshman', 'University Freshman', 5)
    on conflict (id) do update
    set name = excluded.name, sort_order = excluded.sort_order;
  end if;
end
$$;

-- Parameter names match the production definition exactly. CREATE OR REPLACE
-- cannot rename an input parameter of an existing function, and production
-- already has has_role(_user_id uuid, _role text).
create or replace function public.has_role(_user_id uuid, _role text)
returns boolean
language sql
stable
security invoker
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.user_roles
    where user_id = _user_id and role::text = _role
  );
$$;

revoke all on function public.has_role(uuid, text) from public, anon;
grant execute on function public.has_role(uuid, text) to authenticated;

create table if not exists public.universities (
  id uuid primary key default gen_random_uuid(),
  name text not null unique check (char_length(trim(name)) between 2 and 150),
  code text unique check (code is null or char_length(trim(code)) between 2 and 30),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

insert into public.universities (name, active)
select name, true
from unnest(array[
  'Addis Ababa University',
  'Jimma University',
  'University of Gondar',
  'Hawassa University',
  'Debre Berhan University',
  'Haramaya University',
  'Mekelle University',
  'Ambo University',
  'Arsi University',
  'Assosa University',
  'Aksum University',
  'Dilla University',
  'Dire Dawa University',
  'Debre Markos University',
  'Kotebe Education University',
  'Jigjiga University',
  'Semera University',
  'Wolaita Sodo University',
  'Wolkite University',
  'Adigrat University',
  'Bonga University',
  'Bule Hora University',
  'Injibara University',
  'Debre Tabor University',
  'Dembi Dolo University',
  'Gambella University',
  'Jinka University',
  'Kebri Dehar University',
  'Madda Walabu University',
  'Mekdela Amba University',
  'Mattu University',
  'Mizan-Tepi University',
  'Oda Bultum University',
  'Raya University',
  'Wachamo University',
  'Woldia University',
  'Selale University',
  'Borena University',
  'Debark University',
  'Arba Minch University',
  'Warabe University',
  'Wollega University',
  'Wollo University',
  'Bahir Dar University',
  'Oromia State University',
  'Ethiopian Police University'
]::text[]) as name
on conflict (name) do update set active = true;

alter table public.universities enable row level security;

drop policy if exists "Active universities are readable by everyone" on public.universities;
create policy "Active universities are readable by everyone"
on public.universities for select
to anon, authenticated
using (active);

drop policy if exists "Admins can manage universities" on public.universities;
create policy "Admins can manage universities"
on public.universities for all
to authenticated
using ((select public.has_role((select auth.uid()), 'admin')))
with check ((select public.has_role((select auth.uid()), 'admin')));

revoke all on public.universities from public, anon, authenticated;
grant select on public.universities to anon, authenticated;
grant insert, update, delete on public.universities to authenticated;

alter table public.profiles
  add column if not exists academic_level_id text references public.academic_levels(id),
  add column if not exists stream_id text references public.streams(id),
  add column if not exists account_status text not null default 'active',
  add column if not exists account_status_note text;

update public.profiles
set academic_level_id = case academic_level
      when 'Grade 9' then 'grade_9'
      when 'Grade 10' then 'grade_10'
      when 'Grade 11' then 'grade_11'
      when 'Grade 12' then 'grade_12'
      when 'Freshman' then 'freshman'
      when 'University Freshman' then 'freshman'
      else lower(replace(academic_level, ' ', '_'))
    end
where academic_level_id is null
  and academic_level in (
    'grade_9', 'grade_10', 'grade_11', 'grade_12', 'freshman',
    'Grade 9', 'Grade 10', 'Grade 11', 'Grade 12', 'Freshman', 'University Freshman'
  );

update public.profiles
set stream_id = case stream
      when 'Natural Science' then 'natural_science'
      when 'Social Science' then 'social_science'
      else lower(replace(stream, ' ', '_'))
    end
where stream_id is null
  and stream in ('natural_science', 'social_science', 'Natural Science', 'Social Science');

alter table public.courses add column if not exists university_id uuid references public.universities(id) on delete set null;
alter table public.competitions add column if not exists university_id uuid references public.universities(id) on delete set null;
create index if not exists courses_university_active_idx on public.courses (university_id, active);
create index if not exists competitions_category_idx on public.competitions (academic_level, stream, university_id, status);

alter table public.payments
  add column if not exists receipt_object_path text,
  add column if not exists receipt_mime_type text,
  add column if not exists receipt_size_bytes bigint;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  requested_name text := trim(coalesce(new.raw_user_meta_data ->> 'full_name', ''));
  requested_level text := coalesce(nullif(trim(new.raw_user_meta_data ->> 'academic_level'), ''), 'freshman');
  requested_stream text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'stream', '')), '');
  requested_phone text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'phone_number', new.phone, '')), '');
  requested_cbe_account text := trim(coalesce(new.raw_user_meta_data ->> 'cbe_account_number', ''));
  requested_school text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'school_name', '')), '');
  requested_university text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'university', '')), '');
  requested_department text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'department', '')), '');
  requested_year_text text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'academic_year', '')), '');
  requested_student_id text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'student_id', '')), '');
  requested_year smallint;
begin
  if char_length(requested_name) not between 1 and 100 then
    raise exception 'Please enter a valid full name.';
  end if;

  if requested_level not in ('grade_9', 'grade_10', 'grade_11', 'grade_12', 'freshman') then
    raise exception 'Please select a valid academic level.';
  end if;

  if requested_stream is not null and requested_stream not in ('natural_science', 'social_science') then
    raise exception 'Please select a valid academic stream.';
  end if;

  if requested_level = 'freshman' then
    requested_school := null;
    if requested_university is null then
      raise exception 'Please select your university.';
    end if;
    if not exists (
      select 1 from public.universities
      where name = requested_university and active
    ) then
      raise exception 'Please select a registered university.';
    end if;
  else
    requested_university := null;
    requested_department := null;
    if requested_school is null or char_length(requested_school) not between 2 and 150 then
      raise exception 'Please enter a valid school name.';
    end if;
  end if;

  if requested_department is not null and char_length(requested_department) not between 2 and 120 then
    raise exception 'Please enter a valid department.';
  end if;

  if requested_year_text is not null and requested_year_text !~ '^[1-8]$' then
    raise exception 'Academic year must be between 1 and 8.';
  end if;

  if requested_year_text is not null then
    requested_year := requested_year_text::smallint;
  end if;

  if requested_student_id is not null and char_length(requested_student_id) not between 1 and 80 then
    raise exception 'Student ID must be 80 characters or fewer.';
  end if;

  if requested_phone is not null and requested_phone !~ '^\+251[79][0-9]{8}$' then
    raise exception 'Please enter a valid Ethiopian mobile number.';
  end if;

  if requested_cbe_account !~ '^[0-9]{13}$' then
    raise exception 'Please enter a valid 13-digit CBE account number.';
  end if;

  insert into public.profiles (
    id, full_name, academic_level, academic_level_id, stream, stream_id,
    phone, cbe_account_number, school_name, university, department,
    academic_year, student_id
  )
  values (
    new.id, requested_name, requested_level, requested_level, requested_stream, requested_stream,
    requested_phone, requested_cbe_account, requested_school, requested_university, requested_department,
    requested_year, requested_student_id
  );

  insert into public.user_roles (user_id, role)
  values (new.id, 'student');

  return new;
end;
$$;

drop policy if exists "Signed-in users can read published competitions and admins can read all" on public.competitions;
create policy "Signed-in users can read published competitions and admins can read all"
on public.competitions for select
to authenticated
using (status not in ('draft', 'cancelled') or (select public.has_role((select auth.uid()), 'admin')));

drop policy if exists "Users can register for competitions in their category" on public.competition_registrations;
create policy "Users can register for competitions in their category"
on public.competition_registrations for insert
to authenticated
with check (
  user_id = (select auth.uid())
  and exists (
    select 1
    from public.competitions as competition
    join public.profiles as profile on profile.id = (select auth.uid())
    where competition.id = competition_id
      and competition.status = 'registration_open'
      and (competition.academic_level is null or competition.academic_level = coalesce(profile.academic_level_id, profile.academic_level))
      and (competition.stream is null or competition.stream = coalesce(profile.stream_id, profile.stream))
      and (
        competition.university_id is null
        or competition.university_id = (
          select university.id from public.universities as university where university.name = profile.university limit 1
        )
      )
  )
);

do $$
begin
  if to_regclass('public.academic_materials') is not null then
    drop policy if exists "Authenticated users can read active academic materials" on public.academic_materials;
    create policy "Authenticated users can read active academic materials"
    on public.academic_materials for select
    to authenticated
    using (active);
  end if;
end $$;

drop policy if exists "Students and admins can read academic materials" on storage.objects;
create policy "Students and admins can read academic materials"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'academic-materials'
  and (
    (select public.has_role((select auth.uid()), 'admin'))
    or exists (
      select 1
      from public.academic_materials as material
      where material.object_path = storage.objects.name and material.active
    )
  )
);

create or replace function public.get_competition_leaderboard(p_competition_id uuid)
returns table (
  rank bigint,
  user_id uuid,
  student_name text,
  final_score numeric,
  is_winner boolean,
  reward_amount_etb numeric
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then
    return;
  end if;

  if to_regclass('public.competition_results') is null then
    return;
  end if;

  if not exists (
    select 1
    from public.competitions
    where id = p_competition_id and status not in ('draft', 'cancelled')
  ) then
    return;
  end if;

  return query execute format($query$
    select
      dense_rank() over (order by result.final_score desc) as rank,
      result.user_id,
      coalesce(profile.full_name, 'Learner') as student_name,
      result.final_score,
      coalesce(result.is_winner, false) as is_winner,
      coalesce(result.reward_amount_etb, 0) as reward_amount_etb
    from public.competition_results as result
    left join public.profiles as profile on profile.id = result.user_id
    where result.competition_id = $1
    order by result.final_score desc
  $query$) using p_competition_id;
end;
$$;

revoke all on function public.get_competition_leaderboard(uuid) from public, anon;
grant execute on function public.get_competition_leaderboard(uuid) to authenticated;

notify pgrst, 'reload schema';
