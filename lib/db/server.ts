import 'server-only';
import { db, Db } from './index';
import { getAuthUser } from '@/lib/auth/user';

// Drop-in for the old per-request Supabase client: same `auth.getUser()` shape,
// backed by Clerk. Queries are NOT row-level-secured — callers must filter by
// the authenticated user's id (see getAuthUser).
export function createServerDb() {
  const handle: Db & { auth: { getUser: () => Promise<{ data: { user: { id: string; email: string | null } | null }; error: null }> } } = Object.assign(
    Object.create(db),
    {
      auth: {
        async getUser() {
          const u = await getAuthUser();
          return { data: { user: u ? { id: u.id, email: u.email } : null }, error: null as null };
        }
      }
    }
  );
  return handle;
}
