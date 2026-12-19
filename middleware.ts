import { clerkMiddleware, createRouteMatcher } from '@clerk/nextjs/server';

// Clerk runs on every page/API request so auth() works in route handlers.
// Signed-out visitors to these areas are sent to /login (Clerk keeps the
// return URL). The admin role check is NOT done here — it needs the database
// and lives in app/admin/layout.tsx and requireAdmin() on every admin API.
const isProtected = createRouteMatcher([
  '/home(.*)', '/sell(.*)', '/my-tickets(.*)', '/my-listings(.*)', '/profile(.*)', '/notifications(.*)',
  '/admin(.*)', '/organize-event(.*)', '/organizer(.*)', '/my-registrations(.*)'
]);

export default clerkMiddleware(async (auth, req) => {
  if (isProtected(req)) await auth.protect();
});

export const config = {
  matcher: [
    '/((?!_next|[^?]*\\.(?:html?|css|js(?!on)|jpe?g|webp|png|gif|svg|ttf|woff2?|ico|csv|docx?|xlsx?|zip|webmanifest)).*)',
    '/(api|trpc)(.*)'
  ]
};
