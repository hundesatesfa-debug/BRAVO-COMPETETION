// Data-preservation checks for the live-shaped migration run.
//
// The fixture only copies the production catalog (no customer rows). This
// module seeds a small but representative slice of production-style data with
// the real bigint level/stream ids, snapshots it, lets run.mjs apply the
// rebuild migrations, and then proves nothing was lost or rewritten:
//
//   profiles, courses, competitions, registrations, payments, payouts,
//   examinations, sessions, answers, result snapshots, results, materials,
//   notifications, audit rows and system settings.
//
// It also proves the live RLS and the live-only RPCs are still present, and
// that the legacy inactive material was not turned into published content.

import { check } from './lib.mjs';

const U_GRADE12 = 'a1000000-0000-4000-8000-000000000001';
const U_FRESHMAN = 'a1000000-0000-4000-8000-000000000002';
const U_ADMIN = 'a1000000-0000-4000-8000-000000000003';

const COURSE_G12 = 'a2000000-0000-4000-8000-000000000001';
const COURSE_FR = 'a2000000-0000-4000-8000-000000000002';

const COMP_G12 = 'a3000000-0000-4000-8000-000000000001';
const COMP_FR = 'a3000000-0000-4000-8000-000000000002';

const REG_G12 = 'a4000000-0000-4000-8000-000000000001';
const REG_FR = 'a4000000-0000-4000-8000-000000000002';

const PAYMENT = 'a5000000-0000-4000-8000-000000000001';
const EXAM = 'a6000000-0000-4000-8000-000000000001';
const SESSION = 'a7000000-0000-4000-8000-000000000001';
const QUESTION = 'a6100000-0000-4000-8000-000000000001';
const SNAPSHOT = 'a8000000-0000-4000-8000-000000000001';
const RESULT = 'a9000000-0000-4000-8000-000000000001';
const PAYOUT = 'aa000000-0000-4000-8000-000000000001';
const MATERIAL = 'ab000000-0000-4000-8000-000000000001';
const NOTIFICATION = 'ac000000-0000-4000-8000-000000000001';

let baseline = null;

