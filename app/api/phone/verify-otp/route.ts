import { NextRequest, NextResponse } from 'next/server';
import { getAuthUser } from '@/lib/auth/user';
import { createAdminClient } from '@/lib/db/admin';
import { verifyPhoneOtpSchema } from '@/lib/validation/schemas';
import { checkRateLimitShared } from '@/lib/rate-limit';
import { otpMatches, OTP_MAX_ATTEMPTS } from '@/lib/otp';

// Verifies the emailed code (see send-otp) and, on success, saves the phone
// number the user entered as verified.
export async function POST(req: NextRequest) {
  const user = await getAuthUser();
  if (!user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });

  const parsed = verifyPhoneOtpSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return NextResponse.json({ error: 'Enter a valid phone number and the 8-digit code' }, { status: 400 });

  if (!(await checkRateLimitShared(`verify-otp:${user.id}`, 8, 10 * 60_000))) {
    return NextResponse.json({ error: 'Too many attempts. Request a new code.' }, { status: 429 });
  }

  const admin = createAdminClient();
  const { data: row } = await admin.from('email_otps').select('code_hash, phone, expires_at, attempts').eq('user_id', user.id).maybeSingle();
  const invalid = () => NextResponse.json({ error: 'Incorrect or expired code.' }, { status: 400 });
  if (!row || new Date(row.expires_at).getTime() < Date.now() || row.attempts >= OTP_MAX_ATTEMPTS) return invalid();

  if (!otpMatches(user.id, parsed.data.otp, row.code_hash) || row.phone !== parsed.data.phone) {
    await admin.from('email_otps').update({ attempts: row.attempts + 1 }).eq('user_id', user.id);
    return invalid();
  }

  await admin.from('email_otps').delete().eq('user_id', user.id);
  const { error: dbError } = await admin.from('profiles').update({ phone: parsed.data.phone, phone_verified: true }).eq('id', user.id);
  if (dbError) {
    console.error('[verify-otp] failed to save phone:', dbError.message);
    return NextResponse.json({ error: 'Verified, but could not save your phone number. Please try again.' }, { status: 500 });
  }
  return NextResponse.json({ ok: true });
}
