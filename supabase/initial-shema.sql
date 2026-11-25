-- ============================================================
-- معلم (M3allem) — Supabase Schema v0.1
-- Blueprint (Step 1) — Not production-ready yet
-- ============================================================

create extension if not exists "pgcrypto";

-- ============================================================
-- 1. CITIES — المدن المغطاة
-- ============================================================
create table cities (
  id uuid primary key default gen_random_uuid(),
  name_ar text not null,
  name_fr text not null,
  slug text unique not null,
  region text,
  latitude numeric(10, 7),
  longitude numeric(10, 7),
  is_active boolean default true,
  provider_count int default 0,
  created_at timestamptz default now()
);
create index idx_cities_active on cities(is_active) where is_active = true;

-- ============================================================
-- 2. SERVICES — الكتالوج المركزي (5 خدمات)
-- ============================================================
create table services (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null,
  name_ar text not null,
  name_fr text not null,
  description_ar text,
  icon text,          -- FontAwesome class e.g. "fa-faucet-drip"
  color_start text,   -- hex for card gradient start
  color_end text,     -- hex for card gradient end
  is_active boolean default true,
  sort_order int default 0,
  created_at timestamptz default now()
);

-- Seed: 5 الخدمات الأساسية
insert into services (slug, name_ar, name_fr, icon, color_start, color_end, sort_order) values
  ('plumbing',    'السباكة',           'Plomberie',    'fa-faucet-drip',      '#3b82f6', '#1e40af', 1),
  ('electricity', 'الكهرباء',          'Électricité',  'fa-bolt',             '#f59e0b', '#b45309', 2),
  ('hvac',        'التبريد والتكييف',  'Climatisation','fa-snowflake',        '#06b6d4', '#0e7490', 3),
  ('carpentry',   'النجارة',           'Menuiserie',   '#d97706', '#92400e', 'fa-hammer', 4),
  ('painting',    'الصباغة والديكور',  'Peinture',     'fa-paint-roller',     '#ec4899', '#be185d', 5);

-- ============================================================
-- 3. PROFILES — extends auth.users
-- ============================================================
create table profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role text not null default 'user'
    check (role in ('user','provider','admin','moderator')),
  full_name text,
  phone text,
  email text,
  avatar_url text,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);
create index idx_profiles_role on profiles(role);

-- ============================================================
-- 4. PROVIDERS — الحرفي / الشركة
-- ============================================================
create table providers (
  id uuid primary key references profiles(id) on delete cascade,
  city_id uuid references cities(id),
  bio text,
  languages text[] default '{ar}',

  verification_status text not null default 'pending'
    check (verification_status in ('pending','verified','suspended','banned')),
  verification_level text default 'none'
    check (verification_level in ('none','id_only','full')),
  id_card_url text,
  criminal_record_url text,
  verified_at timestamptz,
  verified_by uuid references profiles(id),

  -- Performance metrics (auto-calculated via triggers later)
  score numeric(5,2) default 50 check (score between 0 and 100),
  rating_avg numeric(3,2) default 0,
  rating_count int default 0,
  total_jobs int default 0,
  accepted_count int default 0,
  received_count int default 0,

  -- Financial
  wallet_balance numeric(10,2) default 0,

  -- Status
  is_available boolean default true,
  suspended_until timestamptz,

  created_at timestamptz default now(),
  updated_at timestamptz default now()
);
create index idx_providers_city on providers(city_id);
create index idx_providers_status on providers(verification_status);
create index idx_providers_score on providers(score desc);

-- ============================================================
-- 5. PROVIDER_SERVICES — ربط الحرفي بالخدمات والمدن
-- ============================================================
create table provider_services (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references providers(id) on delete cascade,
  service_id uuid not null references services(id),
  city_id uuid not null references cities(id),
  base_price numeric(10,2),
  is_available boolean default true,
  created_at timestamptz default now(),
  unique(provider_id, service_id, city_id)
);
create index idx_prov_svc_lookup on provider_services(city_id, service_id) where is_available = true;

-- ============================================================
-- 6. REQUESTS — طلبات العملاء (Guest allowed)
-- ============================================================
create table requests (
  id uuid primary key default gen_random_uuid(),
  order_token text unique not null default encode(gen_random_bytes(12), 'base64'),

  city_id uuid not null references cities(id),
  service_id uuid not null references services(id),
  description text not null,
  address_hint text,

  urgency text not null default 'normal'
    check (urgency in ('normal','urgent')),
  budget_hint numeric(10,2),
  preferred_time timestamptz,

  status text not null default 'pending'
    check (status in ('pending','offered','accepted','pending_payment','paid','in_progress','completed','cancelled','expired')),

  client_user_id uuid references profiles(id),  -- optional if logged in

  expires_at timestamptz default (now() + interval '2 hours'),
  accepted_at timestamptz,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);
create index idx_requests_status on requests(status);
create index idx_requests_city_service on requests(city_id, service_id) where status = 'pending';
create index idx_requests_token on requests(order_token);

