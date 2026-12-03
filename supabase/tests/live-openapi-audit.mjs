// Read-only live audit through PostgREST's OpenAPI description.
//
// Needs no database password: it uses the publishable key from .env.local,
// which is already shipped to the browser. It reveals the exposed tables,
// their columns and the RPC signatures. It does NOT reveal function bodies,
// RLS policies, grants or indexes — use the SQL audit for those.
//
// Run with: npm run audit:openapi

import fs from 'node:fs';
import path from 'node:path';
import { repoRoot } from './lib.mjs';

function readEnv(file) {
  const env = {};
  for (const line of fs.readFileSync(file, 'utf8').split(/\r?\n/)) {
    const match = line.match(/^\s*([A-Za-z0-9_]+)\s*=\s*(.*)$/);
    if (match) env[match[1]] = match[2].trim().replace(/^["']|["']$/g, '');
  }
  return env;
}

const env = readEnv(path.join(repoRoot, '.env.local'));
const url = env.VITE_SUPABASE_URL;
const key = env.VITE_SUPABASE_PUBLISHABLE_KEY || env.VITE_SUPABASE_ANON_KEY;

if (!url || !key) {
  console.error('VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY are required in .env.local');
  process.exit(1);
}

const response = await fetch(`${url.replace(/\/$/, '')}/rest/v1/`, {
  headers: {
    apikey: key,
    Authorization: `Bearer ${key}`,
    Accept: 'application/openapi+json',
  },
});

if (!response.ok) {
  console.error(`PostgREST returned ${response.status}: ${(await response.text()).slice(0, 300)}`);
  process.exit(1);
}

const spec = await response.json();
const paths = spec.paths || {};
const definitions = spec.definitions || {};

const tables = [];
const rpcs = [];

for (const [route, methods] of Object.entries(paths)) {
  const name = route.replace(/^\//, '');
  if (name === '' || name === 'rpc') continue;

  if (name.startsWith('rpc/')) {
    const fn = name.slice(4);
    const post = methods.post || {};
    const params = (post.parameters || [])
      .filter((parameter) => parameter.in === 'body')
      .flatMap((parameter) => {
        const schema = parameter.schema || {};
        const properties = schema.properties || {};
        return Object.entries(properties).map(([paramName, paramSchema]) => ({
          name: paramName,
          type: paramSchema.type || paramSchema.format || 'unknown',
          required: Array.isArray(schema.required) && schema.required.includes(paramName),
        }));
      });
    rpcs.push({ name: fn, params });
  } else {
    const definition = definitions[name] || {};
    const properties = definition.properties || {};
    tables.push({
      name,
      columns: Object.entries(properties).map(([column, schema]) => ({
        name: column,
        type: schema.format || schema.type || 'unknown',
      })),
    });
  }
}

const out = {
  generatedAt: new Date().toISOString(),
  target: url,
  tableCount: tables.length,
  rpcCount: rpcs.length,
  tables,
  rpcs,
};

const jsonFile = path.join(repoRoot, 'docs', 'sql', 'live_openapi.json');
fs.writeFileSync(jsonFile, JSON.stringify(out, null, 2), 'utf8');

const lines = [
  '# Live PostgREST surface',
  '',
  `Generated: ${out.generatedAt}`,
  `Target: ${url}`,
  '',
  `Tables/views exposed: ${tables.length}. RPCs exposed: ${rpcs.length}.`,
  '',
  'This is metadata only: no function bodies, RLS policies, grants or indexes.',
  'Run `npm run audit:live` with a database password for the full picture.',
  '',
  '## RPCs',
  '',
  '| Function | Parameters |',
  '|---|---|',
  ...rpcs
    .sort((a, b) => a.name.localeCompare(b.name))
    .map(
      (rpc) =>
        `| \`${rpc.name}\` | ${rpc.params
          .map((p) => `${p.name} ${p.type}${p.required ? '' : '?'}`)
          .join(', ')} |`,
    ),
  '',
  '## Tables',
  '',
  ...tables
    .sort((a, b) => a.name.localeCompare(b.name))
    .map((table) => `- \`${table.name}\` (${table.columns.length} columns)`),
  '',
];

const mdFile = path.join(repoRoot, 'docs', 'sql', 'live_openapi.md');
fs.writeFileSync(mdFile, lines.join('\n'), 'utf8');

console.log(`Tables/views: ${tables.length}, RPCs: ${rpcs.length}`);
console.log(`Wrote ${path.relative(repoRoot, jsonFile)} and ${path.relative(repoRoot, mdFile)}`);
