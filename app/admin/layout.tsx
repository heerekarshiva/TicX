import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import { NOINDEX } from '@/lib/seo';
import { getAuthUser } from '@/lib/auth/user';

// Private/transactional area: never shown in search results.
export const metadata: Metadata = NOINDEX;

// Server-side admin gate (profiles.role). Every /api/admin/* route re-checks
// with requireAdmin(); this just keeps non-admins out of the pages.
export default async function Layout({ children }: { children: React.ReactNode }) {
  const user = await getAuthUser();
  if (!user) redirect('/login?redirectTo=/admin');
  if (user.role !== 'admin') redirect('/home');
  return children;
}
