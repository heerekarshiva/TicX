# TicX on Neon + Clerk — setup & test checklist

Supabase (database, auth, storage) was replaced by **Neon Postgres + Clerk + Vercel Blob**.

## What changed (short)
- `lib/db/*` – Neon client with the same `.from().select().eq()…` / `.rpc()` style the app already used (parameterised, tested against Postgres).
- `lib/auth/user.ts` – Clerk user → internal `profiles` row (`profiles.id` stays the uuid every table points at; `clerk_user_id` is the link).
- `middleware.ts` – Clerk. Admin role is checked in `app/admin/layout.tsx` and `requireAdmin()` on every admin API.
- Login / Signup – same page card, Clerk `<SignIn/>` / `<SignUp/>` inside (Google, email+password, email codes, forgot password).
- Browser-side database reads (profile, notifications, my-listings, my-tickets, admin queue) now go through server routes (`/api/me`, `/api/notifications`, `/api/my-listings`, `/api/my-tickets`, `/api/admin/queue`).
- `app/api/webhooks/clerk` – signature-verified sync of user create/update/delete into `profiles`.
- Phone/OTP step – own 8-digit emailed code (hashed, 10 min, 5 attempts) via Resend; table `email_otps`.
- Storage – Vercel Blob (`ticket-uploads` private; posters public).
- Row Level Security no longer exists: every route authenticates with Clerk first and scopes queries by the user's id.
- SQL: `neon/migrations/0001_init.sql` (all old Supabase migrations merged, Supabase-only parts removed) + `0002_email_otps.sql`.

## 1. Clerk (dashboard.clerk.com → your app)
1. User & authentication: enable **Email**, **Password**, **Google**. Require first/last name if you want names on profiles.
2. Paths: sign-in `/login`, sign-up `/signup`, after sign-in/up `/home` (env vars below).
3. API keys → copy publishable + secret key.
4. Webhooks → Add endpoint `https://YOUR_DOMAIN/api/webhooks/clerk`, events `user.created`, `user.updated`, `user.deleted` → copy Signing Secret.
   (Locally use a tunnel such as ngrok. Without the webhook the app still works: the profile row is created on first request.)
5. Production: Clerk requires a domain you own; Google sign-in needs your own Google OAuth client in production.

## 2. Neon
`DATABASE_URL` = the **pooled** connection string of the branch (Connect button in Neon console).
```bash
npm install
cp .env.example .env.local      # fill the values
npm run db:migrate              # applies neon/migrations/*.sql once each
npm run db:seed                 # optional dev data
```

## 3. Storage (Vercel Blob)
Vercel → Storage → Blob → create store. Put `BLOB_READ_WRITE_TOKEN` and `NEXT_PUBLIC_BLOB_BASE_URL` (`https://<store-id>.public.blob.vercel-storage.com`) in env.

## 4. First admin
Sign up in the app first, then in the Neon SQL editor:
```sql
update profiles set role = 'admin' where email = 'you@example.com';
```

## 5. Run
```bash
npm run dev
```
Deploy: add every variable from `.env.example` to the host, run `npm run db:migrate` once against production.

## Test checklist (not yet done against live services)
1. Sign up with email → verification code → lands on /home, row appears in `profiles` with `clerk_user_id`.
2. Log out / log in; refresh keeps session; /home, /sell, /profile redirect to /login when signed out.
3. Google sign-in. Forgot password from the login card.
4. `/api/me` returns your profile id; /profile shows UPI save working.
5. Sell flow: upload ticket file → send OTP (code arrives by email, or in the server console in dev) → verify → list.
6. Buy flow with a second account: reserve → pay (Razorpay test) → order → chat.
7. Event organizer flow + poster upload; campus marketplace listing with images.
8. Admin: /admin only for `role='admin'`; other users bounce to /home; `/api/admin/*` returns 403.
9. Delete a user in Clerk → webhook anonymises the profile row.
10. `npm run build` on the host.

## Known gaps
- Existing Supabase users/passwords are not migrated (fresh start). Import via Clerk's migration tooling if you have real users.
- The Postgres functions (reserve_listing_for_purchase, finalize_paid_order, register_for_event …) were created on a real Postgres but their business flows were not exercised end-to-end.
- Nested `!inner` filters inside embedded selects are not supported (none are used today).
