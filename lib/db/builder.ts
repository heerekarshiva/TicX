import 'server-only';
import { getPool } from './pool';
import { getMeta, type Fk, type TableMeta } from './meta';

// A small, parameterised query builder over Neon Postgres. It keeps the
// chainable `.from('t').select().eq()...` style the app was written in, but
// every value is a bound parameter and every identifier is validated/quoted.

export type DbError = { message: string; code?: string; details?: string | null; hint?: string | null };
export type DbResult<T = any> = { data: T | null; error: DbError | null; count: number | null; status: number; statusText: string };

const IDENT = /^[A-Za-z_][A-Za-z0-9_]*$/;
const q = (s: string) => {
  if (!IDENT.test(s)) throw new Error(`Invalid identifier: ${s}`);
  return `"${s}"`;
};

function splitTop(s: string): string[] {
  const out: string[] = [];
  let depth = 0, cur = '', inQ = false;
  for (const ch of s) {
    if (ch === '"') inQ = !inQ;
    if (!inQ) {
      if (ch === '(') depth++;
      if (ch === ')') depth--;
      if (ch === ',' && depth === 0) { out.push(cur); cur = ''; continue; }
    }
    cur += ch;
  }
  if (cur.trim()) out.push(cur);
  return out.map((x) => x.trim()).filter(Boolean);
}

type SelItem =
  | { kind: 'star' }
  | { kind: 'col'; name: string; alias?: string }
  | { kind: 'embed'; alias: string; name: string; hint?: string; inner: boolean; children: SelItem[] };

function parseSelect(s: string): SelItem[] {
  const items: SelItem[] = [];
  for (const part of splitTop(s.replace(/\s+/g, ' '))) {
    if (part === '*') { items.push({ kind: 'star' }); continue; }
    const open = part.indexOf('(');
    if (open > -1 && part.endsWith(')')) {
      let head = part.slice(0, open).trim();
      const children = parseSelect(part.slice(open + 1, -1));
      let alias = '';
      const ci = head.indexOf(':');
      if (ci > -1) { alias = head.slice(0, ci); head = head.slice(ci + 1); }
      const bits = head.split('!');
      const name = bits[0];
      const inner = bits.includes('inner');
      const hint = bits.slice(1).find((b) => b !== 'inner' && b !== 'left');
      items.push({ kind: 'embed', alias: alias || name, name, hint, inner, children });
      continue;
    }
    const ci = part.indexOf(':');
    if (ci > -1) items.push({ kind: 'col', alias: part.slice(0, ci), name: part.slice(ci + 1) });
    else items.push({ kind: 'col', name: part });
  }
  return items;
}

type Rel = { many: boolean; childTable: string; childCol: string; parentCol: string };
function resolveRel(parent: string, e: Extract<SelItem, { kind: 'embed' }>, fks: Fk[]): Rel {
  const byCol = fks.find((f) => f.tbl === parent && f.col === e.name);
  if (byCol) return { many: false, childTable: byCol.refTbl, childCol: byCol.refCol, parentCol: byCol.col };
  const m2o = fks.filter((f) => f.tbl === parent && f.refTbl === e.name && (!e.hint || f.col === e.hint));
  if (m2o.length) return { many: false, childTable: e.name, childCol: m2o[0].refCol, parentCol: m2o[0].col };
  const o2m = fks.filter((f) => f.tbl === e.name && f.refTbl === parent && (!e.hint || f.col === e.hint));
  if (o2m.length) return { many: true, childTable: e.name, childCol: o2m[0].col, parentCol: o2m[0].refCol };
  throw new Error(`No relationship between ${parent} and ${e.name}`);
}

