import { NextRequest, NextResponse } from 'next/server';
import { verifyWebhook } from '@clerk/nextjs/webhooks';
import { createAdminClient } from '@/lib/db/admin';

export const dynamic = 'force-dynamic';

// Keeps `profiles` in step with Clerk. Signature-verified with
// CLERK_WEBHOOK_SIGNING_SECRET; unsigned/forged requests get a 400.
// Subscribe to: user.created, user.updated, user.deleted.
export async function POST(req: NextRequest) {
  let evt;
  try {
    evt = await verifyWebhook(req);
  } catch {
    return NextResponse.json({ error: 'Invalid webhook signature' }, { status: 400 });
  }
  const db = createAdminClient();

  if (evt.type === 'user.created' || evt.type === 'user.updated') {
    const u = evt.data;
    const email = u.email_addresses?.find((e) => e.id === u.primary_email_address_id)?.email_address ?? u.email_addresses?.[0]?.email_address ?? null;
    const fullName = [u.first_name, u.last_name].filter(Boolean).join(' ') || u.username || (email ? email.split('@')[0] : null);
    const { data: existing } = await db.from('profiles').select('id').eq('clerk_user_id', u.id).maybeSingle();
    const { error } = existing
      ? await db.from('profiles').update({ email, full_name: fullName, avatar_url: u.image_url ?? null, updated_at: new Date().toISOString() }).eq('clerk_user_id', u.id)
      : await db.from('profiles').insert({ clerk_user_id: u.id, email, full_name: fullName, avatar_url: u.image_url ?? null });
    if (error && error.code !== '23505') {
      console.error('[clerk-webhook] upsert failed', error.message);
      return NextResponse.json({ error: 'db' }, { status: 500 });
    }
  }

  if (evt.type === 'user.deleted' && evt.data.id) {
    // Keep the row (orders, payouts and listings reference it) but strip the
    // identity so the person can no longer be linked to it or sign back in to it.
    const { error } = await db
      .from('profiles')
      .update({ clerk_user_id: null, email: null, full_name: 'Deleted user', avatar_url: null, phone: null, phone_verified: false, upi_id: null, upi_payee_name: null, updated_at: new Date().toISOString() })
      .eq('clerk_user_id', evt.data.id);
    if (error) {
      console.error('[clerk-webhook] delete failed', error.message);
      return NextResponse.json({ error: 'db' }, { status: 500 });
    }
  }

  return NextResponse.json({ ok: true });
}
