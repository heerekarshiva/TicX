import 'server-only';
import { getPool } from './pool';

export type Fk = { tbl: string; col: string; refTbl: string; refCol: string };
export type TableMeta = { cols: Map<string, { type: string; isArray: boolean }>; pk: string[] };
export type FnMeta = { retSet: boolean; retType: string; retComposite: boolean; args: { name: string; type: string }[] };

type Meta = { fks: Fk[]; tables: Map<string, TableMeta>; fns: Map<string, FnMeta> };
let cache: Promise<Meta> | null = null;

async function load(): Promise<Meta> {
  const pool = getPool();
  const [fkRes, colRes, pkRes, fnRes] = await Promise.all([
    pool.query(`select c.conrelid::regclass::text as tbl, a.attname as col, c.confrelid::regclass::text as ref_tbl, af.attname as ref_col
      from pg_constraint c
      join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
      join pg_attribute af on af.attrelid = c.confrelid and af.attnum = c.confkey[1]
      where c.contype = 'f' and array_length(c.conkey, 1) = 1 and c.connamespace = 'public'::regnamespace`),
    pool.query(`select table_name, column_name, data_type, udt_name from information_schema.columns where table_schema = 'public'`),
    pool.query(`select c.conrelid::regclass::text as tbl, a.attname as col
      from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
      where c.contype = 'p' and c.connamespace = 'public'::regnamespace`),
    pool.query(`select p.proname, p.proretset, t.typname as rettype, t.typtype as rettyptype, p.proargnames,
        (select array_agg(format_type(x, null) order by ord) from unnest(p.proargtypes::oid[]) with ordinality as u(x, ord)) as argtypes
      from pg_proc p join pg_type t on t.oid = p.prorettype
      where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'`)
  ]);
  const tables = new Map<string, TableMeta>();
  for (const r of colRes.rows) {
    const t = tables.get(r.table_name) ?? { cols: new Map(), pk: [] };
    t.cols.set(r.column_name, { type: r.data_type === 'ARRAY' ? r.udt_name : r.data_type, isArray: r.data_type === 'ARRAY' });
    tables.set(r.table_name, t);
  }
  for (const r of pkRes.rows) tables.get(r.tbl)?.pk.push(r.col);
  const fns = new Map<string, FnMeta>();
  for (const r of fnRes.rows) {
    const names: string[] = r.proargnames ?? [];
    const types: string[] = r.argtypes ?? [];
    fns.set(r.proname, {
      retSet: r.proretset,
      retType: r.rettype,
      retComposite: r.rettyptype === 'c' || r.rettype === 'record',
      args: types.map((type, i) => ({ name: names[i] ?? '', type }))
    });
  }
  return { fks: fkRes.rows.map((r) => ({ tbl: r.tbl, col: r.col, refTbl: r.ref_tbl, refCol: r.ref_col })), tables, fns };
}

export function getMeta(): Promise<Meta> {
  if (!cache) cache = load().catch((e) => { cache = null; throw e; });
  return cache;
}
export function resetMetaCache() { cache = null; }