function selectList(table: string, items: SelItem[], a: string, fks: Fk[], ctr: { n: number }): { list: string; inner: string[] } {
  const parts: string[] = [];
  const inner: string[] = [];
  if (!items.length || items.some((i) => i.kind === 'star')) parts.push(`${a}.*`);
  for (const it of items) {
    if (it.kind === 'col') parts.push(`${a}.${q(it.name)}${it.alias ? ` as ${q(it.alias)}` : ''}`);
    if (it.kind === 'embed') {
      const rel = resolveRel(table, it, fks);
      const ca = `e${ctr.n++}`;
      const sub = selectList(rel.childTable, it.children, ca, fks, ctr);
      const where = `${ca}.${q(rel.childCol)} = ${a}.${q(rel.parentCol)}`;
      const innerWhere = sub.inner.length ? ` and ${sub.inner.join(' and ')}` : '';
      parts.push(
        rel.many
          ? `coalesce((select jsonb_agg(to_jsonb(x)) from (select ${sub.list} from ${q(rel.childTable)} ${ca} where ${where}${innerWhere}) x), '[]'::jsonb) as ${q(it.alias)}`
          : `(select to_jsonb(x) from (select ${sub.list} from ${q(rel.childTable)} ${ca} where ${where}${innerWhere} limit 1) x) as ${q(it.alias)}`
      );
      if (it.inner) inner.push(`exists (select 1 from ${q(rel.childTable)} i${ca} where i${ca}.${q(rel.childCol)} = ${a}.${q(rel.parentCol)})`);
    }
  }
  return { list: parts.join(', '), inner };
}

type Params = any[];
const norm = (v: any) => (v instanceof Date ? v.toISOString() : v);
const push = (p: Params, v: any) => { p.push(norm(v)); return `$${p.length}`; };

function parseInList(v: any): any[] {
  if (Array.isArray(v)) return v;
  const s = String(v).trim().replace(/^\(/, '').replace(/\)$/, '');
  return splitTop(s).map((x) => x.replace(/^"(.*)"$/, '$1'));
}

const OPS: Record<string, string> = { eq: '=', neq: '<>', gt: '>', gte: '>=', lt: '<', lte: '<=', like: 'like', ilike: 'ilike' };

function cond(col: string, op: string, val: any, p: Params, alias = 't'): string {
  const c = `${alias}.${q(col)}`;
  if (op === 'is') {
    const s = String(val).toLowerCase();
    if (s === 'null') return `${c} is null`;
    if (s === 'true') return `${c} is true`;
    if (s === 'false') return `${c} is false`;
    throw new Error(`Bad IS value: ${val}`);
  }
  if (op === 'in') {
    const list = parseInList(val);
    return list.length ? `${c} = any(${push(p, list)})` : 'false';
  }
  if (op === 'eq' && (val === null || val === 'null')) return val === null ? `${c} is null` : `${c} = ${push(p, val)}`;
  if (op === 'cs') return `${c} @> ${push(p, Array.isArray(val) ? val : parseInList(val))}`;
  if (op === 'ov') return `${c} && ${push(p, Array.isArray(val) ? val : parseInList(val))}`;
  const sqlOp = OPS[op];
  if (!sqlOp) throw new Error(`Unsupported operator: ${op}`);
  return `${c} ${sqlOp} ${push(p, val)}`;
}

// PostgREST-style or(): "a.eq.1,and(b.eq.2,c.is.null)"
function parseOr(expr: string, p: Params): string {
  return groupJoin('or', expr, p);
}
function groupJoin(kind: string, inner: string, p: Params): string {
  const parts = splitTop(inner).map((item) => {
    const g = item.match(/^(and|or)\((.*)\)$/s);
    if (g) return groupJoin(g[1], g[2], p);
    const m = item.match(/^([A-Za-z_][A-Za-z0-9_]*)\.(not\.)?([a-z]+)\.(.*)$/s);
    if (!m) throw new Error(`Bad filter: ${item}`);
    const sql = cond(m[1], m[3], m[4], p);
    return m[2] ? `not (${sql})` : sql;
  });
  return `(${parts.join(kind === 'and' ? ' and ' : ' or ')})`;
}

