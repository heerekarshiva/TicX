import { NextResponse } from 'next/server';
import { getAuthUser } from '@/lib/auth/user';
import { createAdminClient } from '@/lib/db/admin';

export const dynamic = 'force-dynamic';

export async function GET() {
  const user = await getAuthUser();
  if (!user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });
  const { data, error } = await createAdminClient()
    .from('orders')
    .select('id, status, ticket_price, total_amount, created_at, ticket_listings(tickets(seat_label))')
    .eq('buyer_id', user.id)
    .order('created_at', { ascending: false });
  if (error) return NextResponse.json({ error: 'Could not load tickets.' }, { status: 500 });
  return NextResponse.json({ items: data ?? [] });
}