-- ============================================================
-- 7. REQUEST_CONTACTS — بيانات العميل (محمية)
-- ============================================================
create table request_contacts (
  request_id uuid primary key references requests(id) on delete cascade,
  client_name text not null,
  client_phone text not null,
  client_email text,
  created_at timestamptz default now()
);

-- ============================================================
-- 8. OFFERS — عروض الحرفيين على الطلبات
-- ============================================================
create table offers (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references requests(id) on delete cascade,
  provider_id uuid not null references providers(id),

  status text not null default 'pending'
    check (status in ('pending','accepted','declined','expired')),
  deposit_amount numeric(10,2) not null default 50,
  estimated_price numeric(10,2),
  notes text,

  expires_at timestamptz default (now() + interval '15 minutes'),
  responded_at timestamptz,
  created_at timestamptz default now(),
  unique(request_id, provider_id)
);
create index idx_offers_provider on offers(provider_id, status);
create index idx_offers_request on offers(request_id);

-- ============================================================
-- 9. BOOKINGS — تُنشأ بعد دفع العربون
-- ============================================================
create table bookings (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references requests(id),
  offer_id uuid not null references offers(id),
  provider_id uuid not null references providers(id),

  deposit_amount numeric(10,2) not null,
  deposit_paid_at timestamptz,
  total_amount numeric(10,2),
  commission_amount numeric(10,2),

  status text not null default 'confirmed'
    check (status in ('confirmed','in_progress','completed','cancelled','disputed','refunded')),

  scheduled_at timestamptz,
  started_at timestamptz,
  completed_at timestamptz,
  cancelled_at timestamptz,
  cancel_reason text,

  created_at timestamptz default now(),
  updated_at timestamptz default now()
);
create index idx_bookings_provider on bookings(provider_id, status);
create index idx_bookings_request on bookings(request_id);

-- ============================================================
-- 10. ESCROW_TRANSACTIONS — حركة أموال العربون
-- ============================================================
create table escrow_transactions (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references bookings(id) on delete cascade,
  amount numeric(10,2) not null,
  status text not null default 'held'
    check (status in ('held','released','refunded','split')),
  released_at timestamptz,
  refunded_at timestamptz,
  refund_amount numeric(10,2),
  notes text,
  created_at timestamptz default now()
);
create index idx_escrow_booking on escrow_transactions(booking_id);

-- ============================================================
-- 11. WALLET_TRANSACTIONS — محفظة الحرفي
-- ============================================================
create table wallet_transactions (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references providers(id) on delete cascade,
  booking_id uuid references bookings(id),
  type text not null check (type in ('credit','withdrawal','adjustment','refund')),
  amount numeric(10,2) not null,
  balance_after numeric(10,2) not null,
  status text default 'completed' check (status in ('pending','completed','failed')),
  notes text,
  created_at timestamptz default now()
);
create index idx_wallet_provider on wallet_transactions(provider_id, created_at desc);

-- ============================================================
-- 12. REVIEWS — تقييمات بعد إتمام الخدمة
-- ============================================================
create table reviews (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid unique not null references bookings(id),
  provider_id uuid not null references providers(id),
  rating int not null check (rating between 1 and 5),
  comment text,
  is_public boolean default true,
  created_at timestamptz default now()
);
create index idx_reviews_provider on reviews(provider_id, created_at desc);

-- ============================================================
-- 13. DISPUTES — النزاعات
-- ============================================================
create table disputes (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references bookings(id),
  opened_by text not null check (opened_by in ('client','provider')),
  reason text not null check (reason in ('no_show','poor_quality','overcharge','cancellation','other')),
  description text not null,
  status text not null default 'open'
    check (status in ('open','under_review','resolved_client','resolved_provider','resolved_split')),
  resolution_notes text,
  resolved_by uuid references profiles(id),
  resolved_at timestamptz,
  created_at timestamptz default now()
);
create index idx_disputes_status on disputes(status);

-- ============================================================
-- 14. STRIKES — نظام الإنذارات (Three-Strikes)
-- ============================================================
create table strikes (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references providers(id) on delete cascade,
  reason text not null,
  severity int not null check (severity between 1 and 3),
  issued_by uuid references profiles(id),
  notes text,
  expires_at timestamptz,
  created_at timestamptz default now()
);
create index idx_strikes_provider on strikes(provider_id, created_at desc);

-- ============================================================
-- 15. NOTIFICATIONS
-- ============================================================
create table notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid references profiles(id),
  recipient_phone text,
  type text not null,
  title_ar text not null,
  body_ar text not null,
  link text,
  channel text default 'in_app' check (channel in ('in_app','sms','email','whatsapp')),
  sent_at timestamptz,
  read_at timestamptz,
  created_at timestamptz default now()
);
create index idx_notif_recipient on notifications(recipient_id, created_at desc);
create index idx_notif_phone on notifications(recipient_phone, created_at desc);