function toDbError(e: any): DbError {
  return { message: e?.message ?? String(e), code: e?.code, details: e?.detail ?? null, hint: e?.hint ?? null };
}

function prep(meta: TableMeta | undefined, col: string, v: any): any {
  if (v instanceof Date) return v.toISOString();
  const c = meta?.cols.get(col);
  if (v !== null && c && (c.type === 'jsonb' || c.type === 'json')) return JSON.stringify(v);
  if (v !== null && typeof v === 'object' && !Array.isArray(v)) return JSON.stringify(v);
  return v;
}

type Op = 'select' | 'insert' | 'update' | 'delete' | 'upsert';

export class QB<R = any[]> implements PromiseLike<DbResult<R>> {
  private op: Op = 'select';
  private cols = '*';
  private returning = false;
  private filters: ((p: Params) => string)[] = [];
  private orders: { col: string; asc: boolean; nulls?: 'first' | 'last' }[] = [];
  private lim: number | null = null;
  private off: number | null = null;
  private mode: 'many' | 'single' | 'maybe' = 'many';
  private countMode = false;
  private head = false;
  private payload: any = null;
  private onConflict?: string;
  private ignoreDup = false;

  constructor(private table: string) { q(table); }

  select(cols = '*', opts?: { count?: 'exact' | 'planned' | 'estimated'; head?: boolean }) {
    if (this.op === 'select') this.cols = cols; else { this.returning = true; this.cols = cols; }
    if (opts?.count) this.countMode = true;
    if (opts?.head) this.head = true;
    return this;
  }
  insert(rows: any, _opts?: any) { this.op = 'insert'; this.payload = rows; return this; }
  update(patch: any, _opts?: any) { this.op = 'update'; this.payload = patch; return this; }
  upsert(rows: any, opts?: { onConflict?: string; ignoreDuplicates?: boolean }) {
    this.op = 'upsert'; this.payload = rows; this.onConflict = opts?.onConflict; this.ignoreDup = !!opts?.ignoreDuplicates; return this;
  }
  delete(_opts?: any) { this.op = 'delete'; return this; }

  private f(op: string, col: string, val: any) { this.filters.push((p) => cond(col, op, val, p)); return this; }
  eq(col: string, val: any) { return this.f('eq', col, val); }
  neq(col: string, val: any) { return this.f('neq', col, val); }
  gt(col: string, val: any) { return this.f('gt', col, val); }
  gte(col: string, val: any) { return this.f('gte', col, val); }
  lt(col: string, val: any) { return this.f('lt', col, val); }
  lte(col: string, val: any) { return this.f('lte', col, val); }
  like(col: string, val: any) { return this.f('like', col, val); }
  ilike(col: string, val: any) { return this.f('ilike', col, val); }
  is(col: string, val: any) { return this.f('is', col, val); }
  in(col: string, vals: any) { return this.f('in', col, vals); }
  contains(col: string, val: any) { return this.f('cs', col, val); }
  overlaps(col: string, val: any) { return this.f('ov', col, val); }
  filter(col: string, op: string, val: any) { return this.f(op, col, val); }
  not(col: string, op: string, val: any) { this.filters.push((p) => `not (${cond(col, op, val, p)})`); return this; }
  or(expr: string) { this.filters.push((p) => parseOr(expr, p)); return this; }
  match(obj: Record<string, any>) { for (const [k, v] of Object.entries(obj)) this.eq(k, v); return this; }
  order(col: string, opts?: { ascending?: boolean; nullsFirst?: boolean }) {
    this.orders.push({ col, asc: opts?.ascending !== false, nulls: opts?.nullsFirst === undefined ? undefined : opts.nullsFirst ? 'first' : 'last' });
    return this;
  }
  limit(n: number) { this.lim = n; return this; }
  range(from: number, to: number) { this.off = from; this.lim = to - from + 1; return this; }
  single(): QB<any> { this.mode = 'single'; return this as any; }
  maybeSingle(): QB<any> { this.mode = 'maybe'; return this as any; }

