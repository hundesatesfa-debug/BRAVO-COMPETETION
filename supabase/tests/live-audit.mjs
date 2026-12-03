// Read-only live schema audit.
//
// Resolves the connection string and password from, in order:
//   URL:      SUPABASE_DB_URL              → supabase/.temp/pooler-url
//   password: URL password → SUPABASE_DB_PASSWORD → supabase/.temp/db-password
//
// Then runs docs/sql/00_live_schema_audit.sql statement by statement and writes
// every result set to docs/sql/live_audit_output.txt. Set AUDIT_SQL_FILE to run
// a different read-only audit file.
//
// Safety:
//   - the whole run happens inside one read-only transaction (pinned backend,
//     writes rejected), with a savepoint per statement;
//   - every statement must start with a read-only keyword;
//   - credentials are never printed, and are scrubbed from errors and output.
//
// Run with: npm run audit:live

import fs from 'node:fs';
import path from 'node:path';
import { Client } from 'pg';
import { repoRoot, splitStatements } from './lib.mjs';

const tempDir = path.join(repoRoot, 'supabase', '.temp');
const urlFile = path.join(tempDir, 'pooler-url');
const passwordFile = path.join(tempDir, 'db-password');
// AUDIT_SQL_FILE lets an operator run a different (still read-only) audit file.
const auditFile = process.env.AUDIT_SQL_FILE
  ? path.resolve(repoRoot, process.env.AUDIT_SQL_FILE)
  : path.join(repoRoot, 'docs', 'sql', '00_live_schema_audit.sql');
const outFile = path.join(repoRoot, 'docs', 'sql', 'live_audit_output.txt');

const READ_ONLY_KEYWORDS = new Set(['select', 'with', 'do', 'show', 'explain', 'table', 'values']);

function fail(message) {
  console.error(`\nAudit aborted: ${message}\n`);
  process.exitCode = 1;
}

function readFileIfPresent(file) {
  return fs.existsSync(file) ? fs.readFileSync(file, 'utf8').trim() : '';
}

function safeDecode(value) {
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}

function resolveConnection() {
  const rawUrl = process.env.SUPABASE_DB_URL || readFileIfPresent(urlFile);
  if (!rawUrl) {
    return {
      error:
        'no database URL. Set SUPABASE_DB_URL or link the project '
        + '(supabase/.temp/pooler-url is missing).',
    };
  }

  let parsed;
  try {
    parsed = new URL(rawUrl);
  } catch {
    return { error: 'the database URL is not a valid postgres:// connection string.' };
  }

  if (!['postgres:', 'postgresql:'].includes(parsed.protocol)) {
    return { error: `unsupported URL scheme "${parsed.protocol}"; expected postgres://.` };
  }

  // URL.password is percent-encoded; decode it so the same raw value is used
  // for both the connection and error scrubbing.
  const fromUrl = parsed.password ? safeDecode(parsed.password) : '';
  const password = fromUrl
    || process.env.SUPABASE_DB_PASSWORD
    || readFileIfPresent(passwordFile);

  if (!password) {
    return {
      error:
        'no database password. Set SUPABASE_DB_PASSWORD or write it to '
        + 'supabase/.temp/db-password.',
    };
  }

  // Encode exactly once. Node's URL setter leaves "%" alone, so passing an
  // already-encoded value through unchanged would corrupt passwords with "%".
  parsed.password = encodeURIComponent(password);
  return { parsed, password };
}

/** Removes the password, raw and encoded, from anything printed or written. */
function scrub(value, password) {
  let text = String(value);
  if (!password) return text;

  // Never log the URL or password in the first place; this is defence in
  // depth. Short values are skipped because replacing them globally would
  // mangle every result row, and they are not present in any message we emit.
  for (const secret of new Set([password, encodeURIComponent(password)])) {
    if (secret && secret.length >= 6) text = text.split(secret).join('***');
  }
  return text;
}

function describeConnectionError(error, parsed, password) {
  const code = error.code || '';
  if (code === '28P01' || /password authentication failed/i.test(error.message || '')) {
    return `authentication failed for ${parsed.hostname}. Check the database password.`;
  }
  if (code === '28000') return `the server rejected the connection (${scrub(error.message, password)}).`;
  if (code === 'ENOTFOUND') return `host ${parsed.hostname} was not found. Check the project URL.`;
  if (code === 'ECONNREFUSED') return `connection refused by ${parsed.hostname}:${parsed.port}.`;
  if (code === 'ETIMEDOUT' || code === 'ECONNRESET') {
    return `could not reach ${parsed.hostname}:${parsed.port} (${code}).`;
  }
  return scrub(error.message || 'unknown connection error', password);
}

const resolved = resolveConnection();
if (resolved.error) {
  fail(resolved.error);
} else if (!fs.existsSync(auditFile)) {
  fail(`audit script not found at ${path.relative(repoRoot, auditFile)}.`);
} else {
  await runAudit(resolved.parsed, resolved.password);
}

