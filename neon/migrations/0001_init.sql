create extension if not exists "pgcrypto";

do $$ begin
  create type verification_status as enum (
    'UNVERIFIED','PENDING','DOCUMENT_VERIFIED','PROVIDER_VERIFIED','REJECTED'
  );
exception when duplicate_object then null; end $$;

do $$ begin
  create type ticket_status as enum (
    'UPLOADED','VERIFYING','VERIFIED','LISTED','RESERVED','SOLD','TRANSFERRED',
    'REJECTED','EXPIRED','CANCELLED','BLOCKED'
  );
exception when duplicate_object then null; end $$;

do $$ begin
  create type listing_status as enum (
    'PENDING_VERIFICATION','ACTIVE','RESERVED','SOLD','EXPIRED','REJECTED','CANCELLED'
  );
exception when duplicate_object then null; end $$;

do $$ begin
  create type order_status as enum (
    'CREATED','PAYMENT_PENDING','PAID','TRANSFERRED','CANCELLED','FAILED','REFUNDED'
  );
exception when duplicate_object then null; end $$;

do $$ begin
  create type payment_status as enum ('PENDING','SUCCEEDED','FAILED','REFUNDED');
exception when duplicate_object then null; end $$;

do $$ begin
  create type fraud_state as enum ('NORMAL','REVIEW','BLOCKED');
exception when duplicate_object then null; end $$;

do $$ begin
  create type manual_payment_status as enum ('SUBMITTED','CONFIRMED','REJECTED');
exception when duplicate_object then null; end $$;

create table if not exists profiles (
  id uuid primary key ,
  full_name text,
  avatar_url text,
  phone text,
  phone_verified boolean not null default false,
  role text not null default 'user' check (role in ('user','admin')),
  fraud_state fraud_state not null default 'NORMAL',

  upi_id text,
  upi_payee_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists locations (
  id uuid primary key default gen_random_uuid(),
  city text not null,
  state text,
  country text not null default 'IN',
  unique (city, state, country)
);

create table if not exists theatres (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  location_id uuid not null references locations(id),
  address text,
  external_ref text
);

create table if not exists movies (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  language text,
  genre text,
  duration_minutes int,
  rating text,
  poster_url text,
  description text,
  external_ref text
);

create table if not exists shows (
  id uuid primary key default gen_random_uuid(),
  movie_id uuid not null references movies(id),
  theatre_id uuid not null references theatres(id),
  show_date date not null,
  show_time time not null,
  base_price numeric(10,2) not null,
  external_ref text,
  created_at timestamptz not null default now()
);

create index if not exists idx_shows_movie_date on shows(movie_id, show_date);

create index if not exists idx_shows_theatre_date on shows(theatre_id, show_date);

create table if not exists seats (
  id uuid primary key default gen_random_uuid(),
  show_id uuid not null references shows(id),
  seat_label text not null,
  category text default 'standard'
);

create table if not exists tickets (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references profiles(id),
  show_id uuid references shows(id),
  seat_id uuid references seats(id),
  provider text not null default 'manual',
  booking_reference text not null,
  seat_label text,
  original_price numeric(10,2) not null,
  file_path text,
  file_hash text,
  ticket_link text,
  extracted_data jsonb,

  fingerprint text not null,
  status ticket_status not null default 'UPLOADED',
  verification_status verification_status not null default 'UNVERIFIED',
  rejection_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists uq_tickets_fingerprint_active
  on tickets(fingerprint)
  where status not in ('REJECTED','CANCELLED','BLOCKED','EXPIRED');

create unique index if not exists uq_tickets_file_hash_active
  on tickets(file_hash)
  where file_hash is not null and status not in ('REJECTED','CANCELLED','BLOCKED','EXPIRED');

create index if not exists idx_tickets_owner on tickets(owner_id);

create table if not exists ticket_verifications (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references tickets(id) on delete cascade,
  step text not null,
  passed boolean not null,
  detail text,
  created_at timestamptz not null default now()
);

create table if not exists ticket_listings (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references tickets(id),
  seller_id uuid not null references profiles(id),
  resale_price numeric(10,2) not null,
  platform_fee numeric(10,2) not null,
  status listing_status not null default 'PENDING_VERIFICATION',
  reserved_by uuid references profiles(id),
  reserved_at timestamptz,
  reservation_expires_at timestamptz,
  sold_at timestamptz,
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists uq_listing_one_active_per_ticket
  on ticket_listings(ticket_id)
  where status in ('PENDING_VERIFICATION','ACTIVE','RESERVED');

create index if not exists idx_listings_status on ticket_listings(status);

create index if not exists idx_listings_seller on ticket_listings(seller_id);

create table if not exists orders (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references ticket_listings(id),
  buyer_id uuid not null references profiles(id),
  seller_id uuid not null references profiles(id),
  ticket_price numeric(10,2) not null,
  platform_fee numeric(10,2) not null,
  total_amount numeric(10,2) not null,
  status order_status not null default 'CREATED',
  idempotency_key text not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_orders_buyer on orders(buyer_id);

create index if not exists idx_orders_seller on orders(seller_id);

create table if not exists payments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id),
  provider text not null,
  provider_payment_id text,
  amount numeric(10,2) not null,
  status payment_status not null default 'PENDING',
  idempotency_key text not null unique,
  raw_webhook_payload jsonb,
  created_at timestamptz not null default now()
);

create table if not exists manual_payment_proofs (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id),
  buyer_id uuid not null references profiles(id),
  seller_id uuid not null references profiles(id),
  utr text not null,
  screenshot_path text,
  status manual_payment_status not null default 'SUBMITTED',
  confirmed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_manual_payment_proofs_order on manual_payment_proofs(order_id);

create index if not exists idx_manual_payment_proofs_seller on manual_payment_proofs(seller_id, status);

create table if not exists ticket_transfers (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id),
  ticket_id uuid not null references tickets(id),
  from_user_id uuid not null references profiles(id),
  to_user_id uuid not null references profiles(id),
  method text not null default 'internal',
  status text not null default 'PENDING',
  transferred_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists seller_verifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id),
  status text not null default 'PENDING',
  created_at timestamptz not null default now()
);

create table if not exists notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id),
  type text not null,
  title text not null,
  body text,
  read boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists messages (
  id uuid primary key default gen_random_uuid(),
  order_id uuid references orders(id),
  listing_id uuid references ticket_listings(id),
  sender_id uuid not null references profiles(id),
  recipient_id uuid not null references profiles(id),
  body text not null,
  created_at timestamptz not null default now()
);

create table if not exists reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references profiles(id),
  reported_user_id uuid references profiles(id),
  listing_id uuid references ticket_listings(id),
  reason text not null,
  status text not null default 'OPEN',
  created_at timestamptz not null default now()
);

create table if not exists favorites (
  user_id uuid not null references profiles(id),
  movie_id uuid not null references movies(id),
  created_at timestamptz not null default now(),
  primary key (user_id, movie_id)
);