  then<R1 = DbResult<R>, R2 = never>(
    onfulfilled?: ((value: DbResult<R>) => R1 | PromiseLike<R1>) | null,
    onrejected?: ((reason: any) => R2 | PromiseLike<R2>) | null
  ): Promise<R1 | R2> {
    return this.exec().then(onfulfilled, onrejected);
  }

  private async exec(): Promise<DbResult<R>> {
    try {
      const meta = await getMeta();
      const pool = getPool();
      const tmeta = meta.tables.get(this.table);
      if (!tmeta) throw new Error(`Unknown table: ${this.table}`);
      const p: Params = [];
      const items = parseSelect(this.cols);
      const ctr = { n: 1 };
      const where = () => (this.filters.length ? ' where ' + this.filters.map((fn) => fn(p)).join(' and ') : '');
      const orderSql = () =>
        this.orders.length
          ? ' order by ' + this.orders.map((o) => `r.${q(o.col)} ${o.asc ? 'asc' : 'desc'}${o.nulls ? ` nulls ${o.nulls}` : ''}`).join(', ')
          : '';
      let text = '';

      if (this.op === 'select') {
        const sl = selectList(this.table, items, 't', meta.fks, ctr);
        const w = where();
        const innerW = sl.inner.length ? (w ? ' and ' : ' where ') + sl.inner.join(' and ') : '';
        const ord = this.orders.length ? ' order by ' + this.orders.map((o) => `t.${q(o.col)} ${o.asc ? 'asc' : 'desc'}${o.nulls ? ` nulls ${o.nulls}` : ''}`).join(', ') : '';
        const lim = (this.mode === 'single' || this.mode === 'maybe') ? 2 : this.lim;
        const limSql = (lim !== null ? ` limit ${Math.max(0, Math.floor(lim))}` : '') + (this.off ? ` offset ${Math.floor(this.off)}` : '');
        const body = `from ${q(this.table)} t${w}${innerW}`;
        if (this.head) {
          const c = await pool.query(`select count(*)::int as n ${body}`, p);
          return { data: null, error: null, count: c.rows[0].n, status: 200, statusText: 'OK' };
        }
        text = `select ${sl.list} ${body}${ord}${limSql}`;
        const res = await pool.query(text, p);
        let count: number | null = null;
        if (this.countMode) {
          const c = await pool.query(`select count(*)::int as n ${body}`, p);
          count = c.rows[0].n;
        }
        return this.finish(res.rows, count);
      }

      if (this.filters.length === 0 && (this.op === 'update' || this.op === 'delete')) {
        throw new Error(`Refusing to ${this.op} "${this.table}" without a filter`);
      }

      let mutation = '';
      if (this.op === 'insert' || this.op === 'upsert') {
        const rows: any[] = Array.isArray(this.payload) ? this.payload : [this.payload];
        if (!rows.length) return { data: this.returning ? ([] as any) : null, error: null, count: null, status: 201, statusText: 'Created' };
        const colset: string[] = [];
        for (const r of rows) for (const k of Object.keys(r)) if (r[k] !== undefined && !colset.includes(k)) colset.push(k);
        if (!colset.length) { mutation = `insert into ${q(this.table)} default values`; }
        else {
          const values = rows.map((r) => '(' + colset.map((c) => (r[c] === undefined ? 'default' : push(p, prep(tmeta, c, r[c])))).join(', ') + ')').join(', ');
          mutation = `insert into ${q(this.table)} (${colset.map(q).join(', ')}) values ${values}`;
          if (this.op === 'upsert') {
            const target = (this.onConflict ? this.onConflict.split(',').map((s) => s.trim()) : tmeta.pk).map(q).join(', ');
            const upd = colset.filter((c) => !(this.onConflict ? this.onConflict.split(',').map((s) => s.trim()) : tmeta.pk).includes(c));
            mutation += this.ignoreDup || !upd.length ? ` on conflict (${target}) do nothing` : ` on conflict (${target}) do update set ${upd.map((c) => `${q(c)} = excluded.${q(c)}`).join(', ')}`;
          }
        }
      } else if (this.op === 'update') {
        const entries = Object.entries(this.payload ?? {}).filter(([, v]) => v !== undefined);
        if (!entries.length) throw new Error('Empty update payload');
        const set = entries.map(([k, v]) => `${q(k)} = ${push(p, prep(tmeta, k, v))}`).join(', ');
        mutation = `update ${q(this.table)} as t set ${set}${where()}`;
      } else {
        mutation = `delete from ${q(this.table)} as t${where()}`;
      }

      if (!this.returning) {
        await pool.query(mutation, p);
        return { data: null, error: null, count: null, status: this.op === 'insert' || this.op === 'upsert' ? 201 : 204, statusText: 'OK' };
      }
      const sl = selectList(this.table, items, 'r', meta.fks, ctr);
      text = `with r as (${mutation} returning ${this.op === 'update' || this.op === 'delete' ? 't' : q(this.table)}.*) select ${sl.list} from r${orderSql()}`;
      const res = await pool.query(text, p);
      return this.finish(res.rows, null);
    } catch (e) {
      return { data: null, error: toDbError(e), count: null, status: 400, statusText: 'Bad Request' };
    }
  }