async function runAudit(parsed, password) {
  const isLocal = ['localhost', '127.0.0.1', '::1'].includes(parsed.hostname);
  const sslMode = parsed.searchParams.get('sslmode');
  const useSsl = sslMode === 'disable' ? false : sslMode ? true : !isLocal;

  const client = new Client({
    connectionString: parsed.toString(),
    ssl: useSsl ? { rejectUnauthorized: false } : false,
    connectionTimeoutMillis: 15000,
    statement_timeout: 30000,
    query_timeout: 60000,
    application_name: 'bravo-schema-audit',
  });

  // Without this, a dropped connection would print an unhandled 'error' on top
  // of our own message.
  client.on('error', (error) => {
    console.error(scrub(`Connection error: ${error.message}`, password));
  });

  const lines = [];
  const notices = [];
  const failures = [];

  function recordFailure(failure) {
    failures.push(failure);
    log(
      `FAILED statement ${failure.statement} (${failure.label}): `
      + `SQLSTATE ${failure.sqlstate} — ${failure.message}`,
    );
    if (failure.detail) log(`DETAIL: ${failure.detail}`);
    if (failure.hint) log(`HINT: ${failure.hint}`);
  }

  function log(text = '') {
    const safe = scrub(text, password);
    lines.push(safe);
    console.log(safe);
  }

  client.on('notice', (notice) => {
    notices.push(scrub(notice.message, password));
  });

  try {
    await client.connect();
  } catch (error) {
    await client.end().catch(() => {});
    fail(describeConnectionError(error, parsed, password));
    return;
  }

  log('# BR@VO live schema audit');
  log(`Generated: ${new Date().toISOString()}`);
  // Host and database only: never the user, never the password.
  log(`Target: ${parsed.hostname}:${parsed.port}${parsed.pathname}`);
  log('');

  // Hard guarantee: one read-only transaction pins a single backend (even
  // behind a transaction-mode pooler) and rejects every write. Savepoints keep
  // one failing statement from aborting the whole audit.
  try {
    await client.query('BEGIN READ ONLY');
    const check = await client.query('SHOW transaction_read_only');
    if (check.rows[0]?.transaction_read_only !== 'on') {
      throw new Error('the server did not accept read-only mode');
    }
  } catch (error) {
    await client.end().catch(() => {});
    fail(`could not enable read-only mode: ${scrub(error.message, password)}`);
    return;
  }

  log('Session is read-only. Running audit.');
  log('');

  const statements = splitStatements(fs.readFileSync(auditFile, 'utf8'));
  let connectionLost = false;

  for (const [index, statement] of statements.entries()) {
    const body = statement.replace(/^(?:\s*--[^\n]*\n)*/, '').trim();
    if (!body) continue;

    const label = (statement.match(/^--\s*(.+)$/m) || [])[1] || `statement ${index + 1}`;
    const head = body.split(/\s+/)[0].toLowerCase();

    log(`## ${index + 1}. ${label}`);

    if (!READ_ONLY_KEYWORDS.has(head)) {
      recordFailure({
        statement: index + 1,
        label,
        sqlstate: 'REFUSED',
        message: `statement starts with "${head}", which is not read-only`,
        detail: null,
        hint: null,
      });
      log('');
      continue;
    }

    try {
      await client.query('SAVEPOINT audit_statement');
      const result = await client.query(statement);
      await client.query('RELEASE SAVEPOINT audit_statement');
      const sets = Array.isArray(result) ? result : [result];
      const last = sets[sets.length - 1];
      if (last?.rows?.length) {
        log('```json');
        log(JSON.stringify(last.rows, null, 2));
        log('```');
      } else {
        log('(no rows)');
      }
    } catch (error) {
      recordFailure({
        statement: index + 1,
        label,
        sqlstate: error.code || 'unknown',
        message: scrub(error.message || 'unknown error', password),
        detail: error.detail ? scrub(error.detail, password) : null,
        hint: error.hint ? scrub(error.hint, password) : null,
      });
      try {
        await client.query('ROLLBACK TO SAVEPOINT audit_statement');
        log('Recovered at savepoint; continuing with the next statement.');
      } catch {
        connectionLost = true;
        log('Savepoint rollback failed; the connection was lost.');
      }
    }
    log('');

    if (connectionLost) break;
  }

  if (failures.length > 0) {
    log('## Failures');
    log('```json');
    log(JSON.stringify(failures, null, 2));
    log('```');
    log('');
  }

  if (notices.length > 0) {
    log('## Notices');
    log('```');
    for (const notice of notices) log(`NOTICE ${notice}`);
    log('```');
  }

  // Nothing was written; roll back rather than commit.
  await client.query('ROLLBACK').catch(() => {});
  await client.end().catch(() => {});

  // Final scrub before the file leaves memory.
  fs.writeFileSync(outFile, scrub(lines.join('\n'), password), 'utf8');
  console.log(`Wrote ${path.relative(repoRoot, outFile)}`);

  if (failures.length > 0) {
    const summary = failures
      .map((failure) => `#${failure.statement} ${failure.sqlstate}`)
      .join(', ');
    fail(
      `${failures.length} audit statement(s) failed (${summary}). `
      + `See ${path.relative(repoRoot, outFile)}.`,
    );
  } else {
    console.log(`Audit completed without errors (${statements.length} statements).`);
  }
}
