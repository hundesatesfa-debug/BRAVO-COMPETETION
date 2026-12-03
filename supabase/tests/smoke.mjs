// Functional tests for the December 2026 schema: free-exam lifecycle, open
// material access, level-change review, notification targeting, the
// competition results publication gate, and the offline manifest.
//
// These assert behaviour, not just that SQL parses. They run after the
// idempotency replay in run.mjs, on the same database.

import { actAs, check, expectError, schemaShape } from './lib.mjs';

const STUDENT = '11111111-1111-1111-1111-111111111111';
const OTHER = '22222222-2222-2222-2222-222222222222';
const ADMIN = '33333333-3333-3333-3333-333333333333';
const COURSE = '44444444-4444-4444-4444-444444444444';
const EXAM = '55555555-5555-5555-5555-555555555555';
const COMPETITION = '66666666-6666-6666-6666-666666666666';

export async function seed(db) {
  const shape = await schemaShape(db);

  // Production stores bigint ids; the clean schema stores text codes. Resolve
  // the value from the row itself so the seed is valid in both shapes.
  const levelValue = (code) =>
    shape.numericLevels
      ? `(select id from public.academic_levels where public.normalize_level(name) = '${code}' order by id limit 1)`
      : `'${code}'`;
  const streamValue = (code) =>
    shape.numericLevels
      ? `(select id from public.streams where public.normalize_stream(name) = '${code}' order by id limit 1)`
      : `'${code}'`;

  const profileColumns = shape.numericLevels
    ? 'id, full_name, academic_level_id, stream_id, account_status, onboarding_completed'
    : 'id, full_name, academic_level, stream, academic_level_id, stream_id, account_status, onboarding_completed';
  const profileRow = (id, name, level, stream) =>
    shape.numericLevels
      ? `('${id}', '${name}', ${levelValue(level)}, ${streamValue(stream)}, 'active', true)`
      : `('${id}', '${name}', '${level}', '${stream}', '${level}', '${stream}', 'active', true)`;

  await db.exec(`
    drop trigger if exists on_auth_user_created on auth.users;

    insert into auth.users (id, email) values
      ('${STUDENT}', 'student@example.com'),
      ('${OTHER}', 'other@example.com'),
      ('${ADMIN}', 'admin@example.com');

    insert into public.profiles (${profileColumns}) values
      ${profileRow(STUDENT, 'Student Ten', 'grade_10', 'natural_science')},
      ${profileRow(OTHER, 'Student Nine', 'grade_9', 'natural_science')},
      ${profileRow(ADMIN, 'Admin', 'grade_10', 'natural_science')};

    insert into public.user_roles (user_id, role) values ('${ADMIN}', 'admin');

    insert into public.courses (id, code, title, academic_level, stream, active)
    values (
      '${COURSE}', 'PHY10', 'Physics Grade 10',
      ${levelValue('grade_10')}, ${streamValue('natural_science')}, true
    );

    insert into public.question_bank (
      course_id, prompt, choices, correct_choice_id, created_by,
      question_type, level_id, points, active
    ) values
      ('${COURSE}', 'Q1 correct A',
       '[{"id":"A","text":"A"},{"id":"B","text":"B"}]', 'A', '${ADMIN}',
       'mcq', 'grade_10', 1, true),
      ('${COURSE}', 'Q2 correct A',
       '[{"id":"A","text":"A"},{"id":"B","text":"B"}]', 'A', '${ADMIN}',
       'mcq', 'grade_10', 1, true);

    insert into public.examinations (
      id, competition_id, course_id, exam_type, title, question_count,
      seconds_per_question, opens_at, closes_at, status, created_by,
      access_type, academic_level, published_at, attempt_limit,
      show_results_immediately
    ) values (
      '${EXAM}', null, '${COURSE}', 'free', 'Free Physics Quiz', 2, 60,
      now() - interval '1 hour', now() + interval '1 day', 'open', '${ADMIN}',
      'free', 'grade_10', now(), 2, true
    );

    -- Deliberately a different level from the student: materials must be open.
    insert into public.academic_materials (
      course_id, title, object_path, mime_type, size_bytes, active, created_by,
      material_type, status, academic_level
    ) values (
      '${COURSE}', 'Grade 9 Open Notes', 'grade_9/notes.pdf',
      'application/pdf', 1024, true, '${ADMIN}', 'pdf', 'published', 'grade_9'
    );
  `);
}