-- ============================================================
-- RLS POLICIES (v0.1 — refined in Step 6)
-- ============================================================
alter table cities               enable row level security;
alter table services             enable row level security;
alter table profiles             enable row level security;
alter table providers            enable row level security;
alter table provider_services    enable row level security;
alter table requests             enable row level security;
alter table request_contacts     enable row level security;
alter table offers               enable row level security;
alter table bookings             enable row level security;
alter table escrow_transactions  enable row level security;
alter table wallet_transactions  enable row level security;
alter table reviews              enable row level security;
alter table disputes             enable row level security;
alter table strikes              enable row level security;
alter table notifications        enable row level security;

create policy "cities_public_read"   on cities   for select using (is_active = true);
create policy "services_public_read" on services for select using (is_active = true);

create policy "profiles_self_read"   on profiles for select using (auth.uid() = id);
create policy "profiles_self_update" on profiles for update using (auth.uid() = id);
create policy "profiles_admin_all"   on profiles for all using (
  exists (select 1 from profiles p where p.id = auth.uid() and p.role = 'admin')
);

create policy "providers_self_update" on providers for update using (auth.uid() = id);

-- Guests can create requests without auth
create policy "requests_public_insert" on requests for insert with check (true);

-- Providers see pending requests in their area of service
create policy "requests_provider_read" on requests for select using (
  exists (
    select 1 from provider_services ps
    where ps.provider_id = auth.uid()
      and ps.city_id = requests.city_id
      and ps.service_id = requests.service_id
      and ps.is_available = true
      and requests.status = 'pending'
  )
);
create policy "requests_self_read" on requests for select using (client_user_id = auth.uid());

-- Client contact info: only admins, or provider with paid booking
create policy "request_contacts_admin" on request_contacts for all using (
  exists (select 1 from profiles p where p.id = auth.uid() and p.role = 'admin')
);
create policy "request_contacts_paid_provider" on request_contacts for select using (
  exists (
    select 1 from bookings b
    where b.request_id = request_contacts.request_id
      and b.provider_id = auth.uid()
      and b.deposit_paid_at is not null
  )
);

create policy "offers_provider_all"     on offers   for all    using (provider_id = auth.uid());
create policy "bookings_provider_read"  on bookings for select using (provider_id = auth.uid());
create policy "bookings_client_read"    on bookings for select using (
  exists (select 1 from requests r where r.id = bookings.request_id and r.client_user_id = auth.uid())
);

create policy "escrow_admin"          on escrow_transactions for all    using (
  exists (select 1 from profiles p where p.id = auth.uid() and p.role = 'admin')
);
create policy "escrow_provider_read"  on escrow_transactions for select using (
  exists (select 1 from bookings b where b.id = escrow_transactions.booking_id and b.provider_id = auth.uid())
);

create policy "wallet_provider_read"  on wallet_transactions for select using (provider_id = auth.uid());
create policy "reviews_public_read"   on reviews             for select using (is_public = true);
create policy "reviews_provider_read" on reviews             for select using (provider_id = auth.uid());
create policy "strikes_provider_read" on strikes             for select using (provider_id = auth.uid());
create policy "strikes_admin_all"     on strikes             for all    using (
  exists (select 1 from profiles p where p.id = auth.uid() and p.role = 'admin')
);
create policy "disputes_admin_all"    on disputes            for all    using (
  exists (select 1 from profiles p where p.id = auth.uid() and p.role = 'admin')
);
create policy "disputes_provider_read" on disputes           for select using (
  exists (select 1 from bookings b where b.id = disputes.booking_id and b.provider_id = auth.uid())
);
create policy "notif_self_read"       on notifications       for select using (recipient_id = auth.uid());

-- ============================================================
-- VIEWS — للاستخدام العام بدون كشف البيانات الحساسة
-- ============================================================
create or replace view providers_public as
  select
    pr.id, pr.bio, pr.rating_avg, pr.rating_count, pr.total_jobs,
    pr.score, pr.languages, pr.is_available,
    pf.full_name, pf.avatar_url,
    c.name_ar as city_name, c.slug as city_slug
  from providers pr
  join profiles pf on pf.id = pr.id
  join cities c on c.id = pr.city_id
  where pr.verification_status = 'verified';

-- ============================================================
-- RPC — تتبع الطلب كضيف عبر order_token
-- ============================================================
create or replace function get_request_by_token(token text)
returns table (
  request_id uuid,
  status text,
  service_name text,
  city_name text,
  description text,
  urgency text,
  created_at timestamptz,
  booking_id uuid,
  provider_name text,
  provider_phone text,
  deposit_amount numeric,
  deposit_paid_at timestamptz
)
language sql security definer
as $$
  select
    r.id, r.status, s.name_ar, c.name_ar, r.description,
    r.urgency, r.created_at, b.id,
    case when b.deposit_paid_at is not null then pf.full_name else null end,
    case when b.deposit_paid_at is not null then pf.phone else null end,
    b.deposit_amount, b.deposit_paid_at
  from requests r
  join services s on s.id = r.service_id
  join cities c on c.id = r.city_id
  left join bookings b on b.request_id = r.id
  left join offers o on o.id = b.offer_id
  left join profiles pf on pf.id = o.provider_id
  where r.order_token = token
  limit 1;
$$;