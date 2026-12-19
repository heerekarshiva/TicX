import { NextRequest, NextResponse } from 'next/server';
import { getAuthUser } from '@/lib/auth/user';
import { createAdminClient } from '@/lib/db/admin';
import { phoneSchema } from '@/lib/validation/schemas';
import { checkRateLimitShared } from '@/lib/rate-limit';
import { generateOtp, hashOtp, sendOtpEmail, OTP_TTL_MINUTES } from '@/lib/otp';

// Phone verification is delivered as an email OTP to the account email (there is
// no reliable free SMS API for India). The code is hashed at rest, expires in
// OTP_TTL_MINUTES and allows a limited number of attempts (see verify-otp).
export async function POST(req: NextRequest) {
  const user = await getAuthUser();
  if (!user || !user.email) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });

  const parsed = phoneSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return NextResponse.json({ error: 'Enter a valid phone number' }, { status: 400 });

  if (!(await checkRateLimitShared(`send-otp:${user.id}`, 3, 10 * 60_000))) {
    return NextResponse.json({ error: 'Too many code requests. Please wait a few minutes and try again.' }, { status: 429 });
  }

  const code = generateOtp();
  const admin = createAdminClient();
  const { error } = await admin.from('email_otps').upsert(
    {
      user_id: user.id,
      code_hash: hashOtp(user.id, code),
      phone: parsed.data.phone,
      expires_at: new Date(Date.now() + OTP_TTL_MINUTES * 60_000).toISOString(),
      attempts: 0
    },
    { onConflict: 'user_id' }
  );
  if (error) {
    console.error('[send-otp] could not store code:', error.message);
    return NextResponse.json({ error: 'Could not send the verification code. Please try again shortly.' }, { status: 502 });
  }

  if (!(await sendOtpEmail(user.email, code))) {
    return NextResponse.json({ error: 'Could not send the verification code. Please try again shortly.' }, { status: 502 });
  }
  return NextResponse.json({ ok: true, expiresInMinutes: OTP_TTL_MINUTES, sentTo: user.email });
}