create table if not exists search_history (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references profiles(id),
  query text,
  location text,
  created_at timestamptz not null default now()
);

create table if not exists audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid references profiles(id),
  action text not null,
  entity_type text,
  entity_id uuid,
  metadata jsonb,
  created_at timestamptz not null default now()
);

create table if not exists consents (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id),
  consent_type text not null check (consent_type in ('SELLER_LISTING_TERMS','BUYER_PURCHASE_RISK')),
  listing_id uuid references ticket_listings(id),
  order_id uuid references orders(id),
  terms_version text not null default 'v1',
  accepted_at timestamptz not null default now(),
  ip_address text,
  user_agent text
);

create index if not exists idx_consents_user on consents(user_id);

create or replace function reserve_listing_for_purchase(
  p_listing_id uuid,
  p_buyer_id uuid,
  p_idempotency_key text
) returns table (order_id uuid, ticket_price numeric, platform_fee numeric, total_amount numeric)
language plpgsql
as $$
declare
  v_listing ticket_listings%rowtype;
  v_ticket tickets%rowtype;
  v_existing_order orders%rowtype;
  v_total numeric(10,2);
begin

  select * into v_existing_order from orders where idempotency_key = p_idempotency_key;
  if found then
    return query select v_existing_order.id, v_existing_order.ticket_price,
      v_existing_order.platform_fee, v_existing_order.total_amount;
    return;
  end if;

  select * into v_listing from ticket_listings where id = p_listing_id for update;

  if not found then
    raise exception 'LISTING_NOT_FOUND';
  end if;

  if v_listing.status <> 'ACTIVE' then
    raise exception 'LISTING_NOT_AVAILABLE';
  end if;

  if v_listing.seller_id = p_buyer_id then
    raise exception 'CANNOT_BUY_OWN_LISTING';
  end if;

  select * into v_ticket from tickets where id = v_listing.ticket_id for update;
  if v_ticket.status <> 'LISTED' then
    raise exception 'TICKET_NOT_AVAILABLE';
  end if;

  v_total := v_listing.resale_price + v_listing.platform_fee;

  update ticket_listings
    set status = 'RESERVED',
        reserved_by = p_buyer_id,
        reserved_at = now(),
        reservation_expires_at = now() + interval '15 minutes',
        updated_at = now()
    where id = p_listing_id;

  update tickets set status = 'RESERVED', updated_at = now() where id = v_ticket.id;

  insert into orders (listing_id, buyer_id, seller_id, ticket_price, platform_fee, total_amount, status, idempotency_key)
  values (p_listing_id, p_buyer_id, v_listing.seller_id, v_listing.resale_price, v_listing.platform_fee, v_total, 'PAYMENT_PENDING', p_idempotency_key)
  returning * into v_existing_order;

  return query select v_existing_order.id, v_existing_order.ticket_price,
    v_existing_order.platform_fee, v_existing_order.total_amount;
end;
$$;

create or replace function finalize_paid_order(p_order_id uuid) returns void
language plpgsql as $$
declare
  v_order orders%rowtype;
begin
  select * into v_order from orders where id = p_order_id for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if v_order.status = 'PAID' then return; end if; -- idempotent
  if v_order.status <> 'PAYMENT_PENDING' then raise exception 'ORDER_NOT_PAYABLE'; end if;

  update orders set status = 'PAID', updated_at = now() where id = p_order_id;
  update ticket_listings set status = 'SOLD', sold_at = now(), updated_at = now() where id = v_order.listing_id;
  update tickets set status = 'SOLD', updated_at = now()
    where id = (select ticket_id from ticket_listings where id = v_order.listing_id);

  insert into ticket_transfers (order_id, ticket_id, from_user_id, to_user_id, status)
  select v_order.id, tl.ticket_id, v_order.seller_id, v_order.buyer_id, 'PENDING'
  from ticket_listings tl where tl.id = v_order.listing_id;

  insert into notifications (user_id, type, title, body)
  values
    (v_order.buyer_id, 'PAYMENT_COMPLETED', 'Payment successful', 'Your ticket purchase is confirmed.'),
    (v_order.seller_id, 'TICKET_SOLD', 'Your ticket sold', 'Your listed ticket has been purchased.');
end;
$$;

create or replace function release_expired_reservations() returns void
language plpgsql as $$
begin
  update ticket_listings
    set status = 'ACTIVE', reserved_by = null, reserved_at = null, reservation_expires_at = null
    where status = 'RESERVED' and reservation_expires_at < now();
  update tickets t set status = 'LISTED'
    from ticket_listings tl
    where tl.ticket_id = t.id and tl.status = 'ACTIVE' and t.status = 'RESERVED';
end;
$$;

create or replace view marketplace_listings_view as
select
  tl.id as listing_id,
  tl.resale_price,
  tl.platform_fee,
  tl.status,
  tl.created_at,
  t.original_price,
  t.seat_label,
  t.verification_status,
  m.title as movie_title,
  th.name as theatre_name,
  loc.city as location,
  s.show_date,
  s.show_time,
  p.phone_verified as seller_phone_verified,
  tl.seller_id
from ticket_listings tl
join tickets t on t.id = tl.ticket_id
left join shows s on s.id = t.show_id
left join movies m on m.id = s.movie_id
left join theatres th on th.id = s.theatre_id
left join locations loc on loc.id = th.location_id
join profiles p on p.id = tl.seller_id;

alter view marketplace_listings_view set (security_invoker = true);

alter table tickets add column if not exists ticket_link text;

alter table profiles add column if not exists upi_id text;

alter table profiles add column if not exists upi_payee_name text;

do $$ begin
  create type manual_payment_status as enum ('SUBMITTED','CONFIRMED','REJECTED');
exception when duplicate_object then null; end $$;

create table if not exists manual_payment_proofs (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id),
  buyer_id uuid not null references profiles(id),
  seller_id uuid not null references profiles(id),
  utr text not null,
  screenshot_path text,
  status manual_payment_status not null default 'SUBMITTED',
  confirmed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_manual_payment_proofs_order on manual_payment_proofs(order_id);

create index if not exists idx_manual_payment_proofs_seller on manual_payment_proofs(seller_id, status);

drop table if exists phone_verifications;

create unique index if not exists uq_movies_title_lang
  on movies (lower(title), lower(coalesce(language, '')));

create unique index if not exists uq_theatres_name_loc
  on theatres (lower(name), location_id);

create table if not exists reviews (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id) on delete cascade,
  reviewer_id uuid not null references profiles(id),
  seller_id uuid not null references profiles(id),
  rating int not null check (rating between 1 and 5),
  comment text check (comment is null or char_length(comment) <= 500),
  created_at timestamptz not null default now(),
  unique (order_id, reviewer_id)
);

create index if not exists idx_reviews_seller on reviews(seller_id);

drop view if exists marketplace_listings_view;

