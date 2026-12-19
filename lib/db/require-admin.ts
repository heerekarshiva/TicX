import 'server-only';
import { getAuthUser } from '@/lib/auth/user';
import { createAdminClient } from '@/lib/db/admin';

// Every admin route calls this first. Re-verifies profiles.role = 'admin'
// server-side from the database, independent of any client-side check.
export async function requireAdmin() {
  const user = await getAuthUser();
  if (!user) return { error: 'Not authenticated' as const, status: 401 as const, user: null, admin: null };
  if (user.role !== 'admin') return { error: 'Admin access required' as const, status: 403 as const, user: null, admin: null };
  return { error: null, status: 200 as const, user: { id: user.id, email: user.email }, admin: createAdminClient() };
}