export async function run(db) {
  const shape = await schemaShape(db);
  await actAs(db, STUDENT);

  // --- Free exam lifecycle -------------------------------------------------
  const start = await db.query(`select public.start_free_examination('${EXAM}') as r`);
  const sessionId = start.rows[0].r.session_id;
  check('start_free_examination creates a session', Boolean(sessionId), JSON.stringify(start.rows[0].r));

  const resumed = await db.query(`select public.start_free_examination('${EXAM}') as r`);
  check('reopening returns the same session', resumed.rows[0].r.session_id === sessionId);
  check('reopening keeps the same deadline', resumed.rows[0].r.deadline_at === start.rows[0].r.deadline_at);

  const attempt = await db.query(`select public.get_exam_attempt('${sessionId}') as r`);
  const attemptData = attempt.rows[0].r;
  check('attempt returns the questions', attemptData.questions.length === 2, JSON.stringify(attemptData.questions));
  check(
    'correct answer is hidden before submit',
    attemptData.questions.every((question) => question.correct_choice_id === null),
  );

  await db.query(`select public.save_exam_answer('${sessionId}', 1::smallint, 'A', null)`);
  await db.query(`select public.save_exam_answer('${sessionId}', 2::smallint, 'B', null)`);

  const submitted = await db.query(`select public.submit_exam_attempt('${sessionId}') as r`);
  const result = submitted.rows[0].r;
  check('submit scores the attempt', Number(result.score) === 50, JSON.stringify(result));
  check('submit reports the correct count', result.correct_count === 1);

  const secondSubmit = await db.query(`select public.submit_exam_attempt('${sessionId}') as r`);
  check('submit is idempotent', secondSubmit.rows[0].r.score === result.score);

  const after = await db.query(`select public.get_exam_attempt('${sessionId}') as r`);
  check(
    'results expose correctness after submit',
    after.rows[0].r.questions.some((question) => question.correct_choice_id === 'A'),
  );

  // On the live shape the five legacy academic-exam RPCs keep their production
  // bodies (they read `academic_exam_schedules`), so only exercise the wrappers
  // where this migration created them.
  const legacyWrapper = await db.query(`
    select pg_get_functiondef(p.oid) like '%start_free_examination%' as rebuilt
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'start_academic_exam'
  `);

  if (legacyWrapper.rows[0]?.rebuilt) {
    const legacyStart = await db.query(`select public.start_academic_exam('${EXAM}') as r`);
    const legacySessionId = legacyStart.rows[0].r.session_id;
    check(
      'legacy start_academic_exam opens the next attempt',
      legacyStart.rows[0].r.attempt_number === 2,
      JSON.stringify(legacyStart.rows[0].r),
    );

    const legacyAttempt = await db.query(
      `select public.get_academic_exam_session('${legacySessionId}') as r`,
    );
    check(
      'legacy get_academic_exam_session returns that session',
      legacyAttempt.rows[0].r.session_id === legacySessionId,
      JSON.stringify(legacyAttempt.rows[0].r),
    );
  } else {
    const preserved = await db.query(
      `select to_regprocedure('public.start_academic_exam(uuid)') is not null as present`,
    );
    check('live academic-exam RPCs are preserved', preserved.rows[0].present);
  }

  // --- Materials are open across levels ------------------------------------
  const grade9 = await db.query(
    `select public.get_material_feed('grade_9', null, null, null, null, null, 24, 0) as r`,
  );
  check(
    "a grade 10 student can read grade 9 material",
    grade9.rows[0].r.total === 1,
    JSON.stringify(grade9.rows[0].r),
  );

  const unfiltered = await db.query(`select public.get_material_feed() as r`);
  check('material feed without a level returns all published material', unfiltered.rows[0].r.total >= 1);

  const materialId = unfiltered.rows[0].r.items[0].id;
  await db.query(`select public.upsert_reading_progress('${materialId}', 4, 20)`);
  await db.query(`select public.toggle_material_bookmark('${materialId}', 4, 'note')`);
  const reader = await db.query(`select public.get_material_feed() as r`);
  const tracked = reader.rows[0].r.items.find((item) => item.id === materialId);
  check('reading progress is returned with the feed', tracked.my_page === 4 && Number(tracked.my_percent) === 20, JSON.stringify(tracked));

  // --- Level change workflow ----------------------------------------------
  const request = await db.query(
    `select public.request_academic_level_change('grade_11', null, null, 'Promoted') as r`,
  );
  const requestId = request.rows[0].r.id;
  check('level change request is pending', request.rows[0].r.status === 'pending');

  const duplicateBlocked = await expectError(
    db,
    `select public.request_academic_level_change('grade_12', null, null, null)`,
  );
  check('a second pending request is rejected', duplicateBlocked);

  const studentCannotReview = await expectError(
    db,
    `select public.admin_review_academic_level_change('${requestId}', 'approved', null)`,
  );
  check('students cannot approve their own level change', studentCannotReview);

  await actAs(db, ADMIN);
  const review = await db.query(
    `select public.admin_review_academic_level_change('${requestId}', 'approved', 'Verified') as r`,
  );
  check('admin approves the level change', review.rows[0].r.status === 'approved', JSON.stringify(review.rows[0].r));

  const profileAfter = await db.query(
    `select public.level_code_for_user('${STUDENT}') as level`,
  );
  check(
    'profile level updated after approval',
    profileAfter.rows[0].level === 'grade_11',
    JSON.stringify(profileAfter.rows[0]),
  );

  const audit = await db.query(
    `select count(*)::int as n from public.audit_logs where action = 'academic_level_change.approved'`,
  );
  check('approval writes an audit row', audit.rows[0].n === 1);

  // --- Notification targeting ---------------------------------------------
  const notify = await db.query(
    `select public.admin_send_notification('Grade 10 only', 'Body', 'announcement', 'grade_10', null, null) as r`,
  );
  check(
    'notification sends to the target level only',
    notify.rows[0].r.recipient_count === 1,
    JSON.stringify(notify.rows[0].r),
  );

  const otherInbox = await db.query(
    `select count(*)::int as n from public.notifications where user_id = '${OTHER}'`,
  );
  check('other level receives no notification', otherInbox.rows[0].n === 0);

  // --- Competition results publication gate -------------------------------
  // The level-change test moved the student to grade_11; put them back so the
  // grade_10 competition below is in scope.
  if (shape.numericLevels) {
    await db.exec(`
      update public.profiles
      set academic_level_id = (
            select id from public.academic_levels
            where public.normalize_level(name) = 'grade_10' order by id limit 1
          ),
          stream_id = (
            select id from public.streams
            where public.normalize_stream(name) = 'natural_science' order by id limit 1
          )
      where id = '${STUDENT}';
    `);
  } else {
    await db.exec(
      `update public.profiles set academic_level = 'grade_10', academic_level_id = 'grade_10', stream = 'natural_science', stream_id = 'natural_science' where id = '${STUDENT}';`,
    );
  }

  await db.exec(`
    insert into public.competitions (
      id, title, description, academic_level, stream, registration_deadline,
      starts_at, ends_at, status, created_by, competition_type, program_type,
      entry_fee_etb, reward_share_pct, platform_share_pct, winner_percent,
      results_status
    ) values (
      '${COMPETITION}', 'Grand Premium', 'Test', 'grade_10', 'natural_science',
      now() - interval '1 day', now() - interval '1 day', now() + interval '1 day',
      'active', '${ADMIN}', 'grand_milestone', 'grand_premium', 100, 75, 25, 10,
      'calculated'
    );

    insert into public.competition_registrations (competition_id, user_id, status)
    values ('${COMPETITION}', '${STUDENT}', 'eligible');

    insert into public.competition_result_snapshots (
      competition_id, finalized_by, eligible_count, gross_revenue_etb,
      reward_pool_etb, platform_allocation_etb, rules_snapshot
    ) values ('${COMPETITION}', '${ADMIN}', 1, 100, 75, 25, '{}'::jsonb);

    insert into public.competition_results (
      snapshot_id, competition_id, user_id, exam_score, weekly_score,
      final_score, rank_number, is_winner, reward_amount_etb
    )
    select id, '${COMPETITION}', '${STUDENT}', 80, 80, 80, 1, true, 75
    from public.competition_result_snapshots where competition_id = '${COMPETITION}';
  `);

  await actAs(db, STUDENT);
  const beforePublish = await db.query(
    `select count(*)::int as n from public.get_competition_leaderboard('${COMPETITION}')`,
  );
  check('unpublished leaderboard is empty for students', beforePublish.rows[0].n === 0, JSON.stringify(beforePublish.rows[0]));

  await actAs(db, ADMIN);
  const adminSeesUnpublished = await db.query(
    `select count(*)::int as n from public.get_competition_leaderboard('${COMPETITION}')`,
  );
  check('admins can review unpublished results', adminSeesUnpublished.rows[0].n === 1);

  const published = await db.query(`select public.publish_competition_results('${COMPETITION}') as r`);
  check('publishing reports the notified participants', published.rows[0].r.notified === 1, JSON.stringify(published.rows[0].r));

  await actAs(db, STUDENT);
  const afterPublish = await db.query(`select * from public.get_competition_leaderboard('${COMPETITION}')`);
  check('published leaderboard is visible to students', afterPublish.rows.length === 1, JSON.stringify(afterPublish.rows));

  const resultNotice = await db.query(
    `select count(*)::int as n from public.notifications where user_id = '${STUDENT}' and category = 'result'`,
  );
  check('publishing notifies participants', resultNotice.rows[0].n === 1);

  // --- Competition feed level targeting ------------------------------------
  await actAs(db, OTHER);
  const otherFeed = await db.query(`select public.get_competition_feed('grade_10') as r`);
  check(
    'a grade 9 student cannot see a grade 10 competition',
    otherFeed.rows[0].r.competitions.length === 0,
    JSON.stringify(otherFeed.rows[0].r),
  );

  // --- Registration RPC resolves Grade 9-11 by name ----------------------
  const REGISTRATION_COMPETITION = '77777777-7777-7777-7777-777777777777';
  await actAs(db, ADMIN);
  await db.exec(`
    insert into public.competitions (
      id, title, description, academic_level, stream, registration_deadline,
      starts_at, ends_at, status, created_by, competition_type, program_type,
      entry_fee_etb, reward_share_pct, platform_share_pct, winner_percent,
      results_status
    ) values (
      '${REGISTRATION_COMPETITION}', 'Grade 9 Open', 'Test', 'grade_9', 'natural_science',
      now() + interval '1 day', now() + interval '2 days', now() + interval '3 days',
      'registration_open', '${ADMIN}', 'weekly_arena', 'weekly_challenge', 10, 75, 25, 10,
      'pending'
    );
  `);

  await actAs(db, OTHER);
  const firstRegistration = await db.query(
    `select public.register_for_competition('${REGISTRATION_COMPETITION}') as r`,
  );
  const secondRegistration = await db.query(
    `select public.register_for_competition('${REGISTRATION_COMPETITION}') as r`,
  );
  check(
    'register_for_competition accepts a grade 9 profile',
    Boolean(firstRegistration.rows[0].r),
    JSON.stringify(firstRegistration.rows[0]),
  );
  check(
    'register_for_competition returns the existing registration',
    firstRegistration.rows[0].r === secondRegistration.rows[0].r,
  );
  const registrationCount = await db.query(
    `select count(*)::int as n from public.competition_registrations
     where competition_id = '${REGISTRATION_COMPETITION}' and user_id = '${OTHER}'`,
  );
  check('register_for_competition does not duplicate', registrationCount.rows[0].n === 1);

  await actAs(db, STUDENT);
  const wrongLevel = await expectError(
    db,
    `select public.register_for_competition('${REGISTRATION_COMPETITION}')`,
  );
  check('register_for_competition rejects another level', wrongLevel);

  // --- Registration trigger accepts Grade 10 ------------------------------
  const NEW_STUDENT = '88888888-8888-8888-8888-888888888888';
  await db.exec(`
    drop trigger if exists on_auth_user_created on auth.users;
    create trigger on_auth_user_created
      after insert on auth.users
      for each row execute function public.handle_new_user();

    insert into auth.users (id, email, phone, raw_user_meta_data) values (
      '${NEW_STUDENT}', 'new@example.com', '+251933333333',
      '{"full_name":"New Grade 10","academic_level":"grade_10","stream":"natural_science","school_name":"New School"}'::jsonb
    );

    drop trigger if exists on_auth_user_created on auth.users;
  `);
  const newProfile = await db.query(
    `select
       public.level_code_for_user('${NEW_STUDENT}') as level,
       public.stream_code_for_user('${NEW_STUDENT}') as stream,
       full_name, school_name
     from public.profiles where id = '${NEW_STUDENT}'`,
  );
  check(
    'handle_new_user creates a Grade 10 profile',
    newProfile.rows[0].level === 'grade_10'
      && newProfile.rows[0].stream === 'natural_science'
      && newProfile.rows[0].full_name === 'New Grade 10'
      && newProfile.rows[0].school_name === 'New School',
    JSON.stringify(newProfile.rows[0]),
  );

  // --- Offline manifest ----------------------------------------------------
  const manifest = await db.query(`select public.get_content_manifest() as r`);
  check('manifest lists published material', manifest.rows[0].r.materials.length >= 1);
  check('manifest lists the free exam', manifest.rows[0].r.exams.length >= 1);

  // --- Configurable settings ----------------------------------------------
  const settings = await db.query(
    `select count(*)::int as n from public.system_settings where key like 'competition_%_fee_etb'`,
  );
  check('configurable fees seeded', settings.rows[0].n === 2, JSON.stringify(settings.rows[0]));

  const fees = await db.query(
    `select key, value from public.system_settings where key like 'competition_%_fee_etb' order by key`,
  );
  check(
    'fees keep admin-configured values and seed missing ones',
    fees.rows.length === 2
      && Number(fees.rows[0].value) > 0
      && Number(fees.rows[1].value) === 10,
    JSON.stringify(fees.rows),
  );
}