  private finish(rows: any[], count: number | null): DbResult<R> {
    if (this.mode === 'many') return { data: rows as any, error: null, count, status: 200, statusText: 'OK' };
    if (rows.length === 1) return { data: rows[0], error: null, count, status: 200, statusText: 'OK' };
    if (rows.length === 0 && this.mode === 'maybe') return { data: null, error: null, count, status: 200, statusText: 'OK' };
    return {
      data: null,
      error: { message: 'JSON object requested, multiple (or no) rows returned', code: 'PGRST116', details: `The result contains ${rows.length} rows`, hint: null },
      count,
      status: 406,
      statusText: 'Not Acceptable'
    };
  }
}

export class RpcBuilder implements PromiseLike<DbResult<any>> {
  constructor(private fn: string, private args: Record<string, any> = {}) { q(fn); }
  single() { return this; }
  maybeSingle() { return this; }
  then<R1 = DbResult<any>, R2 = never>(
    onfulfilled?: ((value: DbResult<any>) => R1 | PromiseLike<R1>) | null,
    onrejected?: ((reason: any) => R2 | PromiseLike<R2>) | null
  ): Promise<R1 | R2> {
    return this.exec().then(onfulfilled, onrejected);
  }
  private async exec(): Promise<DbResult<any>> {
    try {
      const meta = await getMeta();
      const fm = meta.fns.get(this.fn);
      if (!fm) {
        return { data: null, error: { message: `Could not find the function public.${this.fn}`, code: 'PGRST202', details: null, hint: null }, count: null, status: 404, statusText: 'Not Found' };
      }
      const p: Params = [];
      const named: string[] = [];
      for (const [k, v] of Object.entries(this.args)) {
        if (v === undefined) continue;
        const decl = fm.args.find((a) => a.name === k);
        if (!decl) throw new Error(`Function ${this.fn} has no argument ${k}`);
        const val = decl.type === 'jsonb' || decl.type === 'json' ? (v === null ? null : JSON.stringify(v)) : norm(v);
        p.push(val);
        named.push(`${q(k)} => $${p.length}::${decl.type}`);
      }
      const res = await getPool().query(`select * from ${q(this.fn)}(${named.join(', ')})`, p);
      let data: any;
      if (fm.retType === 'void') data = null;
      else if (fm.retSet) data = res.rows;
      else if (fm.retComposite) data = res.rows[0] ?? null;
      else data = res.rows[0] ? Object.values(res.rows[0])[0] : null;
      return { data, error: null, count: null, status: 200, statusText: 'OK' };
    } catch (e) {
      return { data: null, error: toDbError(e), count: null, status: 400, statusText: 'Bad Request' };
    }
  }
}