create view marketplace_listings_view as
select
  tl.id as listing_id,
  tl.resale_price,
  tl.platform_fee,
  tl.status,
  tl.created_at,
  t.original_price,
  t.seat_label,
  t.verification_status,
  m.id as movie_id,
  m.title as movie_title,
  m.language as language,
  m.poster_url as poster_url,
  th.name as theatre_name,
  loc.city as location,
  s.show_date,
  s.show_time,
  p.phone_verified as seller_phone_verified,
  tl.seller_id
from ticket_listings tl
join tickets t on t.id = tl.ticket_id
left join shows s on s.id = t.show_id
left join movies m on m.id = s.movie_id
left join theatres th on th.id = s.theatre_id
left join locations loc on loc.id = th.location_id
join profiles p on p.id = tl.seller_id;

alter view marketplace_listings_view set (security_invoker = true);

create or replace function purge_finished_chats() returns int
language plpgsql as $$
declare n1 int; n2 int;
begin
  delete from messages m
  using ticket_listings tl
  where m.listing_id = tl.id
    and exists (
      select 1 from orders o join reviews r on r.order_id = o.id
      where o.listing_id = tl.id
    );
  get diagnostics n1 = row_count;

  delete from messages m
  using ticket_listings tl, tickets t, shows s
  where m.listing_id = tl.id
    and t.id = tl.ticket_id
    and s.id = t.show_id
    and ((s.show_date + s.show_time) at time zone 'Asia/Kolkata') < now() - interval '3 hours';
  get diagnostics n2 = row_count;

  return n1 + n2;
end;
$$;

do $$ begin
  create type event_reg_status as enum ('PENDING_PAYMENT','SUBMITTED','CONFIRMED','REJECTED','CANCELLED');
exception when duplicate_object then null; end $$;

