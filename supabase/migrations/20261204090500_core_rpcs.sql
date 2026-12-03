-- BR@VO rebuild — migration 6 of 7
-- Core RPCs: level-change review, material feed and reader, free exams with
-- server deadlines, competition feed and the results publication gate,
-- targeted notifications, and the offline content manifest.
--
-- All functions are SECURITY DEFINER with an empty search_path and re-check
-- auth.uid() and the admin role. Execute is granted to authenticated only.
--
-- Note: a few functions replace deployed definitions that are not in this
-- repository. Run docs/sql/00_live_schema_audit.sql first and keep a copy of
-- the current definitions before applying.

begin;

-- ============================================================
-- 0) Helpers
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
-- 1) Academic level change requests
-- ============================================================
create or replace function public.request_academic_level_change(
  p_requested_level text,
  p_requested_stream text default null,
  p_requested_university text default null,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_profile public.profiles%rowtype;
  v_requested text := public.normalize_level(p_requested_level);
  v_requested_stream text := public.normalize_stream(p_requested_stream);
  v_current_level text;
  v_current_stream text;
  v_request public.academic_level_change_requests%rowtype;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  select * into v_profile from public.profiles where id = v_user;

  if not found then
    raise exception using errcode = 'P0002', message = 'Profile not found.';
  end if;

  if v_profile.account_status = 'suspended' then
    raise exception using errcode = '42501', message = 'Suspended accounts cannot request a level change.';
  end if;

  if v_requested is null or not exists (
    select 1 from public.academic_levels
    where public.normalize_level(name) = v_requested
  ) then
    raise exception using errcode = '22023', message = 'Select a valid academic level.';
  end if;

  v_current_level := public.level_code_for_user(v_user);
  v_current_stream := public.stream_code_for_user(v_user);

  if v_requested = v_current_level then
    raise exception using errcode = '22023', message = 'That is already your academic level.';
  end if;

  if v_requested_stream is not null and not exists (
    select 1 from public.streams
    where public.normalize_stream(name) = v_requested_stream
  ) then
    raise exception using errcode = '22023', message = 'Select a valid academic stream.';
  end if;

  if exists (
    select 1 from public.academic_level_change_requests
    where user_id = v_user and status = 'pending'
  ) then
    raise exception using errcode = '23505', message = 'You already have a pending level change request.';
  end if;

  insert into public.academic_level_change_requests (
    user_id, current_level, requested_level,
    current_stream, requested_stream,
    current_university, requested_university, reason
  )
  values (
    v_user,
    v_current_level,
    v_requested,
    v_current_stream,
    v_requested_stream,
    v_profile.university,
    nullif(trim(coalesce(p_requested_university, '')), ''),
    nullif(trim(coalesce(p_reason, '')), '')
  )
  returning * into v_request;

  return jsonb_build_object(
    'id', v_request.id,
    'status', v_request.status,
    'current_level', v_request.current_level,
    'requested_level', v_request.requested_level,
    'created_at', v_request.created_at
  );
end;
$$;

create or replace function public.admin_review_academic_level_change(
  p_request_id uuid,
  p_decision text,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := (select auth.uid());
  v_request public.academic_level_change_requests%rowtype;
begin
  if not public.is_admin() then
    raise exception using errcode = '42501', message = 'Administrator access is required.';
  end if;

  if p_decision not in ('approved', 'rejected') then
    raise exception using errcode = '22023', message = 'Decision must be approved or rejected.';
  end if;

  select * into v_request
  from public.academic_level_change_requests
  where id = p_request_id
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Level change request not found.';
  end if;

  if v_request.status <> 'pending' then
    raise exception using errcode = '55000', message = 'This request has already been reviewed.';
  end if;

  update public.academic_level_change_requests
  set status = p_decision,
      reviewer_id = v_admin,
      review_note = nullif(trim(coalesce(p_note, '')), ''),
      reviewed_at = pg_catalog.now()
  where id = p_request_id;

  if p_decision = 'approved' then
    declare
      v_level_id text;
      v_stream_id text;
    begin
      select id::text into v_level_id
      from public.academic_levels
      where public.normalize_level(name) = v_request.requested_level
      order by id
      limit 1;

      if v_request.requested_stream is not null then
        select id::text into v_stream_id
        from public.streams
        where public.normalize_stream(name) = v_request.requested_stream
        order by id
        limit 1;
      end if;

      -- Production stores bigint ids; the clean schema stores text codes.
      -- Only write the columns that exist, so neither shape is corrupted.
      if exists (
        select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'profiles'
          and column_name = 'academic_level_id'
      ) then
        execute format(
          'update public.profiles
             set academic_level_id = %L,
                 stream_id = coalesce(%L, stream_id),
                 university = coalesce(%L, university),
                 onboarding_completed = true
           where id = %L',
          v_level_id,
          v_stream_id,
          v_request.requested_university,
          v_request.user_id
        );
      else
        execute format(
          'update public.profiles
             set academic_level = %L,
                 stream = coalesce(%L, stream),
                 university = coalesce(%L, university),
                 onboarding_completed = true,
                 updated_at = now()
           where id = %L',
          v_request.requested_level,
          v_request.requested_stream,
          v_request.requested_university,
          v_request.user_id
        );
      end if;
    end;
  end if;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (
    v_admin,
    'academic_level_change.' || p_decision,
    'academic_level_change_request',
    p_request_id,
    jsonb_build_object(
      'user_id', v_request.user_id,
      'current_level', v_request.current_level,
      'requested_level', v_request.requested_level,
      'decision', p_decision,
      'note', p_note
    )
  );

  return jsonb_build_object(
    'id', p_request_id,
    'status', p_decision,
    'user_id', v_request.user_id,
    'requested_level', v_request.requested_level
  );
end;
$$;

-- ============================================================
-- 2) Materials feed and reader
-- ============================================================
create or replace function public.get_material_feed(
  p_level text default null,
  p_subject uuid default null,
  p_course uuid default null,
  p_topic uuid default null,
  p_type text default null,
  p_search text default null,
  p_limit integer default 24,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_limit integer := least(greatest(coalesce(p_limit, 24), 1), 100);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_level text := public.normalize_level(p_level);
  v_total bigint;
  v_items jsonb;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  select count(*)
  into v_total
  from public.academic_materials as material
  left join public.courses as course on course.id = material.course_id
  left join public.academic_levels as course_level on course_level.id = course.academic_level
  where material.status = 'published'
    and material.active
    and (v_level is null or public.normalize_level(coalesce(material.academic_level, course_level.name)) = v_level)
    and (p_subject is null or coalesce(material.subject_id, course.subject_id) = p_subject)
    and (p_course is null or material.course_id = p_course)
    and (p_topic is null or material.topic_id = p_topic)
    and (p_type is null or material.material_type = p_type)
    and (
      p_search is null
      or material.title ilike '%' || p_search || '%'
      or coalesce(material.description, '') ilike '%' || p_search || '%'
    );

  select coalesce(jsonb_agg(to_jsonb(feed_row) order by feed_row.created_at desc), '[]'::jsonb)
  into v_items
  from (
    select
      material.id,
      material.title,
      material.description,
      material.material_type,
      material.mime_type,
      material.size_bytes,
      material.object_path,
      material.body_text,
      material.academic_level,
      material.university_id,
      material.subject_id,
      material.course_id,
      material.topic_id,
      material.version,
      material.checksum,
      material.download_allowed,
      material.language,
      material.published_at,
      material.created_at,
      material.updated_at,
      course.title as course_title,
      subject.name as subject_name,
      topic.title as topic_title,
      coalesce(progress.page, 1) as my_page,
      coalesce(progress.percent, 0) as my_percent,
      progress.last_read_at as my_last_read_at
    from public.academic_materials as material
    left join public.courses as course on course.id = material.course_id
    left join public.academic_levels as course_level on course_level.id = course.academic_level
    left join public.subjects as subject on subject.id = coalesce(material.subject_id, course.subject_id)
    left join public.academic_topics as topic on topic.id = material.topic_id
    left join public.material_reading_progress as progress
      on progress.material_id = material.id and progress.user_id = v_user
    where material.status = 'published'
      and material.active
      and (v_level is null or public.normalize_level(coalesce(material.academic_level, course_level.name)) = v_level)
      and (p_subject is null or coalesce(material.subject_id, course.subject_id) = p_subject)
      and (p_course is null or material.course_id = p_course)
      and (p_topic is null or material.topic_id = p_topic)
      and (p_type is null or material.material_type = p_type)
      and (
        p_search is null
        or material.title ilike '%' || p_search || '%'
        or coalesce(material.description, '') ilike '%' || p_search || '%'
      )
    order by material.created_at desc
    limit v_limit offset v_offset
  ) as feed_row;

  return jsonb_build_object('items', v_items, 'total', v_total, 'limit', v_limit, 'offset', v_offset);
end;
$$;

create or replace function public.upsert_reading_progress(
  p_material_id uuid,
  p_page integer default 1,
  p_percent numeric default 0
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  if not exists (
    select 1 from public.academic_materials
    where id = p_material_id and status = 'published' and active
  ) then
    raise exception using errcode = 'P0002', message = 'Material not found.';
  end if;

  insert into public.material_reading_progress (user_id, material_id, page, percent, last_read_at)
  values (v_user, p_material_id, greatest(coalesce(p_page, 1), 1), least(greatest(coalesce(p_percent, 0), 0), 100), pg_catalog.now())
  on conflict (user_id, material_id) do update
  set page = excluded.page,
      percent = excluded.percent,
      last_read_at = excluded.last_read_at;

  return jsonb_build_object(
    'material_id', p_material_id,
    'page', greatest(coalesce(p_page, 1), 1),
    'percent', least(greatest(coalesce(p_percent, 0), 0), 100)
  );
end;
$$;

create or replace function public.toggle_material_bookmark(
  p_material_id uuid,
  p_page integer default 1,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_page integer := greatest(coalesce(p_page, 1), 1);
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  if not exists (
    select 1 from public.academic_materials
    where id = p_material_id and status = 'published' and active
  ) then
    raise exception using errcode = 'P0002', message = 'Material not found.';
  end if;

  if exists (
    select 1 from public.material_bookmarks
    where user_id = v_user and material_id = p_material_id and page = v_page
  ) then
    delete from public.material_bookmarks
    where user_id = v_user and material_id = p_material_id and page = v_page;
    return jsonb_build_object('bookmarked', false, 'material_id', p_material_id, 'page', v_page);
  end if;

  insert into public.material_bookmarks (user_id, material_id, page, note)
  values (v_user, p_material_id, v_page, nullif(trim(coalesce(p_note, '')), ''))
  on conflict (user_id, material_id, page) do update
  set note = excluded.note;

  return jsonb_build_object('bookmarked', true, 'material_id', p_material_id, 'page', v_page);
end;
$$;

-- ============================================================
-- 3) Free examinations
-- ============================================================
create or replace function public.get_free_exam_feed()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_items jsonb;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  if exists (
    select 1 from public.profiles
    where id = v_user and account_status = 'suspended'
  ) then
    raise exception using errcode = '42501', message = 'Suspended accounts cannot access examinations.';
  end if;

  select coalesce(jsonb_agg(to_jsonb(feed_row) order by feed_row.opens_at desc nulls last), '[]'::jsonb)
  into v_items
  from (
    select
      exam.id,
      exam.id as schedule_id,
      exam.title,
      exam.description,
      exam.instructions,
      exam.access_type,
      exam.exam_type,
      exam.academic_level,
      exam.subject_id,
      exam.course_id,
      exam.question_count,
      exam.seconds_per_question,
      exam.attempt_limit,
      exam.pass_mark,
      exam.opens_at,
      exam.closes_at,
      exam.status,
      exam.show_results_immediately,
      university.name as university_name,
      (
        select count(*)
        from public.examination_sessions as session
        where session.examination_id = exam.id
          and session.user_id = v_user
          and session.status in ('submitted', 'expired')
      ) as my_attempts,
      (
        select max(session.score)
        from public.examination_sessions as session
        where session.examination_id = exam.id
          and session.user_id = v_user
          and session.status = 'submitted'
      ) as best_score,
      (
        select session.id
        from public.examination_sessions as session
        where session.examination_id = exam.id
          and session.user_id = v_user
          and session.status = 'in_progress'
        order by session.started_at desc
        limit 1
      ) as session_id,
      (
        select session.status
        from public.examination_sessions as session
        where session.examination_id = exam.id
          and session.user_id = v_user
          and session.status = 'in_progress'
        order by session.started_at desc
        limit 1
      ) as session_status
    from public.examinations as exam
    left join public.universities as university on university.id = exam.university_id
    where exam.access_type = 'free'
      and exam.published_at is not null
      and exam.status in ('scheduled', 'open')
  ) as feed_row;

  return jsonb_build_object('items', v_items, 'exams', v_items);
end;
$$;

create or replace function public.start_free_examination(p_examination_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_now timestamptz := pg_catalog.now();
  v_exam public.examinations%rowtype;
  v_session public.examination_sessions%rowtype;
  v_attempts integer;
  v_attempt_number smallint;
  v_selected uuid[];
  v_total integer;
  v_deadline timestamptz;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required to start an examination.';
  end if;

  if exists (
    select 1 from public.profiles
    where id = v_user and account_status = 'suspended'
  ) then
    raise exception using errcode = '42501', message = 'Suspended accounts cannot start examinations.';
  end if;

  select * into v_exam
  from public.examinations
  where id = p_examination_id
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Examination not found.';
  end if;

  if v_exam.access_type <> 'free' then
    raise exception using errcode = '55000', message = 'This examination is not a free examination.';
  end if;

  if v_exam.status not in ('scheduled', 'open') or v_exam.published_at is null then
    raise exception using errcode = '55000', message = 'This examination is not open.';
  end if;

  if v_exam.opens_at is not null and v_now < v_exam.opens_at then
    raise exception using errcode = '55000', message = 'This examination has not opened yet.';
  end if;

  if v_exam.closes_at is not null and v_now > v_exam.closes_at then
    raise exception using errcode = '55000', message = 'This examination has closed.';
  end if;

  -- Reopening returns the same session and the same server deadline.
  select * into v_session
  from public.examination_sessions
  where examination_id = p_examination_id
    and user_id = v_user
    and status = 'in_progress'
  order by started_at desc
  limit 1;

  if found then
    return jsonb_build_object(
      'session_id', v_session.id,
      'status', v_session.status,
      'started_at', v_session.started_at,
      'deadline_at', v_session.deadline_at,
      'attempt_number', v_session.attempt_number,
      'resumed', true
    );
  end if;

  select count(*)
  into v_attempts
  from public.examination_sessions
  where examination_id = p_examination_id
    and user_id = v_user
    and status in ('submitted', 'expired');

  if v_attempts >= v_exam.attempt_limit then
    raise exception using errcode = '55000', message = 'No attempts remaining for this examination.';
  end if;

  v_attempt_number := (v_attempts + 1)::smallint;

  if exists (
    select 1 from public.examination_question_links where examination_id = p_examination_id
  ) then
    select array_agg(question_id order by position)
    into v_selected
    from public.examination_question_links
    where examination_id = p_examination_id;
  else
    select array_agg(picked.id)
    into v_selected
    from (
      select question.id
      from public.question_bank as question
      where question.active
        and (
          (v_exam.course_id is not null and question.course_id = v_exam.course_id)
          or (v_exam.subject_id is not null and question.subject_id = v_exam.subject_id)
          or (v_exam.academic_level is not null and question.level_id = v_exam.academic_level)
        )
      order by random()
      limit v_exam.question_count
    ) as picked;
  end if;

  v_total := coalesce(array_length(v_selected, 1), 0);

  if v_total = 0 then
    raise exception using errcode = '55000', message = 'No questions are available for this examination.';
  end if;

  v_deadline := v_now + make_interval(secs => v_total * v_exam.seconds_per_question);

  if v_exam.closes_at is not null and v_deadline > v_exam.closes_at then
    v_deadline := v_exam.closes_at;
  end if;

  insert into public.examination_sessions (
    examination_id, registration_id, user_id, status,
    started_at, deadline_at, total_questions, attempt_number,
    access_type, last_heartbeat_at
  )
  values (
    p_examination_id, null, v_user, 'in_progress',
    v_now, v_deadline, v_total, v_attempt_number,
    'free', v_now
  )
  returning * into v_session;

  insert into public.examination_questions (
    session_id, position, question_id, prompt_snapshot, choices_snapshot,
    correct_choice_id, question_type, points, correct_choice_ids
  )
  select
    v_session.id,
    picked.ord,
    question.id,
    question.prompt,
    question.choices,
    coalesce(question.correct_choice_id, (question.correct_choice_ids)[1]),
    question.question_type,
    coalesce(link.points, question.points),
    question.correct_choice_ids
  from unnest(v_selected) with ordinality as picked(id, ord)
  join public.question_bank as question on question.id = picked.id
  left join public.examination_question_links as link
    on link.examination_id = p_examination_id
   and link.question_id = question.id;

  return jsonb_build_object(
    'session_id', v_session.id,
    'status', v_session.status,
    'started_at', v_session.started_at,
    'deadline_at', v_session.deadline_at,
    'attempt_number', v_session.attempt_number,
    'total_questions', v_session.total_questions,
    'resumed', false
  );
end;
$$;

-- Grades a session from its persisted answers. Internal helper.
create or replace function public.grade_session(p_session_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_total integer;
  v_correct integer;
begin
  with graded as (
    select
      answer.session_id,
      answer.position,
      question.points,
      (
        coalesce(answer.selected_choice_id = question.correct_choice_id, false)
        or (
          question.question_type = 'multi_select'
          and answer.answer_payload is not null
          and (
            select coalesce(array_agg(value order by value), '{}'::text[])
            from jsonb_array_elements_text(
              coalesce(answer.answer_payload -> 'choices', '[]'::jsonb)
            ) as value
          ) = (
            select coalesce(array_agg(value order by value), '{}'::text[])
            from unnest(coalesce(question.correct_choice_ids, '{}'::text[])) as value
          )
        )
      ) as is_correct
    from public.examination_answers as answer
    join public.examination_questions as question
      on question.session_id = answer.session_id
     and question.position = answer.position
    where answer.session_id = p_session_id
  )
  update public.examination_answers as answer
  set is_correct = graded.is_correct,
      awarded_points = case when graded.is_correct then graded.points else 0 end
  from graded
  where answer.session_id = graded.session_id
    and answer.position = graded.position;

  select total_questions into v_total
  from public.examination_sessions
  where id = p_session_id;

  select count(*) into v_correct
  from public.examination_answers
  where session_id = p_session_id and is_correct;

  update public.examination_sessions
  set correct_count = v_correct,
      score = round(v_correct * 100.0 / greatest(coalesce(v_total, 1), 1), 2)
  where id = p_session_id;
end;
$$;

create or replace function public.get_exam_attempt(p_session_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_now timestamptz := pg_catalog.now();
  v_session public.examination_sessions%rowtype;
  v_exam public.examinations%rowtype;
  v_grace integer;
  v_show boolean;
  v_questions jsonb;
  v_remaining integer;
  v_score numeric(5,2);
  v_correct integer;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  select * into v_session
  from public.examination_sessions
  where id = p_session_id and user_id = v_user
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Examination session not found.';
  end if;

  select * into v_exam from public.examinations where id = v_session.examination_id;
  v_grace := coalesce(v_exam.reconnect_grace_seconds, 180);

  if v_session.status = 'in_progress'
     and v_now > v_session.deadline_at + make_interval(secs => v_grace) then
    perform public.grade_session(v_session.id);
    update public.examination_sessions
    set status = 'expired',
        submitted_at = v_now,
        submitted_reason = 'deadline',
        expired_at = v_now
    where id = v_session.id;
    v_session.status := 'expired';
  end if;

  select score, correct_count into v_score, v_correct
  from public.examination_sessions where id = v_session.id;

  v_show := (v_session.status = 'submitted' and coalesce(v_exam.show_results_immediately, true));

  select coalesce(jsonb_agg(to_jsonb(question_row) order by question_row.position), '[]'::jsonb)
  into v_questions
  from (
    select
      question.position,
      question.prompt_snapshot as prompt,
      question.choices_snapshot as choices,
      question.question_type,
      question.points,
      answer.selected_choice_id,
      answer.answer_payload,
      case when v_show then answer.is_correct else null end as is_correct,
      case when v_show then question.correct_choice_id else null end as correct_choice_id,
      case when v_show then question.correct_choice_ids else null end as correct_choice_ids,
      case when v_show then bank.explanation else null end as explanation
    from public.examination_questions as question
    left join public.examination_answers as answer
      on answer.session_id = question.session_id and answer.position = question.position
    left join public.question_bank as bank on bank.id = question.question_id
    where question.session_id = v_session.id
  ) as question_row;

  v_remaining := greatest(
    0,
    floor(extract(epoch from (v_session.deadline_at - v_now)))::integer
  );

  return jsonb_build_object(
    'session_id', v_session.id,
    'examination_id', v_session.examination_id,
    'exam_title', v_exam.title,
    'status', v_session.status,
    'started_at', v_session.started_at,
    'deadline_at', v_session.deadline_at,
    'remaining_seconds', case when v_session.status = 'in_progress' then v_remaining else 0 end,
    'total_questions', v_session.total_questions,
    'score', v_score,
    'correct_count', v_correct,
    'attempt_number', v_session.attempt_number,
    'show_results', v_show,
    'questions', v_questions
  );
end;
$$;

create or replace function public.save_exam_answer(
  p_session_id uuid,
  p_position smallint,
  p_selected_choice_id text default null,
  p_answer_payload jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_now timestamptz := pg_catalog.now();
  v_session public.examination_sessions%rowtype;
  v_grace integer;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  select * into v_session
  from public.examination_sessions
  where id = p_session_id and user_id = v_user
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Examination session not found.';
  end if;

  if v_session.status <> 'in_progress' then
    raise exception using errcode = '55000', message = 'This session is no longer accepting answers.';
  end if;

  select coalesce(reconnect_grace_seconds, 180) into v_grace
  from public.examinations where id = v_session.examination_id;

  if v_now > v_session.deadline_at + make_interval(secs => v_grace) then
    raise exception using errcode = '55000', message = 'The examination deadline has passed.';
  end if;

  if not exists (
    select 1 from public.examination_questions
    where session_id = p_session_id and position = p_position
  ) then
    raise exception using errcode = '22023', message = 'That question does not belong to this session.';
  end if;

  insert into public.examination_answers (
    session_id, position, selected_choice_id, answer_payload, answered_at
  )
  values (p_session_id, p_position, p_selected_choice_id, p_answer_payload, v_now)
  on conflict (session_id, position) do update
  set selected_choice_id = excluded.selected_choice_id,
      answer_payload = excluded.answer_payload,
      answered_at = excluded.answered_at;

  update public.examination_sessions
  set last_heartbeat_at = v_now
  where id = p_session_id;

  return jsonb_build_object(
    'saved', true,
    'session_id', p_session_id,
    'position', p_position,
    'answered_at', v_now
  );
end;
$$;

create or replace function public.submit_exam_attempt(p_session_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_now timestamptz := pg_catalog.now();
  v_session public.examination_sessions%rowtype;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  select * into v_session
  from public.examination_sessions
  where id = p_session_id and user_id = v_user
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Examination session not found.';
  end if;

  -- Idempotent: a second submission returns the stored result.
  if v_session.status in ('submitted', 'expired') then
    return jsonb_build_object(
      'session_id', v_session.id,
      'status', v_session.status,
      'score', v_session.score,
      'correct_count', v_session.correct_count,
      'total_questions', v_session.total_questions
    );
  end if;

  perform public.grade_session(v_session.id);

  update public.examination_sessions
  set status = 'submitted',
      submitted_at = v_now,
      submitted_reason = 'student'
  where id = v_session.id
  returning * into v_session;

  return jsonb_build_object(
    'session_id', v_session.id,
    'status', v_session.status,
    'score', v_session.score,
    'correct_count', v_session.correct_count,
    'total_questions', v_session.total_questions
  );
end;
$$;

-- ============================================================
-- 4) Competitions
-- ============================================================
drop function if exists public.get_competition_feed();

create or replace function public.get_competition_feed(p_level text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_admin boolean := public.is_admin();
  v_level text;
  v_items jsonb;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  if exists (
    select 1 from public.profiles
    where id = v_user and account_status = 'suspended'
  ) then
    raise exception using errcode = '42501', message = 'Suspended accounts cannot access competitions.';
  end if;

  -- Students only ever see their own level. Admins may inspect another level.
  v_level := case
    when v_admin then public.normalize_level(p_level)
    else public.current_level()
  end;

  select coalesce(jsonb_agg(to_jsonb(feed_row) order by feed_row.starts_at asc nulls last), '[]'::jsonb)
  into v_items
  from (
    select
      competition.id,
      competition.title,
      competition.description,
      competition.program_type,
      competition.competition_type,
      competition.academic_level,
      competition.stream,
      competition.entry_fee_etb,
      competition.prize_pool_etb,
      competition.prize_description,
      competition.instructions,
      competition.registration_opens_at,
      competition.registration_deadline,
      competition.starts_at,
      competition.ends_at,
      competition.status,
      competition.results_status,
      competition.participant_limit,
      competition.minimum_participants,
      competition.university_id,
      university.name as university_name,
      registration.id as registration_id,
      registration.status as registration_status,
      case
        when registration.id is null then null
        else jsonb_build_object('id', registration.id, 'status', registration.status)
      end as registration
    from public.competitions as competition
    left join public.competition_registrations as registration
      on registration.competition_id = competition.id
     and registration.user_id = v_user
    left join public.universities as university on university.id = competition.university_id
    where competition.status not in ('draft', 'cancelled', 'archived')
      and (
        v_admin
        or public.normalize_level(competition.academic_level) = v_level
      )
  ) as feed_row;

  return jsonb_build_object('competitions', v_items, 'items', v_items, 'level', v_level);
end;
$$;

drop function if exists public.get_competition_leaderboard(uuid);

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
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_admin boolean := public.is_admin();
  v_competition public.competitions%rowtype;
begin
  if v_user is null then
    return;
  end if;

  select * into v_competition
  from public.competitions
  where id = p_competition_id;

  if not found then
    return;
  end if;

  -- Students never see results before publication, and never see another
  -- level's competition.
  if not v_admin then
    if v_competition.results_status not in ('published', 'corrected') then
      return;
    end if;

    if public.normalize_level(v_competition.academic_level) is distinct from public.current_level() then
      return;
    end if;
  end if;

  return query
  select
    dense_rank() over (order by result.final_score desc) as rank,
    result.user_id,
    coalesce(profile.full_name, 'Learner') as student_name,
    result.final_score,
    coalesce(result.is_winner, false) as is_winner,
    coalesce(result.reward_amount_etb, 0) as reward_amount_etb
  from public.competition_results as result
  left join public.profiles as profile on profile.id = result.user_id
  where result.competition_id = p_competition_id
  order by result.final_score desc, result.user_id;
end;
$$;

drop function if exists public.finalize_competition_results(uuid);

create or replace function public.finalize_competition_results(p_competition_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := (select auth.uid());
  v_now timestamptz := pg_catalog.now();
  v_competition public.competitions%rowtype;
  v_snapshot_id uuid;
  v_eligible integer;
  v_gross numeric(12,2);
  v_reward_pool numeric(12,2);
  v_platform numeric(12,2);
  v_results integer;
begin
  if not public.is_admin() then
    raise exception using errcode = '42501', message = 'Administrator access is required.';
  end if;

  select * into v_competition
  from public.competitions
  where id = p_competition_id
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Competition not found.';
  end if;

  if exists (select 1 from public.payouts where competition_id = p_competition_id) then
    raise exception using errcode = '55000', message = 'Results cannot be recalculated after payouts exist.';
  end if;

  select count(*) into v_eligible
  from public.competition_registrations
  where competition_id = p_competition_id and status = 'eligible';

  if v_eligible = 0 then
    raise exception using errcode = '55000', message = 'There are no eligible participants.';
  end if;

  select coalesce(sum(amount_etb), 0) into v_gross
  from public.payments
  where competition_id = p_competition_id and status = 'verified';

  v_reward_pool := round(v_gross * coalesce(v_competition.reward_share_pct, 75) / 100.0, 2);
  v_platform := v_gross - v_reward_pool;

  insert into public.competition_result_snapshots (
    competition_id, finalized_by, finalized_at, eligible_count,
    gross_revenue_etb, reward_pool_etb, platform_allocation_etb, rules_snapshot
  )
  values (
    p_competition_id, v_admin, v_now, v_eligible,
    v_gross, v_reward_pool, v_platform,
    jsonb_build_object(
      'program_type', v_competition.program_type,
      'entry_fee_etb', v_competition.entry_fee_etb,
      'reward_share_pct', v_competition.reward_share_pct,
      'winner_percent', v_competition.winner_percent,
      'calculated_at', v_now
    )
  )
  on conflict (competition_id) do update
  set finalized_by = excluded.finalized_by,
      finalized_at = excluded.finalized_at,
      eligible_count = excluded.eligible_count,
      gross_revenue_etb = excluded.gross_revenue_etb,
      reward_pool_etb = excluded.reward_pool_etb,
      platform_allocation_etb = excluded.platform_allocation_etb,
      rules_snapshot = excluded.rules_snapshot
  returning id into v_snapshot_id;

  delete from public.competition_results where competition_id = p_competition_id;

  insert into public.competition_results (
    snapshot_id, competition_id, user_id,
    exam_score, weekly_score, final_score,
    rank_number, is_winner, reward_amount_etb, finalized_at
  )
  select
    v_snapshot_id,
    p_competition_id,
    ranked.user_id,
    ranked.exam_score,
    ranked.exam_score,
    ranked.exam_score,
    ranked.rank_number,
    ranked.rank_number <= ranked.winner_count,
    case
      when ranked.rank_number <= ranked.winner_count
        then round(v_reward_pool / ranked.winner_count, 2)
      else 0
    end,
    v_now
  from (
    select
      scores.user_id,
      scores.exam_score,
      dense_rank() over (order by scores.exam_score desc) as rank_number,
      greatest(
        1,
        ceil(count(*) over () * coalesce(v_competition.winner_percent, 10) / 100.0)
      )::integer as winner_count
    from (
      select
        registration.user_id,
        coalesce(max(session.score), 0) as exam_score
      from public.competition_registrations as registration
      left join public.examination_sessions as session
        on session.user_id = registration.user_id
       and session.status = 'submitted'
       and session.examination_id in (
         select examination.id
         from public.examinations as examination
         where examination.competition_id = p_competition_id
       )
      where registration.competition_id = p_competition_id
        and registration.status = 'eligible'
      group by registration.user_id
    ) as scores
  ) as ranked;

  select count(*) into v_results
  from public.competition_results
  where competition_id = p_competition_id;

  update public.competitions
  set results_status = 'calculated',
      results_calculated_at = v_now,
      results_reviewed_at = null,
      results_review_note = null,
      version = version + 1
  where id = p_competition_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (
    v_admin, 'competition_results.calculated', 'competition', p_competition_id,
    jsonb_build_object('eligible_count', v_eligible, 'result_count', v_results, 'reward_pool_etb', v_reward_pool)
  );

  return jsonb_build_object(
    'competition_id', p_competition_id,
    'results_status', 'calculated',
    'eligible_count', v_eligible,
    'result_count', v_results,
    'reward_pool_etb', v_reward_pool
  );
end;
$$;

create or replace function public.publish_competition_results(p_competition_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := (select auth.uid());
  v_now timestamptz := pg_catalog.now();
  v_competition public.competitions%rowtype;
  v_recipients integer := 0;
begin
  if not public.is_admin() then
    raise exception using errcode = '42501', message = 'Administrator access is required.';
  end if;

  select * into v_competition
  from public.competitions
  where id = p_competition_id
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Competition not found.';
  end if;

  if v_competition.results_status not in ('calculated', 'under_review', 'corrected') then
    raise exception using errcode = '55000', message = 'Results must be calculated and reviewed before publication.';
  end if;

  if not exists (
    select 1 from public.competition_results where competition_id = p_competition_id
  ) then
    raise exception using errcode = '55000', message = 'There are no results to publish.';
  end if;

  update public.competitions
  set results_status = 'published',
      results_reviewed_at = coalesce(results_reviewed_at, v_now),
      results_published_at = v_now,
      results_published_by = v_admin,
      version = version + 1
  where id = p_competition_id;

  insert into public.notifications (
    user_id, title, body, category, related_id, academic_level, created_by, sent_at
  )
  select
    registration.user_id,
    'Results published: ' || v_competition.title,
    'The final ranking for ' || v_competition.title || ' is now available.',
    'result',
    p_competition_id,
    v_competition.academic_level,
    v_admin,
    v_now
  from public.competition_registrations as registration
  where registration.competition_id = p_competition_id
    and registration.status = 'eligible';

  get diagnostics v_recipients = row_count;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (
    v_admin, 'competition_results.published', 'competition', p_competition_id,
    jsonb_build_object('recipients', v_recipients, 'published_at', v_now)
  );

  return jsonb_build_object(
    'competition_id', p_competition_id,
    'results_status', 'published',
    'notified', v_recipients
  );
end;
$$;

create or replace function public.admin_correct_competition_result(
  p_result_id uuid,
  p_new_final_score numeric,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := (select auth.uid());
  v_now timestamptz := pg_catalog.now();
  v_result public.competition_results%rowtype;
  v_previous_score numeric(5,2);
  v_previous_rank integer;
  v_new_rank integer;
begin
  if not public.is_admin() then
    raise exception using errcode = '42501', message = 'Administrator access is required.';
  end if;

  if p_new_final_score is null or p_new_final_score < 0 or p_new_final_score > 100 then
    raise exception using errcode = '22023', message = 'Score must be between 0 and 100.';
  end if;

  if char_length(trim(coalesce(p_reason, ''))) < 3 then
    raise exception using errcode = '22023', message = 'A correction reason is required.';
  end if;

  select * into v_result
  from public.competition_results
  where id = p_result_id
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Result not found.';
  end if;

  v_previous_score := v_result.final_score;
  v_previous_rank := v_result.rank_number;

  update public.competition_results
  set final_score = p_new_final_score
  where id = p_result_id;

  update public.competition_results as result
  set rank_number = ranked.new_rank
  from (
    select id, dense_rank() over (order by final_score desc) as new_rank
    from public.competition_results
    where competition_id = v_result.competition_id
  ) as ranked
  where result.id = ranked.id;

  select rank_number into v_new_rank
  from public.competition_results
  where id = p_result_id;

  insert into public.competition_result_corrections (
    competition_id, result_id, user_id,
    previous_final_score, new_final_score,
    previous_rank, new_rank, reason, corrected_by
  )
  values (
    v_result.competition_id, p_result_id, v_result.user_id,
    v_previous_score, p_new_final_score,
    v_previous_rank, v_new_rank, trim(p_reason), v_admin
  );

  update public.competitions
  set results_status = 'corrected',
      results_reviewed_at = v_now,
      version = version + 1
  where id = v_result.competition_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (
    v_admin, 'competition_results.corrected', 'competition_result', p_result_id,
    jsonb_build_object(
      'competition_id', v_result.competition_id,
      'user_id', v_result.user_id,
      'previous_score', v_previous_score,
      'new_score', p_new_final_score,
      'previous_rank', v_previous_rank,
      'new_rank', v_new_rank,
      'reason', trim(p_reason)
    )
  );

  return jsonb_build_object(
    'result_id', p_result_id,
    'competition_id', v_result.competition_id,
    'previous_score', v_previous_score,
    'new_score', p_new_final_score,
    'previous_rank', v_previous_rank,
    'new_rank', v_new_rank
  );
end;
$$;

-- ============================================================
-- 5) Notifications
-- ============================================================
-- Production has a four-argument overload of this RPC. Leaving it in place
-- would bypass the new level-targeting logic, so remove it first.
drop function if exists public.admin_send_notification(uuid, text, text, text);
drop function if exists public.admin_send_notification(text, text, text, text, uuid, uuid[]);

create or replace function public.admin_send_notification(
  p_title text,
  p_body text,
  p_category text default 'announcement',
  p_level text default null,
  p_competition_id uuid default null,
  p_user_ids uuid[] default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := (select auth.uid());
  v_now timestamptz := pg_catalog.now();
  v_level text := public.normalize_level(p_level);
  v_university_id uuid;
  v_campaign_id uuid;
  v_recipients integer := 0;
begin
  if not public.is_admin() then
    raise exception using errcode = '42501', message = 'Administrator access is required.';
  end if;

  if char_length(trim(coalesce(p_title, ''))) = 0
     or char_length(trim(coalesce(p_body, ''))) = 0 then
    raise exception using errcode = '22023', message = 'A title and body are required.';
  end if;

  if p_competition_id is not null then
    select
      coalesce(v_level, public.normalize_level(competition.academic_level)),
      competition.university_id
    into v_level, v_university_id
    from public.competitions as competition
    where competition.id = p_competition_id;

    if not found then
      raise exception using errcode = 'P0002', message = 'Competition not found.';
    end if;
  end if;

  insert into public.notification_campaigns (
    title, body, category, audience_level, competition_id,
    status, sent_at, created_by
  )
  values (
    trim(p_title), trim(p_body), coalesce(p_category, 'announcement'),
    v_level, p_competition_id, 'sent', v_now, v_admin
  )
  returning id into v_campaign_id;

  insert into public.notifications (
    user_id, title, body, category, related_id, academic_level,
    campaign_id, created_by, sent_at
  )
  select
    profile.id,
    trim(p_title),
    trim(p_body),
    coalesce(p_category, 'announcement'),
    p_competition_id,
    v_level,
    v_campaign_id,
    v_admin,
    v_now
  from public.profiles as profile
  where profile.account_status = 'active'
    and (
      p_user_ids is not null
      or v_level is null
      or public.level_code_for_user(profile.id) = v_level
    )
    and (p_user_ids is null or profile.id = any(p_user_ids))
    and (
      v_university_id is null
      or exists (
        select 1 from public.universities as university
        where university.id = v_university_id
          and university.name = profile.university
      )
    );

  get diagnostics v_recipients = row_count;

  update public.notification_campaigns
  set recipient_count = v_recipients
  where id = v_campaign_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (
    v_admin, 'notification.sent', 'notification_campaign', v_campaign_id,
    jsonb_build_object('level', v_level, 'recipients', v_recipients, 'category', p_category)
  );

  return jsonb_build_object(
    'campaign_id', v_campaign_id,
    'recipient_count', v_recipients,
    'level', v_level
  );
end;
$$;

create or replace function public.mark_notification_read(p_notification_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_read_at timestamptz;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  update public.notifications
  set read_at = coalesce(read_at, pg_catalog.now())
  where id = p_notification_id and user_id = v_user
  returning read_at into v_read_at;

  if v_read_at is null then
    raise exception using errcode = 'P0002', message = 'Notification not found.';
  end if;

  return jsonb_build_object('id', p_notification_id, 'read_at', v_read_at);
end;
$$;

-- ============================================================
-- 6) Offline content manifest
-- ============================================================
create or replace function public.get_content_manifest(p_since timestamptz default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_since timestamptz := coalesce(p_since, 'epoch'::timestamptz);
  v_materials jsonb;
  v_exams jsonb;
  v_deleted jsonb;
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'Authentication is required.';
  end if;

  select coalesce(jsonb_agg(to_jsonb(entry) order by entry.updated_at), '[]'::jsonb)
  into v_materials
  from (
    select
      material.id, material.version, material.checksum,
      material.object_path, material.mime_type, material.size_bytes,
      material.updated_at, material.status
    from public.academic_materials as material
    where material.status = 'published'
      and material.active
      and material.updated_at > v_since
  ) as entry;

  select coalesce(jsonb_agg(to_jsonb(entry) order by entry.updated_at), '[]'::jsonb)
  into v_exams
  from (
    select
      exam.id, exam.version, exam.updated_at, exam.status,
      exam.academic_level, exam.opens_at, exam.closes_at
    from public.examinations as exam
    where exam.access_type = 'free'
      and exam.published_at is not null
      and exam.updated_at > v_since
  ) as entry;

  select coalesce(jsonb_agg(jsonb_build_object('entity', 'material', 'id', material.id)), '[]'::jsonb)
  into v_deleted
  from public.academic_materials as material
  where material.status = 'archived'
    and material.updated_at > v_since;

  return jsonb_build_object(
    'server_time', pg_catalog.now(),
    'materials', v_materials,
    'exams', v_exams,
    'deleted', v_deleted
  );
end;
$$;

-- ============================================================
-- 7) Compatibility wrappers for the current student UI
-- ============================================================
-- Production already defines these five RPCs against its live exam-library
-- tables (`exam_library`, `academic_exam_schedules`, `academic_exam_sessions`).
-- Replacing them would silently switch live students to the new free-exam
-- tables, which do not contain the library rows. Keep the production bodies on
-- the live shape and provide the wrapper only where the functions are absent
-- (clean installs), so existing academic exams keep working.
-- The DO body uses $do$ because the nested function bodies use $$ and
-- PostgreSQL dollar quotes do not nest.
do $do$
begin
  if to_regprocedure('public.get_student_academic_exam_feed()') is null then
    execute $wrapper$
      create function public.get_student_academic_exam_feed()
      returns jsonb
      language plpgsql
      stable
      security definer
      set search_path = ''
      as $$
      declare
        v_feed jsonb;
      begin
        v_feed := public.get_free_exam_feed();
        return jsonb_build_object(
          'exams', coalesce(v_feed -> 'items', '[]'::jsonb),
          'items', coalesce(v_feed -> 'items', '[]'::jsonb)
        );
      end;
      $$;
    $wrapper$;
  end if;

  if to_regprocedure('public.start_academic_exam(uuid)') is null then
    execute $wrapper$
      create function public.start_academic_exam(p_schedule_id uuid)
      returns jsonb
      language plpgsql
      security definer
      set search_path = ''
      as $$
      declare
        v_exam_id uuid := p_schedule_id;
      begin
        -- When the deployed academic schedule table exists, resolve its exam id.
        if to_regclass('public.academic_exam_schedules') is not null then
          begin
            execute 'select exam_library_id from public.academic_exam_schedules where id = $1'
            into v_exam_id
            using p_schedule_id;
          exception when others then
            v_exam_id := p_schedule_id;
          end;
        end if;

        if v_exam_id is null then
          v_exam_id := p_schedule_id;
        end if;

        return public.start_free_examination(v_exam_id);
      end;
      $$;
    $wrapper$;
  end if;

  if to_regprocedure('public.get_academic_exam_session(uuid)') is null then
    execute $wrapper$
      create function public.get_academic_exam_session(p_session_id uuid)
      returns jsonb
      language plpgsql
      security definer
      set search_path = ''
      as $$
      begin
        return public.get_exam_attempt(p_session_id);
      end;
      $$;
    $wrapper$;
  end if;

  if to_regprocedure('public.save_academic_exam_answer(uuid, smallint, text)') is null then
    execute $wrapper$
      create function public.save_academic_exam_answer(
        p_session_id uuid,
        p_position smallint,
        p_selected_choice_id text
      )
      returns jsonb
      language plpgsql
      security definer
      set search_path = ''
      as $$
      begin
        return public.save_exam_answer(p_session_id, p_position, p_selected_choice_id, null);
      end;
      $$;
    $wrapper$;
  end if;

  if to_regprocedure('public.submit_academic_exam(uuid)') is null then
    execute $wrapper$
      create function public.submit_academic_exam(p_session_id uuid)
      returns jsonb
      language plpgsql
      security definer
      set search_path = ''
      as $$
      begin
        return public.submit_exam_attempt(p_session_id);
      end;
      $$;
    $wrapper$;
  end if;
end
$do$;

-- ============================================================
-- 8) Grants
-- ============================================================
revoke all on function public.request_academic_level_change(text, text, text, text) from public, anon;
revoke all on function public.admin_review_academic_level_change(uuid, text, text) from public, anon;
revoke all on function public.get_material_feed(text, uuid, uuid, uuid, text, text, integer, integer) from public, anon;
revoke all on function public.upsert_reading_progress(uuid, integer, numeric) from public, anon;
revoke all on function public.toggle_material_bookmark(uuid, integer, text) from public, anon;
revoke all on function public.get_free_exam_feed() from public, anon;
revoke all on function public.start_free_examination(uuid) from public, anon;
revoke all on function public.grade_session(uuid) from public, anon, authenticated;
revoke all on function public.get_exam_attempt(uuid) from public, anon;
revoke all on function public.save_exam_answer(uuid, smallint, text, jsonb) from public, anon;
revoke all on function public.submit_exam_attempt(uuid) from public, anon;
revoke all on function public.get_competition_feed(text) from public, anon;
revoke all on function public.get_competition_leaderboard(uuid) from public, anon;
revoke all on function public.finalize_competition_results(uuid) from public, anon;
revoke all on function public.publish_competition_results(uuid) from public, anon;
revoke all on function public.admin_correct_competition_result(uuid, numeric, text) from public, anon;
revoke all on function public.admin_send_notification(text, text, text, text, uuid, uuid[]) from public, anon;
revoke all on function public.mark_notification_read(uuid) from public, anon;
revoke all on function public.get_content_manifest(timestamptz) from public, anon;
revoke all on function public.get_student_academic_exam_feed() from public, anon;
revoke all on function public.start_academic_exam(uuid) from public, anon;
revoke all on function public.get_academic_exam_session(uuid) from public, anon;
revoke all on function public.save_academic_exam_answer(uuid, smallint, text) from public, anon;
revoke all on function public.submit_academic_exam(uuid) from public, anon;

grant execute on function public.request_academic_level_change(text, text, text, text) to authenticated;
grant execute on function public.admin_review_academic_level_change(uuid, text, text) to authenticated;
grant execute on function public.get_material_feed(text, uuid, uuid, uuid, text, text, integer, integer) to authenticated;
grant execute on function public.upsert_reading_progress(uuid, integer, numeric) to authenticated;
grant execute on function public.toggle_material_bookmark(uuid, integer, text) to authenticated;
grant execute on function public.get_free_exam_feed() to authenticated;
grant execute on function public.start_free_examination(uuid) to authenticated;
grant execute on function public.get_exam_attempt(uuid) to authenticated;
grant execute on function public.save_exam_answer(uuid, smallint, text, jsonb) to authenticated;
grant execute on function public.submit_exam_attempt(uuid) to authenticated;
grant execute on function public.get_competition_feed(text) to authenticated;
grant execute on function public.get_competition_leaderboard(uuid) to authenticated;
grant execute on function public.finalize_competition_results(uuid) to authenticated;
grant execute on function public.publish_competition_results(uuid) to authenticated;
grant execute on function public.admin_correct_competition_result(uuid, numeric, text) to authenticated;
grant execute on function public.admin_send_notification(text, text, text, text, uuid, uuid[]) to authenticated;
grant execute on function public.mark_notification_read(uuid) to authenticated;
grant execute on function public.get_content_manifest(timestamptz) to authenticated;
grant execute on function public.get_student_academic_exam_feed() to authenticated;
grant execute on function public.start_academic_exam(uuid) to authenticated;
grant execute on function public.get_academic_exam_session(uuid) to authenticated;
grant execute on function public.save_academic_exam_answer(uuid, smallint, text) to authenticated;
grant execute on function public.submit_academic_exam(uuid) to authenticated;

commit;
