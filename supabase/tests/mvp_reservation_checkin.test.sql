BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

-- Deterministic fixtures are isolated to the ephemeral CI database and rolled
-- back at the end of this test. Never run this file against a hosted project.
INSERT INTO auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, recovery_token, email_change_token_new, email_change
) VALUES
  ('00000000-0000-0000-0000-000000000000', '91000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'ci-attendee@qpassa.test', 'disabled', NOW(), '{"provider":"email","providers":["email"]}', '{"full_name":"CI Attendee"}', NOW(), NOW(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', '91000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'ci-organizer@qpassa.test', 'disabled', NOW(), '{"provider":"email","providers":["email"]}', '{"full_name":"CI Organizer"}', NOW(), NOW(), '', '', '', '')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.profiles (id, email, full_name, role)
VALUES
  ('91000000-0000-4000-8000-000000000001', 'ci-attendee@qpassa.test', 'CI Attendee', 'customer'),
  ('91000000-0000-4000-8000-000000000002', 'ci-organizer@qpassa.test', 'CI Organizer', 'customer')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.organizers (id, user_id, name, verified, account_status, visibility)
VALUES ('92000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000002', 'CI Organizer', FALSE, 'pending', 'public')
ON CONFLICT (id) DO NOTHING;
UPDATE public.organizers SET account_status = 'approved'
WHERE id = '92000000-0000-4000-8000-000000000001';

INSERT INTO public.events (
  id, organizer_id, title, category, date, time, end_date, end_time,
  venue, city, capacity, max_reservations_per_user, status
) VALUES
  ('93000000-0000-4000-8000-000000000001', '92000000-0000-4000-8000-000000000001', 'CI Free Event', 'Music', DATE '2099-06-20', TIME '18:00', DATE '2099-06-20', TIME '23:00', 'CI Test Venue', 'Bujumbura', 3, 2, 'published'),
  ('93000000-0000-4000-8000-000000000002', '92000000-0000-4000-8000-000000000001', 'CI Other Event', 'Music', DATE '2099-06-21', TIME '18:00', DATE '2099-06-21', TIME '23:00', 'CI Test Venue', 'Bujumbura', 1, 1, 'published')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.ticket_tiers (id, event_id, name, price, quantity, sold, ticket_type, group_size)
VALUES ('94000000-0000-4000-8000-000000000001', '93000000-0000-4000-8000-000000000001', 'CI Free', 0, 3, 0, 'non_consumable', 1)
ON CONFLICT (id) DO NOTHING;

UPDATE public.platform_settings SET ticket_sales_enabled = TRUE WHERE id = TRUE;

SELECT extensions.plan(16);
SELECT extensions.is(
  has_function_privilege('authenticated', 'public.create_free_ticket_order(uuid,uuid,integer,text,text,uuid,text)', 'EXECUTE'),
  TRUE,
  'attendees can execute the free reservation RPC'
);
SELECT extensions.is(
  has_function_privilege('authenticated', 'public.check_in_ticket(text,uuid)', 'EXECUTE'),
  TRUE,
  'authenticated scanners can execute event-scoped check-in'
);
SELECT extensions.is(
  has_function_privilege('authenticated', 'public.check_in_ticket(text)', 'EXECUTE'),
  FALSE,
  'event-agnostic check-in is disabled'
);
SELECT extensions.is(
  has_table_privilege('authenticated', 'public.orders', 'INSERT'),
  FALSE,
  'attendees cannot insert orders directly'
);
SELECT extensions.is(
  has_table_privilege('authenticated', 'public.tickets', 'INSERT'),
  FALSE,
  'attendees cannot insert tickets directly'
);

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '91000000-0000-4000-8000-000000000001', TRUE);
SELECT set_config('request.jwt.claims', '{"sub":"91000000-0000-4000-8000-000000000001","role":"authenticated"}', TRUE);

SELECT throws_ok(
  $$SELECT public.create_free_ticket_order(
    '93000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001',
    1, 'Ignored Name', 'ignored@example.test', '95000000-0000-4000-8000-000000000000'::UUID
  )$$,
  'P0001',
  'Confirm that you are at least 18 years old before reserving a free ticket',
  'a free reservation requires an age attestation'
);
SELECT extensions.lives_ok(
  $$SELECT public.record_my_18_plus_attestation()$$,
  'an authenticated attendee can record an age attestation'
);

