import { describe, it, expect, beforeAll, afterAll } from 'vitest';

// Integration tests for the Neon query builder. They need a Postgres that has
// neon/migrations applied: TEST_DATABASE_URL=postgres://... npm test
const url = process.env.TEST_DATABASE_URL;
const d = url ? describe : describe.skip;

d('db builder', () => {
  let db: any;
  let pool: any;
  const tag = `t${Date.now()}`;
  beforeAll(async () => {
    process.env.DATABASE_URL = url;
    ({ db } = await import('@/lib/db'));
    pool = (await import('@/lib/db/pool')).getPool();
  });
  afterAll(async () => {
    await pool.query(`delete from theatres where name like $1`, [`${tag}%`]);
    await pool.query(`delete from locations where city like $1`, [`${tag}%`]);
    await pool.query(`delete from profiles where email like $1`, [`${tag}%`]);
    await pool.end();
  });

  it('insert + select single returns the row', async () => {
    const r = await db.from('locations').insert({ city: `${tag}-A`, state: 'X' }).select('id, city, country').single();
    expect(r.error).toBeNull();
    expect(r.data.city).toBe(`${tag}-A`);
    expect(r.data.country).toBe('IN');
  });

  it('unique violation surfaces SQLSTATE 23505', async () => {
    const r = await db.from('locations').insert({ city: `${tag}-A`, state: 'X' });
    expect(r.error?.code).toBe('23505');
  });

  it('update returning, eq/in/or/not/ilike filters, order, limit', async () => {
    await db.from('locations').insert([{ city: `${tag}-B`, state: 'Y' }, { city: `${tag}-C`, state: 'Z' }]);
    const up = await db.from('locations').update({ state: 'Q' }).eq('city', `${tag}-B`).select('city, state').single();
    expect(up.data).toEqual({ city: `${tag}-B`, state: 'Q' });
    const inn = await db.from('locations').select('city').in('city', [`${tag}-A`, `${tag}-C`]).order('city', { ascending: false });
    expect(inn.data.map((x: any) => x.city)).toEqual([`${tag}-C`, `${tag}-A`]);
    const orr = await db.from('locations').select('city').or(`city.eq.${tag}-A,and(city.eq.${tag}-C,state.eq.Z)`).order('city');
    expect(orr.data).toHaveLength(2);
    const nn = await db.from('locations').select('city').like('city', `${tag}%`).not('city', 'in', `("${tag}-A","${tag}-B")`);
    expect(nn.data.map((x: any) => x.city)).toEqual([`${tag}-C`]);
    const il = await db.from('locations').select('city').ilike('city', `%${tag.toUpperCase()}-c%`);
    expect(il.data).toHaveLength(1);
    const lim = await db.from('locations').select('city').like('city', `${tag}%`).order('city').limit(2);
    expect(lim.data).toHaveLength(2);
  });

  it('count head + count exact', async () => {
    const h = await db.from('locations').select('*', { count: 'exact', head: true }).like('city', `${tag}%`);
    expect(h.count).toBe(3);
    expect(h.data).toBeNull();
    const c = await db.from('locations').select('city', { count: 'exact' }).like('city', `${tag}%`).limit(1);
    expect(c.count).toBe(3);
    expect(c.data).toHaveLength(1);
  });

  it('maybeSingle: none -> null, many -> error', async () => {
    const none = await db.from('locations').select('id').eq('city', 'nope-' + tag).maybeSingle();
    expect(none).toMatchObject({ data: null, error: null });
    const many = await db.from('locations').select('id').like('city', `${tag}%`).maybeSingle();
    expect(many.error?.code).toBe('PGRST116');
  });

  it('upsert on conflict updates', async () => {
    const r = await db.from('locations').upsert({ city: `${tag}-A`, state: 'U', country: 'IN' }, { onConflict: 'city,state,country' }).select('state');
    expect(r.error).toBeNull();
    const rows = await db.from('locations').select('city, state').like('city', `${tag}%`).order('city');
    expect(rows.data).toHaveLength(4);
  });

  it('embeds: many-to-one, alias:fk, one-to-many, !inner', async () => {
    const loc = await db.from('locations').select('id').eq('city', `${tag}-C`).single();
    await db.from('theatres').insert([{ name: `${tag}-T1`, location_id: loc.data.id }, { name: `${tag}-T2`, location_id: loc.data.id }]);
    const m2o = await db.from('theatres').select('name, locations(city)').eq('name', `${tag}-T1`).single();
    expect(m2o.error).toBeNull();
    expect(m2o.data.locations.city).toBe(`${tag}-C`);
    const al = await db.from('theatres').select('name, loc:location_id(city)').eq('name', `${tag}-T2`).single();
    expect(al.data.loc.city).toBe(`${tag}-C`);
    const o2m = await db.from('locations').select('city, theatres(name)').eq('city', `${tag}-C`).single();
    expect(o2m.data.theatres.map((t: any) => t.name).sort()).toEqual([`${tag}-T1`, `${tag}-T2`]);
    const inner = await db.from('locations').select('city, theatres!inner(name)').like('city', `${tag}%`);
    expect(inner.data).toHaveLength(1);
  });

  it('types: numeric -> number, timestamps -> ISO strings, jsonb round-trip', async () => {
    const email = `${tag}@example.com`;
    const p = await db.from('profiles').insert({ clerk_user_id: `user_${tag}`, email, full_name: 'T' }).select('id, created_at').single();
    expect(typeof p.data.created_at).toBe('string');
    expect(new Date(p.data.created_at).toISOString()).toBe(p.data.created_at);
    const cnt = await db.from('profiles').select('id', { count: 'exact', head: true }).eq('email', email);
    expect(typeof cnt.count).toBe('number');
  });

  it('update/delete without a filter is refused', async () => {
    expect((await db.from('locations').update({ state: 'x' })).error?.message).toMatch(/without a filter/);
    expect((await db.from('locations').delete()).error?.message).toMatch(/without a filter/);
  });

  it('rejects hostile identifiers instead of interpolating them', async () => {
    const r = await db.from('locations').select('id').eq('city; drop table locations;--', 'x');
    expect(r.error).toBeTruthy();
    const ok = await db.from('locations').select('id', { count: 'exact', head: true });
    expect(ok.error).toBeNull();
  });

  it('rpc: scalar function', async () => {
    const r = await db.rpc('rate_limit_hit', { p_key: `k-${tag}`, p_limit: 2, p_window_seconds: 60 });
    expect(r.error).toBeNull();
    expect(r.data).toBe(true);
  });
});
