import { NextResponse } from 'next/server';
import { getAuthUser } from '@/lib/auth/user';
import { createAdminClient } from '@/lib/db/admin';

export const dynamic = 'force-dynamic';

// The signed-in user's own profile. `id` is the internal profile uuid that the
// rest of the app (listings, chat, orders) refers to.
export async function GET() {
  const user = await getAuthUser();
  if (!user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });
  const { data: profile } = await createAdminClient()
    .from('profiles')
    .select('full_name, phone, phone_verified, created_at, upi_id, upi_payee_name')
    .eq('id', user.id)
    .single();
  return NextResponse.json({ id: user.id, email: user.email, role: user.role, profile });
}
