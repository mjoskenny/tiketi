-- Repeatable local-only development fixtures. Loaded by `supabase db reset`.
-- Password for every fixture user: QPassaLocal!2026
-- Do not run against a linked/hosted project.

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

INSERT INTO auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, recovery_token, email_change_token_new, email_change
)
VALUES
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'admin@qpassa.test', extensions.crypt('QPassaLocal!2026', extensions.gen_salt('bf')), NOW(), '{"provider":"email","providers":["email"]}', '{"full_name":"Local Platform Admin"}', NOW(), NOW(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'organizer@qpassa.test', extensions.crypt('QPassaLocal!2026', extensions.gen_salt('bf')), NOW(), '{"provider":"email","providers":["email"]}', '{"full_name":"Local Event Organizer"}', NOW(), NOW(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'attendee@qpassa.test', extensions.crypt('QPassaLocal!2026', extensions.gen_salt('bf')), NOW(), '{"provider":"email","providers":["email"]}', '{"full_name":"Local Ticket Buyer"}', NOW(), NOW(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-4000-8000-000000000004', 'authenticated', 'authenticated', 'agent1@qpassa.test', extensions.crypt('QPassaLocal!2026', extensions.gen_salt('bf')), NOW(), '{"provider":"email","providers":["email"]}', '{"full_name":"Assigned Local Agent"}', NOW(), NOW(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-4000-8000-000000000005', 'authenticated', 'authenticated', 'agent2@qpassa.test', extensions.crypt('QPassaLocal!2026', extensions.gen_salt('bf')), NOW(), '{"provider":"email","providers":["email"]}', '{"full_name":"Unassigned Local Agent"}', NOW(), NOW(), '', '', '', '')
ON CONFLICT (id) DO UPDATE SET
  email = EXCLUDED.email,
  encrypted_password = EXCLUDED.encrypted_password,
  email_confirmed_at = EXCLUDED.email_confirmed_at,
  raw_app_meta_data = EXCLUDED.raw_app_meta_data,
  raw_user_meta_data = EXCLUDED.raw_user_meta_data,
  updated_at = NOW();

INSERT INTO auth.identities (id, provider_id, user_id, identity_data, provider, created_at, updated_at)
SELECT gen_random_uuid(), u.id::TEXT, u.id,
  jsonb_build_object('sub', u.id::TEXT, 'email', u.email, 'email_verified', true),
  'email', NOW(), NOW()
FROM auth.users u
WHERE u.email IN ('admin@qpassa.test', 'organizer@qpassa.test', 'attendee@qpassa.test', 'agent1@qpassa.test', 'agent2@qpassa.test')
ON CONFLICT (provider_id, provider) DO UPDATE SET
  user_id = EXCLUDED.user_id,
  identity_data = EXCLUDED.identity_data,
  updated_at = NOW();

INSERT INTO public.profiles (id, email, full_name, role, phone)
VALUES
  ('10000000-0000-4000-8000-000000000001', 'admin@qpassa.test', 'Local Platform Admin', 'admin', '+257 79 000 001'),
  ('10000000-0000-4000-8000-000000000002', 'organizer@qpassa.test', 'Local Event Organizer', 'organizer', '+257 79 000 002'),
  ('10000000-0000-4000-8000-000000000003', 'attendee@qpassa.test', 'Local Ticket Buyer', 'customer', '+257 79 000 003'),
  ('10000000-0000-4000-8000-000000000004', 'agent1@qpassa.test', 'Assigned Local Agent', 'customer', '+257 79 000 004'),
  ('10000000-0000-4000-8000-000000000005', 'agent2@qpassa.test', 'Unassigned Local Agent', 'customer', '+257 79 000 005')
ON CONFLICT (id) DO UPDATE SET
  email = EXCLUDED.email,
  full_name = EXCLUDED.full_name,
  role = EXCLUDED.role,
  phone = EXCLUDED.phone;

INSERT INTO public.platform_administrators (user_id, administrator_type, active, granted_at, revoked_at)
VALUES ('10000000-0000-4000-8000-000000000001', 'admin', TRUE, NOW(), NULL)
ON CONFLICT (user_id) DO UPDATE SET administrator_type = 'admin', active = TRUE, revoked_at = NULL;

INSERT INTO public.organizers (id, user_id, name, description, phone, city, verified, account_status)
VALUES ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002', 'QPassa Local Events', 'Local development organizer fixture.', '+257 79 000 002', 'Bujumbura', TRUE, 'approved')
ON CONFLICT (id) DO UPDATE SET
  name = EXCLUDED.name,
  description = EXCLUDED.description,
  verified = EXCLUDED.verified,
  account_status = 'approved';

INSERT INTO public.organizer_members (id, organizer_id, user_id, status)
VALUES
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000004', 'active'),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000005', 'active')
ON CONFLICT (organizer_id, user_id) DO UPDATE SET status = 'active';

INSERT INTO public.events (
  id, organizer_id, title, description, category, date, end_date, time, end_time,
  venue, city, capacity, status, tags, is_featured
)
VALUES (
  '40000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  'QPassa Local Live', 'Seeded event for local end-to-end development.', 'Music',
  DATE '2099-06-20', DATE '2099-06-20', TIME '18:00', TIME '23:00',
  'Local Test Arena', 'Bujumbura', 101, 'published', ARRAY['local', 'development'], FALSE
)
ON CONFLICT (id) DO UPDATE SET
  title = EXCLUDED.title,
  status = 'published',
  date = EXCLUDED.date,
  end_date = EXCLUDED.end_date,
  time = EXCLUDED.time,
  end_time = EXCLUDED.end_time,
  capacity = EXCLUDED.capacity;

INSERT INTO public.ticket_tiers (id, event_id, name, price, description, quantity, sold, ticket_type, group_size)
VALUES
  ('50000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001', 'GENERAL', 30000, 'General admission', 100, 0, 'non_consumable', 1),
  ('50000000-0000-4000-8000-000000000002', '40000000-0000-4000-8000-000000000001', 'VIP', 80000, 'VIP admission', 1, 0, 'non_consumable', 1),
  ('50000000-0000-4000-8000-000000000003', '40000000-0000-4000-8000-000000000001', 'SOLD OUT', 20000, 'Exhausted inventory case', 0, 0, 'non_consumable', 1)
ON CONFLICT (id) DO UPDATE SET
  price = EXCLUDED.price,
  quantity = EXCLUDED.quantity,
  ticket_type = EXCLUDED.ticket_type,
  group_size = EXCLUDED.group_size;

INSERT INTO public.agent_assignments (
  id, organizer_id, user_id, organizer_member_id, event_id, ticket_tier_ids,
  allow_all_ticket_types, commission_rate, ticket_limit, sales_limit, starts_at,
  status, can_sell, can_validate
)
VALUES (
  '60000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  '10000000-0000-4000-8000-000000000004', '30000000-0000-4000-8000-000000000001',
  '40000000-0000-4000-8000-000000000001',
  ARRAY['50000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000002']::UUID[],
  FALSE, 10, 100, 100, NOW() - INTERVAL '1 day', 'active', TRUE, TRUE
)
ON CONFLICT (id) DO UPDATE SET
  status = 'active', can_sell = TRUE, can_validate = TRUE,
  ticket_tier_ids = EXCLUDED.ticket_tier_ids,
  starts_at = EXCLUDED.starts_at, ends_at = NULL;

UPDATE public.platform_settings SET ticket_sales_enabled = TRUE WHERE id = TRUE;

-- Exercise the real atomic sale RPC once. Its fixed idempotency key makes a
-- second seed run a safe replay, preserving one order, payment and ticket.
SELECT set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000004', TRUE);
SELECT set_config('request.jwt.claims', '{"sub":"10000000-0000-4000-8000-000000000004","role":"authenticated"}', TRUE);
SELECT * FROM public.record_agent_manual_sale(
  '60000000-0000-4000-8000-000000000001',
  '50000000-0000-4000-8000-000000000001',
  1,
  'Local Ticket Buyer',
  'attendee@qpassa.test',
  '+257 79 000 003',
  'cash',
  TRUE,
  '70000000-0000-4000-8000-000000000001',
  NULL
);
RESET request.jwt.claim.sub;
RESET request.jwt.claims;
COMMIT;
