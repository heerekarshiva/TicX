import { SignUp } from '@clerk/nextjs';
import { Logo } from '@/components/Logo';
import { clerkAppearance, safeRedirect } from '@/lib/clerk-appearance';

export default function SignupPage({ searchParams }: { searchParams: { redirectTo?: string; redirect_url?: string } }) {
  const dest = safeRedirect(searchParams.redirectTo ?? searchParams.redirect_url);
  return (
    <div className="flex min-h-screen items-center justify-center bg-brand-gradient-soft px-4 py-10">
      <div className="w-full max-w-sm rounded-xl2 bg-white p-8 shadow-soft">
        <div className="flex justify-center"><Logo /></div>
        <h1 className="mt-6 text-center text-xl font-semibold text-navy-900">Create your account</h1>
        <div className="mt-6">
          <SignUp path="/signup" routing="path" signInUrl="/login" fallbackRedirectUrl={dest ?? '/home'} appearance={clerkAppearance} />
        </div>
      </div>
    </div>
  );
}