/** Seeds production-shaped rows before the migrations run. */
export async function prepareLiveData(db) {
  await db.exec(`
    -- Production reference rows (Grade 12, Freshman; Natural, Social) are
    -- already seeded by the fixture, including their identity sequence values.
    insert into auth.users (id, email, phone, raw_user_meta_data) values
      ('${U_GRADE12}', 'grade12@example.com', '+251911111111', '{}'::jsonb),
      ('${U_FRESHMAN}', 'freshman@example.com', '+251922222222', '{}'::jsonb),
      ('${U_ADMIN}', 'admin@example.com', '+251933333333', '{}'::jsonb);

    insert into public.profiles (
      id, full_name, phone, university, department,
      academic_level_id, stream_id, created_at, school_name,
      account_status, account_status_note
    ) values
      ('${U_GRADE12}', 'Existing Grade 12', '+251911111111', null, null,
       1, 1, now() - interval '90 days', 'Existing High School', 'active', null),
      ('${U_FRESHMAN}', 'Existing Freshman', '+251922222222',
       'Existing University', 'Software Engineering',
       2, 1, now() - interval '60 days', null, 'active', null),
      ('${U_ADMIN}', 'Existing Admin', '+251933333333', null, null,
       1, 2, now() - interval '120 days', 'Existing High School', 'active', null);

    insert into public.user_roles (user_id, role) values
      ('${U_GRADE12}', 'student'),
      ('${U_FRESHMAN}', 'student'),
      ('${U_ADMIN}', 'admin');

    insert into public.courses (
      id, code, title, academic_level, stream, active, created_by
    ) values
      ('${COURSE_G12}', 'EXIST12', 'Existing Grade 12 Physics', 1, 1, true, '${U_ADMIN}'),
      ('${COURSE_FR}', 'EXISTFR', 'Existing Freshman Maths', 2, 1, true, '${U_ADMIN}');

    insert into public.competitions (
      id, title, description, academic_level, stream, registration_deadline,
      starts_at, ends_at, status, competition_type, entry_fee_etb,
      participant_limit, minimum_participants, reward_share_pct,
      platform_share_pct, winner_percent, registration_opens_at, created_by
    ) values
      ('${COMP_G12}', 'Existing Grade 12 Competition', 'Preserve me',
       'grade_12', 'natural_science',
       now() - interval '1 day', now() - interval '1 day', now() + interval '10 days',
       'active', 'weekly_arena', 10, 100, 1, 75, 25, 10,
       now() - interval '10 days', '${U_ADMIN}'),
      ('${COMP_FR}', 'Existing Freshman Competition', 'Preserve me too',
       'freshman', 'social_science',
       now() - interval '1 day', now() - interval '1 day', now() + interval '10 days',
       'active', 'grand_milestone', 100, 100, 1, 75, 25, 10,
       now() - interval '10 days', '${U_ADMIN}');

    insert into public.competition_registrations (
      id, competition_id, user_id, status
    ) values
      ('${REG_G12}', '${COMP_G12}', '${U_GRADE12}', 'eligible'),
      ('${REG_FR}', '${COMP_FR}', '${U_FRESHMAN}', 'eligible');

    insert into public.payments (
      id, registration_id, competition_id, user_id, method, amount_etb,
      transaction_reference, status, reviewed_at, reviewed_by
    ) values (
      '${PAYMENT}', '${REG_G12}', '${COMP_G12}', '${U_GRADE12}',
      'telebirr', 10, 'EXIST-TX-001', 'verified', now(), '${U_ADMIN}'
    );

    insert into public.examinations (
      id, competition_id, course_id, exam_type, week_number, title,
      question_count, seconds_per_question, opens_at, closes_at,
      status, created_by
    ) values (
      '${EXAM}', '${COMP_G12}', '${COURSE_G12}', 'weekly_arena', null,
      'Existing Arena Exam', 10, 40, now() - interval '2 hours',
      now() + interval '2 hours', 'open', '${U_ADMIN}'
    );

    insert into public.question_bank (
      id, course_id, prompt, choices, correct_choice_id, created_by
    ) values (
      '${QUESTION}', '${COURSE_G12}', 'Existing question prompt',
      '[{"id":"A","text":"A"},{"id":"B","text":"B"},{"id":"C","text":"C"},{"id":"D","text":"D"}]'::jsonb,
      'A', '${U_ADMIN}'
    );

    insert into public.examination_sessions (
      id, examination_id, registration_id, user_id, status,
      started_at, deadline_at, submitted_at, score, correct_count,
      total_questions
    ) values (
      '${SESSION}', '${EXAM}', '${REG_G12}', '${U_GRADE12}', 'submitted',
      now() - interval '2 hours', now() - interval '1 hour',
      now() - interval '1 hour', 80, 8, 10
    );

    insert into public.examination_questions (
      session_id, position, question_id, prompt_snapshot,
      choices_snapshot, correct_choice_id
    ) values (
      '${SESSION}', 1, '${QUESTION}', 'Existing question prompt',
      '[{"id":"A","text":"A"},{"id":"B","text":"B"},{"id":"C","text":"C"},{"id":"D","text":"D"}]'::jsonb,
      'A'
    );

    insert into public.examination_answers (
      session_id, position, selected_choice_id
    ) values ('${SESSION}', 1, 'A');

    insert into public.competition_result_snapshots (
      id, competition_id, finalized_by, eligible_count, gross_revenue_etb,
      reward_pool_etb, platform_allocation_etb, rules_snapshot
    ) values (
      '${SNAPSHOT}', '${COMP_G12}', '${U_ADMIN}', 1, 100, 75, 25,
      '{"version":1}'::jsonb
    );

    insert into public.competition_results (
      id, snapshot_id, competition_id, user_id, exam_score, weekly_score,
      final_score, rank_number, is_winner, reward_amount_etb
    ) values (
      '${RESULT}', '${SNAPSHOT}', '${COMP_G12}', '${U_GRADE12}',
      80, 80, 80, 1, true, 75
    );

    insert into public.payouts (
      id, result_id, competition_id, user_id, amount_etb, status
    ) values (
      '${PAYOUT}', '${RESULT}', '${COMP_G12}', '${U_GRADE12}', 75, 'pending'
    );

    insert into public.academic_materials (
      id, course_id, title, description, object_path, mime_type,
      size_bytes, active, created_by
    ) values (
      '${MATERIAL}', '${COURSE_G12}', 'Existing Inactive Notes',
      'Must stay inactive', 'existing/inactive.pdf', 'application/pdf',
      2048, false, '${U_ADMIN}'
    );

    insert into public.notifications (
      id, user_id, title, body, category, related_id, read_at
    ) values (
      '${NOTIFICATION}', '${U_GRADE12}', 'Existing Notice',
      'Keep this notification', 'announcement', null, null
    );

    insert into public.audit_logs (
      actor_id, action, entity_type, entity_id, details
    ) values (
      '${U_ADMIN}', 'existing.action', 'competition', '${COMP_G12}',
      '{"preserved":true}'::jsonb
    );

    insert into public.system_settings (key, value, updated_by) values
      ('competition_grand_premium_fee_etb', '150'::jsonb, '${U_ADMIN}'),
      ('existing_setting', '"keep"'::jsonb, '${U_ADMIN}');
  `);

  const countRows = async (table) => {
    const result = await db.query(`select count(*)::int as n from public.${table}`);
    return result.rows[0].n;
  };

  const policyRows = await db.query(`
    select tablename, policyname
    from pg_policies
    where schemaname = 'public'
      and tablename in (
        'profiles', 'courses', 'competitions', 'competition_registrations',
        'payments', 'payouts', 'examinations', 'examination_sessions',
        'examination_answers', 'competition_result_snapshots',
        'competition_results', 'academic_materials', 'notifications',
        'audit_logs', 'system_settings'
      )
  `);

  baseline = {
    counts: {
      profiles: await countRows('profiles'),
      courses: await countRows('courses'),
      competitions: await countRows('competitions'),
      competition_registrations: await countRows('competition_registrations'),
      payments: await countRows('payments'),
      payouts: await countRows('payouts'),
      examinations: await countRows('examinations'),
      question_bank: await countRows('question_bank'),
      examination_sessions: await countRows('examination_sessions'),
      examination_questions: await countRows('examination_questions'),
      examination_answers: await countRows('examination_answers'),
      competition_result_snapshots: await countRows('competition_result_snapshots'),
      competition_results: await countRows('competition_results'),
      academic_materials: await countRows('academic_materials'),
      notifications: await countRows('notifications'),
      audit_logs: await countRows('audit_logs'),
      user_roles: await countRows('user_roles'),
      academic_levels: await countRows('academic_levels'),
      streams: await countRows('streams'),
      system_settings: await countRows('system_settings'),
    },
    policies: new Set(policyRows.rows.map((row) => `${row.tablename}.${row.policyname}`)),
  };

  console.log(
    `  prepared ${Object.values(baseline.counts).reduce((sum, n) => sum + n, 0)} existing rows`,
  );
}

