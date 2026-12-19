import 'server-only';
import { createHmac, randomInt, timingSafeEqual } from 'crypto';

export const OTP_LENGTH = 8;
export const OTP_TTL_MINUTES = 10;
export const OTP_MAX_ATTEMPTS = 5;

export function generateOtp(): string {
  return String(randomInt(0, 10 ** OTP_LENGTH)).padStart(OTP_LENGTH, '0');
}

function secret(): string {
  const s = process.env.OTP_SECRET || process.env.CLERK_SECRET_KEY;
  if (!s) throw new Error('OTP_SECRET (or CLERK_SECRET_KEY) must be set');
  return s;
}

export function hashOtp(userId: string, code: string): string {
  return createHmac('sha256', secret()).update(`${userId}:${code}`).digest('hex');
}

export function otpMatches(userId: string, code: string, storedHash: string): boolean {
  const a = Buffer.from(hashOtp(userId, code), 'hex');
  const b = Buffer.from(storedHash, 'hex');
  return a.length === b.length && timingSafeEqual(a, b);
}

// Sends via Resend's HTTP API (no extra dependency). In local development,
// with no RESEND_API_KEY, the code is printed to the server console instead.
export async function sendOtpEmail(to: string, code: string): Promise<boolean> {
  const key = process.env.RESEND_API_KEY;
  const from = process.env.EMAIL_FROM;
  if (!key || !from) {
    if (process.env.NODE_ENV !== 'production') {
      console.log(`[otp:dev] verification code for ${to}: ${code}`);
      return true;
    }
    console.error('[otp] RESEND_API_KEY / EMAIL_FROM not configured');
    return false;
  }
  const res = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      from,
      to,
      subject: 'Your MyTICX verification code',
      text: `Your MyTICX verification code is ${code}. It expires in ${OTP_TTL_MINUTES} minutes. If you did not request it, ignore this email.`
    })
  });
  if (!res.ok) console.error('[otp] email send failed', res.status);
  return res.ok;
}
