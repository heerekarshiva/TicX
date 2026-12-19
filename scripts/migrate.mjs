// Applies neon/migrations/*.sql to DATABASE_URL, once each, in order.
//   npm run db:migrate           apply pending migrations
//   npm run db:migrate -- --seed also load neon/seed.sql (development data)
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');

// Minimal .env loader (no dependency): .env.local then .env, real env wins.
for (const f of ['.env.local', '.env']) {
  const p = join(root, f);
  if (!existsSync(p)) continue;
  for (const line of readFileSync(p, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
    if (m && process.env[m[1]] === undefined) process.env[m[1]] = m[2].replace(/^['"]|['"]$/g, '');
  }
}

const url = process.env.DATABASE_URL;
if (!url) { console.error('DATABASE_URL is not set.'); process.exit(1); }
const local = /localhost|127\.0\.0\.1/.test(url);
const client = new pg.Client({ connectionString: url, ssl: local ? undefined : { rejectUnauthorized: true } });

await client.connect();
try {
  await client.query(`create table if not exists _migrations (name text primary key, applied_at timestamptz not null default now())`);
  const done = new Set((await client.query('select name from _migrations')).rows.map((r) => r.name));
  const dir = join(root, 'neon', 'migrations');
  const files = readdirSync(dir).filter((f) => f.endsWith('.sql')).sort();
  for (const f of files) {
    if (done.has(f)) { console.log(`skip   ${f}`); continue; }
    console.log(`apply  ${f}`);
    await client.query('begin');
    try {
      await client.query(readFileSync(join(dir, f), 'utf8'));
      await client.query('insert into _migrations (name) values ($1)', [f]);
      await client.query('commit');
    } catch (e) {
      await client.query('rollback');
      console.error(`FAILED ${f}: ${e.message}`);
      process.exit(1);
    }
  }
  if (process.argv.includes('--seed')) {
    console.log('apply  seed.sql');
    await client.query(readFileSync(join(root, 'neon', 'seed.sql'), 'utf8'));
  }
  console.log('Migrations up to date.');
} finally {
  await client.end();
}
