import 'server-only';
import { cache } from 'react';
import { auth, currentUser } from '@clerk/nextjs/server';
import { db } from '@/lib/db';

export type AuthUser = { id: string; clerkId: string; email: string | null; role: 'user' | 'admin' };

// Resolves the signed-in Clerk user to our internal profile row (profiles.id is
// the uuid every foreign key in the schema points at). Creates the row on first
// sight so the app works even before the Clerk webhook has fired.
export const getAuthUser = cache(async (): Promise<AuthUser | null> => {
  const { userId } = await auth();
  if (!userId) return null;

  const found = await db.from('profiles').select('id, email, role').eq('clerk_user_id', userId).maybeSingle();
  if (found.data) return { id: found.data.id, clerkId: userId, email: found.data.email ?? null, role: found.data.role };

  const cu = await currentUser();
  if (!cu) return null;
  const email = cu.primaryEmailAddress?.emailAddress ?? cu.emailAddresses[0]?.emailAddress ?? null;
  const fullName = [cu.firstName, cu.lastName].filter(Boolean).join(' ') || cu.username || (email ? email.split('@')[0] : null);

  const ins = await db
    .from('profiles')
    .insert({ clerk_user_id: userId, email, full_name: fullName, avatar_url: cu.imageUrl ?? null })
    .select('id, email, role')
    .single();
  if (ins.data) return { id: ins.data.id, clerkId: userId, email: ins.data.email ?? null, role: ins.data.role };

  // Lost a race with the webhook (unique clerk_user_id) — read what it wrote.
  const again = await db.from('profiles').select('id, email, role').eq('clerk_user_id', userId).maybeSingle();
  if (again.data) return { id: again.data.id, clerkId: userId, email: again.data.email ?? null, role: again.data.role };
  console.error('[auth] could not create profile', ins.error?.message);
  return null;
});
