import 'server-only';
import { db } from './index';

// Server-only database handle (Neon Postgres). There is no row-level security
// layer any more: every route authenticates the caller with Clerk first and
// scopes its queries to that user's id explicitly.
export function createAdminClient() {
  return db;
}