/** Verifies every seeded row survived the migrations unchanged. */
export async function verifyLiveData(db) {
  if (!baseline) throw new Error('prepareLiveData() was not called');

  const one = async (sql) => (await db.query(sql)).rows[0];
  const countRows = async (table) => {
    const result = await db.query(`select count(*)::int as n from public.${table}`);
    return result.rows[0].n;
  };

  // --- Row counts ----------------------------------------------------------
  for (const [table, expected] of Object.entries(baseline.counts)) {
    const actual = await countRows(table);
    // The migration intentionally adds three level rows and the settings
    // defaults; every other table must be byte-for-byte the same size.
    const allowedGrowth = table === 'academic_levels'
      ? 3
      : table === 'system_settings'
        ? 11
        : 0;
    check(
      `preserved row count: ${table}`,
      actual === expected + allowedGrowth,
      `expected ${expected + allowedGrowth}, found ${actual}`,
    );
  }

  // --- Profiles keep their numeric classification and details --------------
  const grade12 = await one(`
    select full_name, phone, school_name, account_status, academic_level_id, stream_id
    from public.profiles where id = '${U_GRADE12}'
  `);
  check(
    'existing Grade 12 profile is unchanged',
    grade12.full_name === 'Existing Grade 12'
      && grade12.phone === '+251911111111'
      && grade12.school_name === 'Existing High School'
      && grade12.account_status === 'active'
      && Number(grade12.academic_level_id) === 1
      && Number(grade12.stream_id) === 1,
    JSON.stringify(grade12),
  );

  const freshman = await one(`
    select full_name, university, department, academic_level_id, stream_id
    from public.profiles where id = '${U_FRESHMAN}'
  `);
  check(
    'existing Freshman profile is unchanged',
    freshman.full_name === 'Existing Freshman'
      && freshman.university === 'Existing University'
      && freshman.department === 'Software Engineering'
      && Number(freshman.academic_level_id) === 2
      && Number(freshman.stream_id) === 1,
    JSON.stringify(freshman),
  );

  const track = await one(
    `select academic_track from public.profiles where id = '${U_GRADE12}'`,
  );
  check('new academic_track is derived for existing profiles', track.academic_track === 'high_school');

  // --- Reference data ------------------------------------------------------
  const levels = await db.query(
    `select id, name from public.academic_levels order by id`,
  );
  check(
    'original level ids 1 and 2 keep their names',
    levels.rows[0].name === 'Grade 12' && levels.rows[1].name === 'Freshman',
    JSON.stringify(levels.rows.slice(0, 2)),
  );
  check(
    'Grade 9, 10 and 11 were added',
    levels.rows.length === 5
      && levels.rows.some((row) => row.name === 'Grade 9')
      && levels.rows.some((row) => row.name === 'Grade 10')
      && levels.rows.some((row) => row.name === 'Grade 11'),
    JSON.stringify(levels.rows),
  );

  // --- Competition, registration, payment and results ----------------------
  const competition = await one(`
    select title, academic_level, stream, status, results_status, results_published_at
    from public.competitions where id = '${COMP_G12}'
  `);
  check(
    'existing competition is unchanged',
    competition.title === 'Existing Grade 12 Competition'
      && competition.academic_level === 'grade_12'
      && competition.stream === 'natural_science'
      && competition.status === 'active',
    JSON.stringify(competition),
  );
  check('new results lifecycle defaults to pending', competition.results_status === 'pending');

  const registration = await one(
    `select status from public.competition_registrations where id = '${REG_G12}'`,
  );
  check('existing registration is unchanged', registration.status === 'eligible');

  const payment = await one(`
    select amount_etb, transaction_reference, status
    from public.payments where id = '${PAYMENT}'
  `);
  check(
    'existing payment is unchanged',
    Number(payment.amount_etb) === 10
      && payment.transaction_reference === 'EXIST-TX-001'
      && payment.status === 'verified',
    JSON.stringify(payment),
  );

  const result = await one(`
    select exam_score, final_score, rank_number, is_winner, reward_amount_etb
    from public.competition_results where id = '${RESULT}'
  `);
  check(
    'existing result is unchanged',
    Number(result.exam_score) === 80
      && Number(result.final_score) === 80
      && result.rank_number === 1
      && result.is_winner === true
      && Number(result.reward_amount_etb) === 75,
    JSON.stringify(result),
  );

  const payout = await one(
    `select amount_etb, status from public.payouts where id = '${PAYOUT}'`,
  );
  check(
    'existing payout is unchanged',
    Number(payout.amount_etb) === 75 && payout.status === 'pending',
  );

  // --- Exam session and answers -------------------------------------------
  const session = await one(`
    select score, correct_count, total_questions, status
    from public.examination_sessions where id = '${SESSION}'
  `);
  check(
    'existing exam session is unchanged',
    Number(session.score) === 80
      && session.correct_count === 8
      && session.total_questions === 10
      && session.status === 'submitted',
    JSON.stringify(session),
  );

  const answer = await one(
    `select selected_choice_id from public.examination_answers
     where session_id = '${SESSION}' and position = 1`,
  );
  check('existing exam answer is unchanged', answer.selected_choice_id === 'A');

  const question = await one(`
    select prompt, correct_choice_id, question_type
    from public.question_bank where id = '${QUESTION}'
  `);
  check(
    'existing question bank row is unchanged',
    question.prompt === 'Existing question prompt'
      && question.correct_choice_id === 'A'
      && question.question_type === 'mcq',
    JSON.stringify(question),
  );

  // --- Materials, notifications, audit, settings ---------------------------
  const material = await one(`
    select title, active, status, academic_level
    from public.academic_materials where id = '${MATERIAL}'
  `);
  check(
    'inactive legacy material stays out of the feed',
    material.title === 'Existing Inactive Notes'
      && material.active === false
      && material.status === 'archived'
      && material.academic_level === 'grade_12',
    JSON.stringify(material),
  );

  const notification = await one(`
    select title, body, category, read_at, academic_level
    from public.notifications where id = '${NOTIFICATION}'
  `);
  check(
    'existing notification is unchanged',
    notification.title === 'Existing Notice'
      && notification.body === 'Keep this notification'
      && notification.category === 'announcement'
      && notification.read_at === null
      && notification.academic_level === null,
    JSON.stringify(notification),
  );

  const audit = await one(`
    select count(*)::int as n from public.audit_logs
    where action = 'existing.action' and details ->> 'preserved' = 'true'
  `);
  check('existing audit row is unchanged', audit.n === 1);

  const customFee = await one(`
    select value from public.system_settings
    where key = 'competition_grand_premium_fee_etb'
  `);
  check('seeding does not overwrite an existing setting', customFee.value === 150);
  const existingSetting = await one(`
    select value from public.system_settings where key = 'existing_setting'
  `);
  check('unrelated setting is untouched', existingSetting.value === 'keep');

  // --- RLS and policies ----------------------------------------------------
  const rls = await db.query(`
    select relname, relrowsecurity
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and relname in (
        'profiles', 'courses', 'competitions', 'competition_registrations',
        'payments', 'examinations', 'examination_sessions',
        'competition_results', 'academic_materials', 'notifications',
        'audit_logs', 'system_settings'
      )
  `);
  check(
    'RLS stays enabled on every existing table',
    rls.rows.every((row) => row.relrowsecurity === true),
    JSON.stringify(rls.rows.filter((row) => row.relrowsecurity !== true)),
  );

  const policies = await db.query(`
    select tablename, policyname from pg_policies where schemaname = 'public'
  `);
  const after = new Set(policies.rows.map((row) => `${row.tablename}.${row.policyname}`));
  const missing = [...baseline.policies].filter((name) => !after.has(name));
  check('no existing policy was removed', missing.length === 0, missing.join(', '));

  // --- Live-only RPCs still exist -----------------------------------------
  const functions = await db.query(`
    select
      to_regprocedure('public.has_role(uuid, text)') is not null as has_role,
      to_regprocedure('public.start_examination(uuid)') is not null as start_examination,
      to_regprocedure('public.submit_examination(uuid)') is not null as submit_examination,
      to_regprocedure('public.submit_competition_payment(text, text, text, uuid, integer, text)') is not null as submit_payment,
      to_regprocedure('public.sync_study_sessions(jsonb)') is not null as sync_study_sessions,
      to_regprocedure('public.register_for_competition(uuid)') is not null as register_for_competition,
      to_regprocedure('public.admin_send_notification(uuid, text, text, text)') is null as stale_notification_dropped,
      to_regprocedure('public.admin_send_notification(text, text, text, text, uuid, uuid[])') is not null as notification_rpc
  `);
  const fn = functions.rows[0];
  check(
    'live-only RPCs survive the migration',
    fn.has_role && fn.start_examination && fn.submit_examination
      && fn.submit_payment && fn.sync_study_sessions && fn.register_for_competition,
    JSON.stringify(fn),
  );

  const legacyExam = await db.query(`
    select
      to_regprocedure('public.get_student_academic_exam_feed()') is not null as feed,
      to_regprocedure('public.start_academic_exam(uuid)') is not null as start_exam,
      to_regprocedure('public.get_academic_exam_session(uuid)') is not null as session,
      to_regprocedure('public.save_academic_exam_answer(uuid, smallint, text)') is not null as save_answer,
      to_regprocedure('public.submit_academic_exam(uuid)') is not null as submit_exam
  `);
  check(
    'live academic-exam RPCs keep their signatures',
    Object.values(legacyExam.rows[0]).every(Boolean),
    JSON.stringify(legacyExam.rows[0]),
  );
  check('stale notification overload is removed', fn.stale_notification_dropped);
  check('rebuilt notification RPC is installed', fn.notification_rpc);
}
