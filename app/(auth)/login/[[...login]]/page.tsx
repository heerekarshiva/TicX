import { SignIn } from '@clerk/nextjs';
import { Logo } from '@/components/Logo';
import { clerkAppearance, safeRedirect } from '@/lib/clerk-appearance';

// Same page chrome as before (gradient, card, logo); the form itself is Clerk's
// <SignIn />: email + password, Google, email codes and "Forgot password?".
export default function LoginPage({ searchParams }: { searchParams: { redirectTo?: string; redirect_url?: string } }) {
  const dest = safeRedirect(searchParams.redirectTo ?? searchParams.redirect_url);
  return (
    <div className="flex min-h-screen items-center justify-center bg-brand-gradient-soft px-4 py-10">
      <div className="w-full max-w-sm rounded-xl2 bg-white p-8 shadow-soft">
        <div className="flex justify-center"><Logo /></div>
        <h1 className="mt-6 text-center text-xl font-semibold text-navy-900">Welcome back</h1>
        <p className="text-center text-sm text-slate-500">Log in to buy or sell tickets.</p>
        <div className="mt-6">
          <SignIn path="/login" routing="path" signUpUrl="/signup" fallbackRedirectUrl={dest ?? '/home'} appearance={clerkAppearance} />
        </div>
      </div>
    </div>
  );
}
