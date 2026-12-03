// SQL test entry point: `npm run test:sql`
//
// Runs the schema twice, because the rebuild must support two shapes:
//
// 1. Clean install: SETUP.sql + PHASES_3_6_SETUP.sql + every migration.
// 2. Live upgrade: a read-only snapshot of the production catalog
//    (fixtures/live-shape.sql) + the rebuild migrations only.
//
// Each scenario replays its migration chain three times to prove idempotency,
// runs the delivered post-migration verification script, seeds a small
// fixture, and executes the functional assertions in smoke.mjs.
//
// This does not replace testing against the live project. It catches the
// mistakes that are expensive to find there: syntax, ordering, missing
// dependencies, non-idempotent DDL, and wrong function logic.

import {
  bootstrapFiles,
  createDatabase,
  failureCount,
  liveShapeFixture,
  migrationFiles,
  rebuildMigrationFiles,
  runFile,
} from './lib.mjs';
import { run as runSmoke, seed } from './smoke.mjs';
import { prepareLiveData, verifyLiveData } from './live-preservation.mjs';

const PASSES = 3;

async function runScenario(label, setupFiles, migrations, { preserve = false } = {}) {
  console.log(`\n=== ${label} ===`);
  const db = await createDatabase();

  try {
    console.log('--- setup (once) ---');
    for (const file of setupFiles) {
      if (!(await runFile(db, file))) return false;
    }

    if (preserve) await prepareLiveData(db);

    for (let pass = 1; pass <= PASSES; pass++) {
      console.log(`--- migration pass ${pass} of ${PASSES} ---`);
      for (const file of migrations) {
        if (!(await runFile(db, file))) return false;
      }
    }

    if (preserve) {
      console.log('--- data preservation ---');
      await verifyLiveData(db);
    }

    // The post-migration verification script is delivered to operators; run it
    // here so a broken check is caught before it reaches them.
    console.log('--- verification script ---');
    if (!(await runFile(db, 'docs/sql/10_post_migration_verification.sql'))) return false;

    console.log('--- functional tests ---');
    await seed(db);
    await runSmoke(db);
    return true;
  } finally {
    if (typeof db.close === 'function') await db.close();
  }
}

try {
  const cleanOk = await runScenario('clean install shape', bootstrapFiles, migrationFiles);
  if (!cleanOk) process.exit(1);

  const liveOk = await runScenario(
    'live-shaped upgrade',
    [liveShapeFixture],
    rebuildMigrationFiles,
    { preserve: true },
  );
  if (!liveOk) process.exit(1);

  const failures = failureCount();
  console.log(failures === 0 ? '\nALL SQL TESTS PASSED' : `\n${failures} SQL TEST(S) FAILED`);
  process.exit(failures === 0 ? 0 : 1);
} catch (error) {
  // PGlite prints a large module stack; the message is the useful part.
  console.error(`\nSQL TEST RUN ABORTED: ${error.message}`);
  process.exit(1);
}