create table if not exists events (
  id uuid primary key default gen_random_uuid(),
  created_by uuid not null references profiles(id),
  event_type text not null,
  title text not null,
  description text,
  details text,
  venue text,
  city text,
  event_date date not null,
  event_time time not null,
  amount numeric(10,2) not null check (amount >= 0),
  organizer_upi_id text not null,
  organizer_payee_name text not null,
  poster_url text,
  capacity int,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create index if not exists idx_events_active_date on events(is_active, event_date);

create table if not exists event_registrations (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  user_id uuid not null references profiles(id),
  amount numeric(10,2) not null,
  status event_reg_status not null default 'PENDING_PAYMENT',
  utr text,
  confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (event_id, user_id)
);

create index if not exists idx_event_regs_event on event_registrations(event_id, status);

drop function if exists release_expired_reservations();

create or replace function release_expired_reservations() returns int
language plpgsql as $$
declare n int;
begin
  with expired as (
    update ticket_listings
       set status = 'ACTIVE', reserved_by = null, reserved_at = null,
           reservation_expires_at = null, updated_at = now()
     where status = 'RESERVED' and reservation_expires_at < now()
    returning id, ticket_id
  ), t as (
    update tickets set status = 'LISTED', updated_at = now()
     where id in (select ticket_id from expired)
  ), o as (
    update orders set status = 'CANCELLED', updated_at = now()
     where status = 'PAYMENT_PENDING' and listing_id in (select id from expired)
  )
  select count(*) into n from expired;
  return n;
end $$;

create table if not exists platform_settings (
  key text primary key,
  value jsonb not null,
  updated_by uuid references profiles(id),
  updated_at timestamptz not null default now()
);

create table if not exists event_types (
  id uuid primary key default gen_random_uuid(),
  key text not null unique check (key ~ '^[a-z0-9_]{2,40}$'),
  name text not null,
  description text,
  icon text not null default 'calendar',
  collect_college_name boolean not null default false,
  allow_paid boolean not null default true,
  allow_custom_fields boolean not null default true,
  allow_field_editing boolean not null default true,
  is_active boolean not null default true,
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists field_definitions (
  id uuid primary key default gen_random_uuid(),
  key text not null unique check (key ~ '^[a-z][a-z0-9_]{1,39}$'),
  label text not null,
  field_type text not null check (field_type in ('text','textarea','email','phone','number','dropdown','date','checkbox')),
  placeholder text,
  options jsonb not null default '[]',
  validation jsonb not null default '{}',
  default_required boolean not null default false,
  is_active boolean not null default true,
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists event_templates (
  id uuid primary key default gen_random_uuid(),
  event_type_id uuid not null references event_types(id) on delete cascade,
  name text not null,
  description text,
  is_default boolean not null default false,
  allow_customization boolean not null default true,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create index if not exists idx_event_templates_type on event_templates(event_type_id);

create table if not exists event_template_fields (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references event_templates(id) on delete cascade,
  field_definition_id uuid not null references field_definitions(id) on delete cascade,
  is_required boolean not null default false,
  sort_order int not null default 0,
  unique (template_id, field_definition_id)
);

create table if not exists event_organizers (
  user_id uuid primary key references profiles(id) on delete cascade,
  status text not null default 'ACTIVE' check (status in ('ACTIVE','PENDING','SUSPENDED')),
  display_name text,
  organization text,
  suspended_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

do $$ begin
  if not exists (select 1 from information_schema.columns where table_name = 'events' and column_name = 'status') then
    alter table events add column status text not null default 'PUBLISHED';
    update events set status = case when is_active then 'PUBLISHED' else 'DRAFT' end;
    alter table events alter column status set default 'DRAFT';
  end if;
end $$;

alter table events
  add column if not exists event_type_id uuid references event_types(id) on delete set null,
  add column if not exists template_id uuid references event_templates(id) on delete set null,
  add column if not exists college_name text,
  add column if not exists organizer_name text,
  add column if not exists organizer_email text,
  add column if not exists start_at timestamptz,
  add column if not exists end_at timestamptz,
  add column if not exists registration_opens_at timestamptz,
  add column if not exists registration_closes_at timestamptz,
  add column if not exists registration_type text not null default 'FREE',
  add column if not exists currency text not null default 'INR',
  add column if not exists published_at timestamptz,
  add column if not exists cancelled_at timestamptz,
  add column if not exists cancel_reason text,
  add column if not exists updated_at timestamptz not null default now();

alter table events alter column event_date drop not null;

alter table events alter column event_time drop not null;

alter table events alter column organizer_upi_id drop not null;

alter table events alter column organizer_payee_name drop not null;

alter table events drop constraint if exists events_status_check;

alter table events add constraint events_status_check check (status in
  ('DRAFT','PUBLISHED','REGISTRATION_OPEN','REGISTRATION_CLOSED','ONGOING','COMPLETED','CANCELLED','SUSPENDED'));

alter table events drop constraint if exists events_registration_type_check;

alter table events add constraint events_registration_type_check check (registration_type in ('FREE','PAID'));

alter table events drop constraint if exists events_schedule_check;

alter table events add constraint events_schedule_check check (
  (start_at is null or end_at is null or start_at < end_at)
  and (registration_closes_at is null or start_at is null or registration_closes_at <= start_at)
);

update events set
  start_at = ((event_date + event_time) at time zone 'Asia/Kolkata'),
  registration_type = case when amount > 0 then 'PAID' else 'FREE' end
where start_at is null and event_date is not null and event_time is not null;

update events set end_at = start_at + interval '3 hours' where end_at is null and start_at is not null;

update events set registration_closes_at = start_at - interval '30 minutes' where registration_closes_at is null and start_at is not null;

create index if not exists idx_events_status_start on events(status, start_at);

create index if not exists idx_events_created_by on events(created_by);

create table if not exists event_fields (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  definition_id uuid references field_definitions(id) on delete set null,
  field_key text not null check (field_key ~ '^[a-z][a-z0-9_]{0,59}$'),
  label text not null,
  field_type text not null check (field_type in ('text','textarea','email','phone','number','dropdown','date','checkbox')),
  placeholder text,
  options jsonb not null default '[]',
  validation jsonb not null default '{}',
  is_required boolean not null default false,
  sort_order int not null default 0,
  created_at timestamptz not null default now(),
  unique (event_id, field_key)
);

create index if not exists idx_event_fields_event on event_fields(event_id, sort_order);

alter table event_registrations
  add column if not exists registration_code text,
  add column if not exists check_in_token text;

create unique index if not exists uq_event_regs_code on event_registrations(registration_code) where registration_code is not null;

create unique index if not exists uq_event_regs_token on event_registrations(check_in_token) where check_in_token is not null;

update event_registrations
set check_in_token = translate(rtrim(encode(decode(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), 'hex'), 'base64'), '='), '+/', '-_')
where status = 'CONFIRMED' and check_in_token is null;

update event_registrations
set registration_code = 'TX-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8))
where registration_code is null;

create table if not exists registration_field_values (
  id uuid primary key default gen_random_uuid(),
  registration_id uuid not null references event_registrations(id) on delete cascade,
  event_field_id uuid references event_fields(id) on delete set null,
  field_key text not null,
  label text not null,
  value text,
  unique (registration_id, field_key)
);

create index if not exists idx_reg_values_reg on registration_field_values(registration_id);

create table if not exists check_ins (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  registration_id uuid not null unique references event_registrations(id) on delete cascade,
  participant_id uuid not null references profiles(id),
  organizer_id uuid not null references profiles(id),
  checked_in_at timestamptz not null default now()
);

create index if not exists idx_check_ins_event on check_ins(event_id);

create or replace function register_for_event(
  p_event_id uuid, p_user_id uuid, p_status event_reg_status, p_amount numeric,
  p_code text, p_token text, p_answers jsonb
) returns event_registrations
language plpgsql security definer set search_path = public as $$
declare
  ev events;
  reg event_registrations;
  existing event_registrations;
  cnt int;
  had_existing boolean;
begin
  select * into ev from events where id = p_event_id for update;
  if not found then raise exception 'EVENT_NOT_FOUND'; end if;
  if ev.status in ('DRAFT','CANCELLED','SUSPENDED','COMPLETED') then raise exception 'EVENT_NOT_OPEN'; end if;
  if ev.registration_opens_at is not null and now() < ev.registration_opens_at then raise exception 'NOT_OPEN_YET'; end if;
  if ev.registration_closes_at is not null and now() >= ev.registration_closes_at then raise exception 'REGISTRATION_CLOSED'; end if;
  if ev.start_at is not null and now() >= ev.start_at then raise exception 'REGISTRATION_CLOSED'; end if;

  select * into existing from event_registrations where event_id = p_event_id and user_id = p_user_id;
  had_existing := found;   -- capture now: later SELECTs (the capacity count) reset FOUND
  if had_existing and existing.status not in ('CANCELLED','REJECTED') then raise exception 'ALREADY_REGISTERED'; end if;

  if ev.capacity is not null then
    select count(*) into cnt from event_registrations
      where event_id = p_event_id and status in ('PENDING_PAYMENT','SUBMITTED','CONFIRMED');
    if cnt >= ev.capacity then raise exception 'EVENT_FULL'; end if;
  end if;

  if had_existing then
    delete from registration_field_values where registration_id = existing.id;
    update event_registrations set
      status = p_status, amount = p_amount, utr = null, confirmed_at = case when p_status = 'CONFIRMED' then now() else null end,
      check_in_token = p_token, created_at = now()
    where id = existing.id returning * into reg;
  else
    insert into event_registrations (event_id, user_id, amount, status, confirmed_at, registration_code, check_in_token)
    values (p_event_id, p_user_id, p_amount, p_status, case when p_status = 'CONFIRMED' then now() else null end, p_code, p_token)
    returning * into reg;
  end if;

  insert into registration_field_values (registration_id, event_field_id, field_key, label, value)
  select reg.id, x.event_field_id, x.field_key, x.label, x.value
  from jsonb_to_recordset(coalesce(p_answers, '[]'::jsonb)) as x(event_field_id uuid, field_key text, label text, value text);

  return reg;
end $$;

insert into event_types (key, name, description, icon, collect_college_name, sort_order) values
  ('college_event', 'College Event', 'Organize college fests, workshops, seminars, cultural events, technical events, competitions and more.', 'graduation-cap', true, 1),
  ('other_event', 'Other Event', 'Organize public events, private events, meetups, workshops, shows and other activities.', 'calendar', false, 2)
on conflict (key) do nothing;

insert into field_definitions (key, label, field_type, placeholder, options, validation, default_required, sort_order) values
  ('full_name',   'Full Name',     'text',     'Your full name', '[]', '{"minLength":2,"maxLength":100}', true, 1),
  ('email',       'Email',         'email',    'you@example.com', '[]', '{}', true, 2),
  ('mobile',      'Mobile Number', 'phone',    '10-digit mobile number', '[]', '{}', true, 3),
  ('roll_number', 'Roll Number',   'text',     'e.g. 24XX123', '[]', '{"maxLength":40}', false, 4),
  ('department',  'Department',    'dropdown', null, '["CSE","ECE","EEE","ME","CIVIL","Other"]', '{}', false, 5),
  ('course',      'Course',        'text',     'e.g. B.Tech', '[]', '{"maxLength":60}', false, 6),
  ('class_year',  'Class/Year',    'dropdown', null, '["1st Year","2nd Year","3rd Year","4th Year","Other"]', '{}', false, 7),
  ('college_name','College Name',  'text',     'Your college', '[]', '{"maxLength":150}', false, 8),
  ('gender',      'Gender',        'dropdown', null, '["Male","Female","Other","Prefer not to say"]', '{}', false, 9),
  ('address',     'Address',       'textarea', 'Your address', '[]', '{"maxLength":300}', false, 10),
  ('city',        'Place/City',    'text',     'City', '[]', '{"maxLength":80}', false, 11),
  ('age',         'Age',           'number',   'Age', '[]', '{"min":1,"max":120}', false, 12),
  ('organization','Organization',  'text',     'Company / organization', '[]', '{"maxLength":120}', false, 13),
  ('id_number',   'ID Number',     'text',     'Government / institution ID', '[]', '{"maxLength":40}', false, 14)
on conflict (key) do nothing;

insert into event_templates (event_type_id, name, description, is_default)
select t.id, 'College Event Template', 'Name, roll number, department, class, email and mobile.', true
from event_types t where t.key = 'college_event'
  and not exists (select 1 from event_templates x where x.event_type_id = t.id);

insert into event_templates (event_type_id, name, description, is_default)
select t.id, 'Other Event Template', 'Name, mobile, email and city.', true
from event_types t where t.key = 'other_event'
  and not exists (select 1 from event_templates x where x.event_type_id = t.id);

insert into event_template_fields (template_id, field_definition_id, is_required, sort_order)
select tpl.id, fd.id, true, v.ord
from (values ('college_event','full_name',1),('college_event','roll_number',2),('college_event','department',3),
             ('college_event','class_year',4),('college_event','email',5),('college_event','mobile',6),
             ('other_event','full_name',1),('other_event','mobile',2),('other_event','email',3),('other_event','city',4)
     ) as v(type_key, field_key, ord)
join event_types t on t.key = v.type_key
join event_templates tpl on tpl.event_type_id = t.id and tpl.is_default
join field_definitions fd on fd.key = v.field_key
on conflict (template_id, field_definition_id) do nothing;

insert into platform_settings (key, value) values
  ('registration_cutoff_minutes', '30'),
  ('timezone', '"Asia/Kolkata"'),
  ('currency', '"INR"'),
  ('organizer_auto_approve', 'true'),
  ('allow_paid_events', 'true'),
  ('max_price', '100000'),
  ('max_poster_mb', '5'),
  ('max_custom_fields', '20'),
  ('pending_payment_hold_minutes', '30'),
  ('notify_organizer_on_registration', 'true'),
  ('organize_nav_enabled', 'true'),
  ('organize_nav_label', '"Organize Your Event"')
on conflict (key) do nothing;

create or replace function sync_event_statuses() returns void
language sql security definer set search_path = public as $$
  update events set status = case
      when end_at is not null and now() >= end_at then 'COMPLETED'
      when start_at is not null and now() >= start_at then 'ONGOING'
      when registration_closes_at is not null and now() >= registration_closes_at then 'REGISTRATION_CLOSED'
      when registration_opens_at is null or now() >= registration_opens_at then 'REGISTRATION_OPEN'
      else 'PUBLISHED' end,
    updated_at = now()
  where status in ('PUBLISHED','REGISTRATION_OPEN','REGISTRATION_CLOSED','ONGOING')
    and start_at is not null
    and status <> case
      when end_at is not null and now() >= end_at then 'COMPLETED'
      when start_at is not null and now() >= start_at then 'ONGOING'
      when registration_closes_at is not null and now() >= registration_closes_at then 'REGISTRATION_CLOSED'
      when registration_opens_at is null or now() >= registration_opens_at then 'REGISTRATION_OPEN'
      else 'PUBLISHED' end;
$$;

create unique index if not exists uq_orders_one_open_per_listing
  on orders(listing_id) where status in ('CREATED','PAYMENT_PENDING','PAID','TRANSFERRED');

create index if not exists idx_orders_status_listing on orders(listing_id, status);

create index if not exists idx_listings_active_created on ticket_listings(created_at desc) where status = 'ACTIVE';

create index if not exists idx_listings_reserved_exp on ticket_listings(reservation_expires_at) where status = 'RESERVED';

create index if not exists idx_payments_order on payments(order_id);

create or replace function finalize_paid_order(p_order_id uuid) returns void
language plpgsql as $$
declare
  v_order orders%rowtype;
  v_listing ticket_listings%rowtype;
begin
  select * into v_order from orders where id = p_order_id for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if v_order.status in ('PAID','TRANSFERRED') then return; end if;

  select * into v_listing from ticket_listings where id = v_order.listing_id for update;

  if v_order.status = 'CANCELLED' then

    if v_listing.status <> 'ACTIVE' then raise exception 'ORDER_NOT_PAYABLE'; end if;
    if exists (select 1 from orders o where o.listing_id = v_order.listing_id and o.id <> v_order.id
               and o.status in ('CREATED','PAYMENT_PENDING','PAID','TRANSFERRED')) then
      raise exception 'ORDER_NOT_PAYABLE';
    end if;
  elsif v_order.status <> 'PAYMENT_PENDING' then
    raise exception 'ORDER_NOT_PAYABLE';
  end if;

  update orders set status = 'PAID', updated_at = now() where id = p_order_id;
  update ticket_listings set status = 'SOLD', sold_at = now(), reserved_by = null, reservation_expires_at = null, updated_at = now() where id = v_order.listing_id;
  update tickets set status = 'SOLD', updated_at = now() where id = v_listing.ticket_id;

  insert into ticket_transfers (order_id, ticket_id, from_user_id, to_user_id, status)
  values (v_order.id, v_listing.ticket_id, v_order.seller_id, v_order.buyer_id, 'PENDING');

  insert into notifications (user_id, type, title, body) values
    (v_order.buyer_id, 'PAYMENT_COMPLETED', 'Payment successful', 'Your ticket purchase is confirmed.'),
    (v_order.seller_id, 'TICKET_SOLD', 'Your ticket sold', 'Your listed ticket has been purchased.');
end $$;

create table if not exists payment_issues (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id),
  kind text not null,
  amount numeric(10,2),
  refund_status text not null default 'PENDING',
  detail text,
  created_at timestamptz not null default now(),
  unique (order_id, kind)
);

create table if not exists seller_payouts (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references orders(id),
  seller_id uuid not null references profiles(id),
  amount numeric(10,2) not null,
  status text not null default 'PENDING',
  utr text,
  paid_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_payouts_status on seller_payouts(status, created_at);

create table if not exists rate_limits (
  key text primary key,
  count int not null,
  reset_at timestamptz not null
);

create or replace function rate_limit_hit(p_key text, p_limit int, p_window_seconds int) returns boolean
language plpgsql security definer as $$
declare v_count int;
begin
  insert into rate_limits(key, count, reset_at) values (p_key, 1, now() + make_interval(secs => p_window_seconds))
  on conflict (key) do update
    set count = case when rate_limits.reset_at < now() then 1 else rate_limits.count + 1 end,
        reset_at = case when rate_limits.reset_at < now() then now() + make_interval(secs => p_window_seconds) else rate_limits.reset_at end
  returning count into v_count;
  return v_count <= p_limit;
end $$;

create or replace function purge_rate_limits() returns void language sql as $$ delete from rate_limits where reset_at < now() - interval '1 hour' $$;

create or replace function release_expired_reservations() returns int
language plpgsql as $$
declare n int;
begin
  with expired as (
    update ticket_listings
       set status = 'ACTIVE', reserved_by = null, reserved_at = null, reservation_expires_at = null, updated_at = now()
     where status = 'RESERVED' and reservation_expires_at < now()
    returning id, ticket_id
  ), t as (
    update tickets set status = 'LISTED', updated_at = now() where id in (select ticket_id from expired)
  ), o as (
    update orders set status = 'CANCELLED', updated_at = now()
     where status = 'PAYMENT_PENDING' and listing_id in (select id from expired)
  )
  select count(*) into n from expired;
  return n;
end $$;

alter table payment_issues add column if not exists refund_attempts int not null default 0;

alter table payment_issues add column if not exists last_attempt_at timestamptz;

alter table payment_issues add column if not exists last_error text;

create index if not exists idx_payment_issues_open on payment_issues(refund_status, last_attempt_at)
  where refund_status in ('PENDING','REFUND_FAILED');

create or replace function finalize_paid_order(p_order_id uuid) returns void
language plpgsql as $$
declare
  v_order orders%rowtype;
  v_listing ticket_listings%rowtype;
begin
  select * into v_order from orders where id = p_order_id for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if v_order.status in ('PAID','TRANSFERRED') then return; end if;

  select * into v_listing from ticket_listings where id = v_order.listing_id for update;

  if v_order.status = 'CANCELLED' then
    if v_listing.status <> 'ACTIVE' then raise exception 'ORDER_NOT_PAYABLE'; end if;
    if exists (select 1 from orders o where o.listing_id = v_order.listing_id and o.id <> v_order.id
               and o.status in ('CREATED','PAYMENT_PENDING','PAID','TRANSFERRED')) then
      raise exception 'ORDER_NOT_PAYABLE';
    end if;
  elsif v_order.status <> 'PAYMENT_PENDING' then
    raise exception 'ORDER_NOT_PAYABLE';
  end if;

  update orders set status = 'PAID', updated_at = now() where id = p_order_id;
  update ticket_listings set status = 'SOLD', sold_at = now(), reserved_by = null, reservation_expires_at = null, updated_at = now() where id = v_order.listing_id;
  update tickets set status = 'SOLD', updated_at = now() where id = v_listing.ticket_id;

  insert into ticket_transfers (order_id, ticket_id, from_user_id, to_user_id, status)
  values (v_order.id, v_listing.ticket_id, v_order.seller_id, v_order.buyer_id, 'PENDING');

  insert into notifications (user_id, type, title, body) values
    (v_order.buyer_id, 'PAYMENT_COMPLETED', 'Payment successful', 'Your ticket purchase is confirmed.'),
    (v_order.seller_id, 'TICKET_SOLD', 'Your ticket sold', 'Your listed ticket has been purchased.');

  if exists (select 1 from payments where order_id = p_order_id and provider = 'phonepe' and status = 'SUCCEEDED') then
    insert into seller_payouts (order_id, seller_id, amount)
    values (v_order.id, v_order.seller_id, v_order.ticket_price)
    on conflict (order_id) do nothing;
  end if;
end $$;

insert into seller_payouts (order_id, seller_id, amount)
select o.id, o.seller_id, o.ticket_price
from orders o
where o.status in ('PAID','TRANSFERRED')
  and exists (select 1 from payments p where p.order_id = o.id and p.provider = 'phonepe' and p.status = 'SUCCEEDED')
  and not exists (select 1 from seller_payouts sp where sp.order_id = o.id)
on conflict (order_id) do nothing;

create or replace function reserve_listing_for_purchase(
  p_listing_id uuid,
  p_buyer_id uuid,
  p_idempotency_key text
) returns table (order_id uuid, ticket_price numeric, platform_fee numeric, total_amount numeric)
language plpgsql
as $$
declare
  v_listing ticket_listings%rowtype;
  v_ticket tickets%rowtype;
  v_existing_order orders%rowtype;
  v_total numeric(10,2);
begin
  select * into v_existing_order from orders where idempotency_key = p_idempotency_key;
  if found then
    if v_existing_order.buyer_id <> p_buyer_id then raise exception 'IDEMPOTENCY_KEY_CONFLICT'; end if;
    return query select v_existing_order.id, v_existing_order.ticket_price,
      v_existing_order.platform_fee, v_existing_order.total_amount;
    return;
  end if;

  select * into v_listing from ticket_listings where id = p_listing_id for update;
  if not found then raise exception 'LISTING_NOT_FOUND'; end if;
  if v_listing.status <> 'ACTIVE' then raise exception 'LISTING_NOT_AVAILABLE'; end if;
  if v_listing.seller_id = p_buyer_id then raise exception 'CANNOT_BUY_OWN_LISTING'; end if;

  select * into v_ticket from tickets where id = v_listing.ticket_id for update;
  if v_ticket.status <> 'LISTED' then raise exception 'TICKET_NOT_AVAILABLE'; end if;

  v_total := v_listing.resale_price + v_listing.platform_fee;

  update ticket_listings
    set status = 'RESERVED', reserved_by = p_buyer_id, reserved_at = now(),
        reservation_expires_at = now() + interval '15 minutes', updated_at = now()
    where id = p_listing_id;

  update tickets set status = 'RESERVED', updated_at = now() where id = v_ticket.id;

  insert into orders (listing_id, buyer_id, seller_id, ticket_price, platform_fee, total_amount, status, idempotency_key)
  values (p_listing_id, p_buyer_id, v_listing.seller_id, v_listing.resale_price, v_listing.platform_fee, v_total, 'PAYMENT_PENDING', p_idempotency_key)
  returning * into v_existing_order;

  return query select v_existing_order.id, v_existing_order.ticket_price,
    v_existing_order.platform_fee, v_existing_order.total_amount;
end;
$$;

create or replace function finalize_paid_order(p_order_id uuid) returns void
language plpgsql as $$
declare
  v_order orders%rowtype;
  v_listing ticket_listings%rowtype;
begin
  select * into v_order from orders where id = p_order_id for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if v_order.status in ('PAID','TRANSFERRED') then return; end if;

  select * into v_listing from ticket_listings where id = v_order.listing_id for update;

  if v_order.status = 'CANCELLED' then
    if v_listing.status <> 'ACTIVE' then raise exception 'ORDER_NOT_PAYABLE'; end if;
    if exists (select 1 from orders o where o.listing_id = v_order.listing_id and o.id <> v_order.id
               and o.status in ('CREATED','PAYMENT_PENDING','PAID','TRANSFERRED')) then
      raise exception 'ORDER_NOT_PAYABLE';
    end if;
  elsif v_order.status <> 'PAYMENT_PENDING' then
    raise exception 'ORDER_NOT_PAYABLE';
  end if;

  update orders set status = 'PAID', updated_at = now() where id = p_order_id;
  update ticket_listings set status = 'SOLD', sold_at = now(), reserved_by = null, reservation_expires_at = null, updated_at = now() where id = v_order.listing_id;
  update tickets set status = 'SOLD', updated_at = now() where id = v_listing.ticket_id;

  insert into ticket_transfers (order_id, ticket_id, from_user_id, to_user_id, status)
  values (v_order.id, v_listing.ticket_id, v_order.seller_id, v_order.buyer_id, 'PENDING');

  insert into notifications (user_id, type, title, body) values
    (v_order.buyer_id, 'PAYMENT_COMPLETED', 'Payment successful', 'Your ticket purchase is confirmed.'),
    (v_order.seller_id, 'TICKET_SOLD', 'Your ticket sold', 'Your listed ticket has been purchased.');

  if exists (select 1 from payments where order_id = p_order_id and provider in ('phonepe', 'razorpay') and status = 'SUCCEEDED') then
    insert into seller_payouts (order_id, seller_id, amount)
    values (v_order.id, v_order.seller_id, v_order.ticket_price)
    on conflict (order_id) do nothing;
  end if;
end $$;

insert into seller_payouts (order_id, seller_id, amount)
select o.id, o.seller_id, o.ticket_price
from orders o
where o.status in ('PAID','TRANSFERRED')
  and exists (select 1 from payments p where p.order_id = o.id and p.provider in ('phonepe', 'razorpay') and p.status = 'SUCCEEDED')
  and not exists (select 1 from seller_payouts sp where sp.order_id = o.id)
on conflict (order_id) do nothing;

create extension if not exists pg_trgm;

create table if not exists marketplace_categories (
  id uuid primary key default gen_random_uuid(),
  name text not null unique check (char_length(name) between 2 and 60),
  slug text not null unique check (slug ~ '^[a-z0-9-]{2,60}$'),
  description text check (description is null or char_length(description) <= 400),
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

insert into marketplace_categories (name, slug, sort_order, description) values
  ('Books & Study Materials','books-study-materials',1,'Engineering textbooks, programming books, competitive exam books, previous semester books, lab manuals, handwritten notes, academic reference materials'),
  ('Electronics','electronics',2,'Scientific & engineering calculators, laptops, keyboards, computer accessories, headphones, electronic components'),
  ('College Essentials','college-essentials',3,'Lab coats, drawing instruments, record books, stationery, college bags, ID card holders'),
  ('Hostel Essentials','hostel-essentials',4,'Study tables, chairs, mattresses, pillows, buckets, storage boxes, lamps, other hostel accessories'),
  ('Other Products','other-products',5,'Sports equipment, bicycles, fashion accessories, general student products')
on conflict (slug) do nothing;

create table if not exists marketplace_colleges (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 160),
  city text not null check (char_length(city) between 2 and 80),
  state text check (state is null or char_length(state) <= 80),
  created_by uuid references profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create unique index if not exists uq_mkt_colleges_name_city on marketplace_colleges (lower(name), lower(city));

create index if not exists idx_mkt_colleges_name_trgm on marketplace_colleges using gin (name gin_trgm_ops);

insert into marketplace_colleges (name, city, state) values
  ('IIT Hyderabad','Sangareddy','Telangana'),('IIIT Hyderabad','Hyderabad','Telangana'),('Osmania University','Hyderabad','Telangana'),
  ('JNTU Hyderabad','Hyderabad','Telangana'),('BITS Pilani, Hyderabad Campus','Hyderabad','Telangana'),('University of Hyderabad','Hyderabad','Telangana'),
  ('NIT Warangal','Warangal','Telangana'),('IIT Bombay','Mumbai','Maharashtra'),('IIT Delhi','New Delhi','Delhi'),('IIT Madras','Chennai','Tamil Nadu'),
  ('IIT Kanpur','Kanpur','Uttar Pradesh'),('IIT Kharagpur','Kharagpur','West Bengal'),('NIT Trichy','Tiruchirappalli','Tamil Nadu'),
  ('NIT Surathkal','Mangaluru','Karnataka'),('BITS Pilani','Pilani','Rajasthan'),('Anna University','Chennai','Tamil Nadu'),
  ('Delhi Technological University','New Delhi','Delhi'),('VIT Vellore','Vellore','Tamil Nadu')
on conflict do nothing;

create table if not exists marketplace_student_profiles (
  user_id uuid primary key references profiles(id) on delete cascade,
  college_name text check (college_name is null or char_length(college_name) between 2 and 160),
  college_city text check (college_city is null or char_length(college_city) <= 80),
  college_state text check (college_state is null or char_length(college_state) <= 80),
  verified boolean not null default false,
  verified_at timestamptz,
  verified_by uuid references profiles(id) on delete set null,
  suspended boolean not null default false,
  suspended_reason text check (suspended_reason is null or char_length(suspended_reason) <= 300),
  suspended_at timestamptz,
  updated_at timestamptz not null default now()
);

create table if not exists marketplace_promo_plans (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 60),
  duration_days int not null check (duration_days between 1 and 90),
  price numeric(10,2) not null check (price >= 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

insert into marketplace_promo_plans (name, duration_days, price)
select v.name, v.d, 0 from (values ('3-day featured',3),('7-day featured',7),('15-day featured',15)) v(name,d)
where not exists (select 1 from marketplace_promo_plans);

create table if not exists marketplace_settings (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now()
);

insert into marketplace_settings (key, value) values
  ('require_moderation','false'::jsonb),
  ('commission_rate_percent','0'::jsonb),
  ('max_active_listings_per_user','30'::jsonb)
on conflict (key) do nothing;

create table if not exists marketplace_products (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references profiles(id) on delete cascade,
  title text not null check (char_length(title) between 3 and 120),
  description text not null check (char_length(description) between 10 and 2000),
  category_id uuid not null references marketplace_categories(id),
  selling_price numeric(10,2) not null check (selling_price >= 0 and selling_price <= 10000000),
  original_price numeric(10,2) check (original_price is null or (original_price >= 0 and original_price <= 10000000)),
  condition text not null check (condition in ('brand_new','like_new','good','acceptable')),
  price_type text not null default 'negotiable' check (price_type in ('negotiable','fixed')),
  college_name text not null check (char_length(college_name) between 2 and 160),
  college_location text check (college_location is null or char_length(college_location) <= 160),
  city text not null check (char_length(city) between 2 and 80),
  state text check (state is null or char_length(state) <= 80),
  contact_method text not null default 'chat_and_offers' check (contact_method in ('chat_and_offers','chat_only','offers_only')),
  pickup_available boolean not null default true,
  meet_on_campus boolean not null default false,
  delivery_available boolean not null default false,
  images text[] not null check (array_length(images,1) between 1 and 5),
  status text not null default 'active' check (status in ('pending','active','paused','sold','removed','rejected')),
  moderation_note text check (moderation_note is null or char_length(moderation_note) <= 300),
  is_featured boolean not null default false,
  featured_until timestamptz,
  views_count int not null default 0,
  sold_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (original_price is null or original_price >= selling_price)
);

create index if not exists idx_mkt_products_status_created on marketplace_products (status, created_at desc);

create index if not exists idx_mkt_products_seller on marketplace_products (seller_id, status);

create index if not exists idx_mkt_products_category on marketplace_products (category_id, status);

create index if not exists idx_mkt_products_college on marketplace_products (lower(college_name), status);

create index if not exists idx_mkt_products_city on marketplace_products (lower(city), status);

create index if not exists idx_mkt_products_price on marketplace_products (status, selling_price);

create index if not exists idx_mkt_products_featured on marketplace_products (featured_until) where featured_until is not null;

create index if not exists idx_mkt_products_title_trgm on marketplace_products using gin (title gin_trgm_ops);

create index if not exists idx_mkt_products_college_trgm on marketplace_products using gin (college_name gin_trgm_ops);

create table if not exists marketplace_wishlist (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id) on delete cascade,
  product_id uuid not null references marketplace_products(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (user_id, product_id)
);

create index if not exists idx_mkt_wishlist_user on marketplace_wishlist (user_id, created_at desc);

create table if not exists marketplace_conversations (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references marketplace_products(id) on delete cascade,
  buyer_id uuid not null references profiles(id) on delete cascade,
  seller_id uuid not null references profiles(id) on delete cascade,
  last_message_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (product_id, buyer_id),
  check (buyer_id <> seller_id)
);

create index if not exists idx_mkt_conv_buyer on marketplace_conversations (buyer_id, last_message_at desc);

create index if not exists idx_mkt_conv_seller on marketplace_conversations (seller_id, last_message_at desc);

create table if not exists marketplace_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references marketplace_conversations(id) on delete cascade,
  sender_id uuid not null references profiles(id) on delete cascade,
  receiver_id uuid not null references profiles(id) on delete cascade,
  message text not null check (char_length(message) between 1 and 1000),
  read_at timestamptz,
  created_at timestamptz not null default now(),
  check (sender_id <> receiver_id)
);

create index if not exists idx_mkt_msgs_conv on marketplace_messages (conversation_id, created_at);

create table if not exists marketplace_offers (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references marketplace_products(id) on delete cascade,
  buyer_id uuid not null references profiles(id) on delete cascade,
  seller_id uuid not null references profiles(id) on delete cascade,
  conversation_id uuid references marketplace_conversations(id) on delete set null,
  offered_price numeric(10,2) not null check (offered_price > 0 and offered_price <= 10000000),
  status text not null default 'pending' check (status in ('pending','accepted','rejected','withdrawn','completed','cancelled')),
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  completed_at timestamptz,
  check (buyer_id <> seller_id)
);

create index if not exists idx_mkt_offers_product on marketplace_offers (product_id, status);

create index if not exists idx_mkt_offers_buyer on marketplace_offers (buyer_id, created_at desc);

create index if not exists idx_mkt_offers_seller on marketplace_offers (seller_id, created_at desc);

create unique index if not exists uq_mkt_offers_one_open on marketplace_offers (product_id, buyer_id) where status in ('pending','accepted');

create table if not exists marketplace_transactions (
  id uuid primary key default gen_random_uuid(),
  offer_id uuid not null unique references marketplace_offers(id) on delete restrict,
  product_id uuid not null references marketplace_products(id) on delete restrict,
  seller_id uuid not null references profiles(id) on delete restrict,
  buyer_id uuid not null references profiles(id) on delete restrict,
  amount numeric(10,2) not null check (amount > 0),
  confirmation_method text not null default 'seller_confirmed' check (confirmation_method in ('seller_confirmed','payment_gateway')),
  verified boolean not null default false,
  payment_reference text,
  commission_rate_percent numeric(5,2),
  commission_amount numeric(10,2),
  created_at timestamptz not null default now(),
  check (commission_amount is null or verified)
);

create index if not exists idx_mkt_tx_created on marketplace_transactions (created_at desc);

create table if not exists marketplace_reports (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references marketplace_products(id) on delete cascade,
  reporter_id uuid not null references profiles(id) on delete cascade,
  reason text not null check (reason in ('prohibited_item','scam_or_fraud','misleading','duplicate','inappropriate','other')),
  details text check (details is null or char_length(details) <= 500),
  status text not null default 'open' check (status in ('open','upheld','dismissed')),
  resolved_by uuid references profiles(id) on delete set null,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  unique (product_id, reporter_id)
);

create index if not exists idx_mkt_reports_status on marketplace_reports (status, created_at desc);

create table if not exists marketplace_promotions (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references marketplace_products(id) on delete cascade,
  seller_id uuid not null references profiles(id) on delete cascade,
  plan_id uuid references marketplace_promo_plans(id) on delete set null,
  plan text not null,
  duration_days int not null check (duration_days > 0),
  amount numeric(10,2) not null check (amount >= 0),
  status text not null default 'pending' check (status in ('pending','active','expired','cancelled')),
  payment_status text not null default 'unpaid' check (payment_status in ('unpaid','paid','waived')),
  payment_reference text,
  start_date timestamptz,
  end_date timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_mkt_promos_status on marketplace_promotions (status, end_date);

create index if not exists idx_mkt_promos_seller on marketplace_promotions (seller_id, created_at desc);

create unique index if not exists uq_mkt_promos_one_open on marketplace_promotions (product_id) where status in ('pending','active');

create or replace function marketplace_complete_offer(p_offer uuid, p_seller uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare o marketplace_offers%rowtype; tx uuid;
begin
  select * into o from marketplace_offers where id = p_offer for update;
  if not found or o.seller_id <> p_seller then raise exception 'OFFER_NOT_FOUND'; end if;
  if o.status <> 'accepted' then raise exception 'OFFER_NOT_ACCEPTED'; end if;
  perform 1 from marketplace_products where id = o.product_id and status in ('active','paused') for update;
  if not found then raise exception 'PRODUCT_NOT_AVAILABLE'; end if;
  update marketplace_offers set status = 'completed', completed_at = now() where id = o.id;
  update marketplace_offers set status = 'cancelled', responded_at = now()
    where product_id = o.product_id and id <> o.id and status in ('pending','accepted');
  update marketplace_products set status = 'sold', sold_at = now(), updated_at = now(), is_featured = false, featured_until = null where id = o.product_id;
  update marketplace_promotions set status = 'cancelled' where product_id = o.product_id and status in ('pending','active');
  insert into marketplace_transactions (offer_id, product_id, seller_id, buyer_id, amount)
    values (o.id, o.product_id, o.seller_id, o.buyer_id, o.offered_price) returning id into tx;
  return tx;
end $$;

create or replace function marketplace_bump_views(p_product uuid) returns void
language sql security definer set search_path = public as $$
  update marketplace_products set views_count = views_count + 1 where id = p_product and status = 'active';
$$;

-- Clerk identity (profiles.id stays the internal uuid used by every FK)
alter table profiles add column if not exists clerk_user_id text;
alter table profiles add column if not exists email text;
create unique index if not exists profiles_clerk_user_id_key on profiles(clerk_user_id);
create index if not exists profiles_email_idx on profiles(lower(email));
alter table profiles alter column id set default gen_random_uuid();
