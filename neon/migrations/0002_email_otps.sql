-- One-time codes used to confirm a seller's phone/email before listing tickets.
-- (Replaces Supabase Auth's built-in email OTP.) Only a hash of the code is stored.
create table if not exists email_otps (
  user_id uuid primary key references profiles(id) on delete cascade,
  code_hash text not null,
  phone text not null,
  expires_at timestamptz not null,
  attempts int not null default 0,
  created_at timestamptz not null default now()
);
