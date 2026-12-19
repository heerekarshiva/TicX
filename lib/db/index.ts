import 'server-only';
import { QB, RpcBuilder } from './builder';
import { storageFrom } from './storage';

export class Db {
  from(table: string): QB { return new QB(table); }
  rpc(fn: string, args?: Record<string, any>): RpcBuilder { return new RpcBuilder(fn, args); }
  storage = { from: storageFrom };
}
export const db = new Db();
