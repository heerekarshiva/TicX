import { NextResponse } from 'next/server';
import { requireAdmin } from '@/lib/db/require-admin';

export const dynamic = 'force-dynamic';

// Admin dashboard queues. Admin-only, verified against profiles.role.
export async function GET() {
  const g = await requireAdmin();
  if (g.error) return NextResponse.json({ error: g.error }, { status: g.status });
  const [t, r] = await Promise.all([
    g.admin.from('tickets').select('*').eq('status', 'VERIFYING').limit(20),
    g.admin.from('reports').select('*').eq('status', 'OPEN').limit(20)
  ]);
  return NextResponse.json({ tickets: t.data ?? [], reports: r.data ?? [] });
}
