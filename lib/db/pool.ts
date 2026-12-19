import 'server-only';
import { Pool, types } from 'pg';

// Return the same JSON shapes the app was written against: numbers for
// numeric/bigint, ISO strings for timestamps, plain strings for dates.
types.setTypeParser(1700, (v) => parseFloat(v)); // numeric
types.setTypeParser(20, (v) => Number(v)); // bigint / count(*)
types.setTypeParser(1184, (v) => new Date(v).toISOString()); // timestamptz
types.setTypeParser(1114, (v) => new Date(v.replace(' ', 'T') + 'Z').toISOString()); // timestamp
types.setTypeParser(1082, (v) => v); // date

declare global {
  // eslint-disable-next-line no-var
  var __neonPool: Pool | undefined;
}

export function getPool(): Pool {
  if (!globalThis.__neonPool) {
    const connectionString = process.env.DATABASE_URL;
    if (!connectionString) throw new Error('DATABASE_URL is not set (Neon connection string).');
    const local = /localhost|127\.0\.0\.1|\/tmp/.test(connectionString);
    globalThis.__neonPool = new Pool({
      connectionString,
      ssl: local ? undefined : { rejectUnauthorized: true },
      max: Number(process.env.DATABASE_POOL_MAX ?? 5),
      idleTimeoutMillis: 10_000,
      connectionTimeoutMillis: 10_000
    });
    globalThis.__neonPool.on('error', (e) => console.error('[db] pool error', e.message));
  }
  return globalThis.__neonPool;
}