SELECT extensions.is(
  public.create_free_ticket_order(
    '93000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001',
    1, 'Ignored Name', 'ignored@example.test', '95000000-0000-4000-8000-000000000001'::UUID
  ),
  public.create_free_ticket_order(
    '93000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001',
    1, 'Ignored Name', 'ignored@example.test', '95000000-0000-4000-8000-000000000001'::UUID
  ),
  'repeating the same reservation key returns the same order'
);
SELECT extensions.is(
  public.create_free_ticket_order(
    '93000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001',
    1, 'Ignored Name', 'ignored@example.test', '95000000-0000-4000-8000-000000000002'::UUID
  ) IS NOT NULL,
  TRUE,
  'a second distinct reservation is allowed up to the configured event limit'
);
SELECT throws_ok(
  $$SELECT public.create_free_ticket_order(
    '93000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001',
    1, 'Ignored Name', 'ignored@example.test', '95000000-0000-4000-8000-000000000003'::UUID
  )$$,
  'P0001',
  'Maximum reservations per account reached for this event',
  'a third reservation is rejected when the event limit is two'
);
SELECT throws_ok(
  $$SELECT public.create_free_ticket_order(
    '93000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001',
    2, 'Ignored Name', 'ignored@example.test', '95000000-0000-4000-8000-000000000004'::UUID
  )$$,
  'P0001',
  'Only one ticket per reservation is available',
  'a single reservation cannot issue more than one ticket'
);
SELECT extensions.is(
  (SELECT COUNT(*)::INTEGER FROM public.tickets t JOIN public.orders o ON o.id = t.order_id
    WHERE o.customer_id = '91000000-0000-4000-8000-000000000001'
      AND o.event_id = '93000000-0000-4000-8000-000000000001'),
  2,
  'exactly two tickets exist after two distinct successful reservations and an idempotent retry'
);

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '91000000-0000-4000-8000-000000000002', TRUE);
SELECT set_config('request.jwt.claims', '{"sub":"91000000-0000-4000-8000-000000000002","role":"authenticated"}', TRUE);
SET LOCAL ROLE authenticated;

SELECT extensions.is(
  public.has_organizer_permission('92000000-0000-4000-8000-000000000001', 'checkin'),
  TRUE,
  'the approved event organizer has check-in permission for its organizer workspace'
);
SELECT extensions.is(
  (SELECT ticket_status FROM public.check_in_ticket(
    (SELECT t.qr_code FROM public.tickets t JOIN public.orders o ON o.id = t.order_id
      WHERE o.customer_id = '91000000-0000-4000-8000-000000000001'
        AND o.event_id = '93000000-0000-4000-8000-000000000001' LIMIT 1),
    '93000000-0000-4000-8000-000000000002'
  )),
  'wrong_event',
  'a ticket scanned against another event is rejected'
);
SELECT extensions.is(
  (SELECT ticket_status FROM public.check_in_ticket(
    (SELECT t.qr_code FROM public.tickets t JOIN public.orders o ON o.id = t.order_id
      WHERE o.customer_id = '91000000-0000-4000-8000-000000000001'
        AND o.event_id = '93000000-0000-4000-8000-000000000001' LIMIT 1),
    '93000000-0000-4000-8000-000000000001'
  )),
  'valid',
  'the ticket is still valid after a wrong-event scan'
);
SELECT extensions.is(
  (SELECT ticket_status FROM public.check_in_ticket(
    (SELECT t.qr_code FROM public.tickets t JOIN public.orders o ON o.id = t.order_id
      WHERE o.customer_id = '91000000-0000-4000-8000-000000000001'
        AND o.event_id = '93000000-0000-4000-8000-000000000001' LIMIT 1),
    '93000000-0000-4000-8000-000000000001'
  )),
  'used',
  'a repeat scan is reported as already used'
);

SELECT * FROM extensions.finish();
ROLLBACK;
