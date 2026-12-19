import { NextResponse } from 'next/server';
import { getAuthUser } from '@/lib/auth/user';
import { createAdminClient } from '@/lib/db/admin';

export const dynamic = 'force-dynamic';

export async function GET() {
  const user = await getAuthUser();
  if (!user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });
  const { data, error } = await createAdminClient()
    .from('notifications')
    .select('*')
    .eq('user_id', user.id)
    .order('created_at', { ascending: false })
    .limit(50);
  if (error) return NextResponse.json({ error: 'Could not load notifications.' }, { status: 500 });
  return NextResponse.json({ items: data ?? [] });
}
