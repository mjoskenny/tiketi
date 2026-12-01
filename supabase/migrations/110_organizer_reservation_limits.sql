-- Let organizers configure how many one-ticket reservations each account may
-- make for an event. Existing events retain the previous one-reservation rule.
DO $$
BEGIN
  IF to_regprocedure('public.create_free_ticket_order(uuid,uuid,integer,text,text,uuid,text)') IS NULL
    OR to_regprocedure('public.create_free_ticket_order(uuid,uuid,integer,text,text,text)') IS NULL
    OR to_regprocedure('public.qpassa_enforce_one_free_reservation_per_event()') IS NULL THEN
    RAISE EXCEPTION 'Migrations 107 and 108 reservation functions are required before migration 110';
  END IF;
  IF to_regclass('public.events') IS NULL OR to_regclass('public.orders') IS NULL THEN
    RAISE EXCEPTION 'Events and orders tables are required before migration 110';
  END IF;
END;
$$;

ALTER TABLE public.events
  ADD COLUMN IF NOT EXISTS max_reservations_per_user INTEGER NOT NULL DEFAULT 1;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.events'::regclass
      AND conname = 'events_max_reservations_per_user_check'
  ) THEN
    ALTER TABLE public.events
      ADD CONSTRAINT events_max_reservations_per_user_check
      CHECK (max_reservations_per_user >= 1);
  END IF;
END;
$$;

COMMENT ON COLUMN public.events.max_reservations_per_user IS
  'Maximum active free-ticket reservations one authenticated account may make for this event.';

-- Keep a database-level guard for any zero-total order creation path. The
-- attendee/event lock serializes separate requests, and cancelled/refunded
-- reservations no longer consume the configured limit.
CREATE OR REPLACE FUNCTION public.qpassa_enforce_one_free_reservation_per_event()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  reservation_limit INTEGER;
  active_reservation_count BIGINT;
BEGIN
  IF NEW.customer_id IS NULL OR NEW.event_id IS NULL
    OR NEW.total IS DISTINCT FROM 0
    OR COALESCE(NEW.status, '') NOT IN ('pending', 'confirmed') THEN
    RETURN NEW;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    NEW.customer_id::TEXT || ':' || NEW.event_id::TEXT, 0
  ));

  SELECT COALESCE(e.max_reservations_per_user, 1)
    INTO reservation_limit
  FROM public.events e
  WHERE e.id = NEW.event_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'This event is no longer available'; END IF;

  SELECT COUNT(*) INTO active_reservation_count
  FROM public.orders existing_order
  WHERE existing_order.customer_id = NEW.customer_id
    AND existing_order.event_id = NEW.event_id
    AND existing_order.total = 0
    AND existing_order.status IN ('pending', 'confirmed')
    AND existing_order.id IS DISTINCT FROM NEW.id;

  IF active_reservation_count >= reservation_limit THEN
    RAISE EXCEPTION 'Maximum reservations per account reached for this event';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.qpassa_enforce_one_free_reservation_per_event()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS qpassa_one_free_reservation_per_event ON public.orders;
CREATE TRIGGER qpassa_one_free_reservation_per_event
BEFORE INSERT OR UPDATE OF status, total, payment_provider ON public.orders
FOR EACH ROW
EXECUTE FUNCTION public.qpassa_enforce_one_free_reservation_per_event();

-- Preserve the existing idempotency contract, but check the configured event
-- cap inside the same locked transaction before issuing another ticket.
CREATE OR REPLACE FUNCTION public.create_free_ticket_order(
  p_event_id UUID,
  p_ticket_tier_id UUID,
  p_quantity INTEGER,
  p_holder_name TEXT,
  p_holder_email TEXT,
  p_reservation_key UUID,
  p_holder_phone TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  attendee_id UUID := auth.uid();
  attendee_email TEXT;
  attendee_name TEXT;
  attendee_phone TEXT;
  organizer_id UUID;
  event_capacity INTEGER;
  reservation_limit INTEGER;
  attendee_reservation_count BIGINT;
  tier_row public.ticket_tiers%ROWTYPE;
  settings_row public.platform_settings%ROWTYPE;
  created_order_id UUID;
  existing_customer_id UUID;
  existing_event_id UUID;
  existing_status TEXT;
  event_ticket_count BIGINT;
  reservation_reference TEXT;
BEGIN
  IF attendee_id IS NULL THEN RAISE EXCEPTION 'Sign in to reserve a free ticket'; END IF;
  IF p_quantity IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'Only one ticket per reservation is available'; END IF;
  IF p_reservation_key IS NULL THEN RAISE EXCEPTION 'A reservation request key is required'; END IF;

  SELECT lower(u.email), NULLIF(BTRIM(p.full_name), ''), NULLIF(BTRIM(p.phone), '')
    INTO attendee_email, attendee_name, attendee_phone
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = attendee_id AND u.email_confirmed_at IS NOT NULL;
  IF attendee_email IS NULL THEN RAISE EXCEPTION 'Confirm your account email before reserving a ticket'; END IF;
  attendee_name := COALESCE(attendee_name, NULLIF(BTRIM(p_holder_name), ''), 'QPassa attendee');
  attendee_phone := COALESCE(attendee_phone, NULLIF(BTRIM(p_holder_phone), ''));

  reservation_reference := 'free-reservation:' || p_reservation_key::TEXT;
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'reservation:' || attendee_id::TEXT || ':' || p_reservation_key::TEXT, 0
  ));
  SELECT o.id, o.customer_id, o.event_id, o.status
    INTO created_order_id, existing_customer_id, existing_event_id, existing_status
  FROM public.orders o
  WHERE o.payment_provider = 'free'
    AND o.payment_reference = reservation_reference;
  IF FOUND THEN
    IF existing_customer_id IS DISTINCT FROM attendee_id OR existing_event_id IS DISTINCT FROM p_event_id THEN
      RAISE EXCEPTION 'This reservation request key has already been used';
    END IF;
    IF existing_status = 'confirmed' THEN RETURN created_order_id; END IF;
    RAISE EXCEPTION 'This reservation request has already been processed';
  END IF;

  -- Serialize cap checks for this account and event, including requests using
  -- different idempotency keys at the same time.
  PERFORM pg_advisory_xact_lock(hashtextextended(
    attendee_id::TEXT || ':' || p_event_id::TEXT, 0
  ));

  SELECT e.organizer_id, e.capacity, e.max_reservations_per_user
    INTO organizer_id, event_capacity, reservation_limit
  FROM public.events e
  WHERE e.id = p_event_id
    AND e.status = 'published'
    AND e.deleted_at IS NULL
    AND (COALESCE(e.end_date, e.date) + COALESCE(e.end_time, e.time, TIME '23:59:59')) >= NOW()
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'This event is no longer available'; END IF;
  IF event_capacity IS NULL OR event_capacity < 1 THEN
    RAISE EXCEPTION 'This event does not have a valid ticket capacity';
  END IF;

  SELECT COUNT(*) INTO attendee_reservation_count
  FROM public.orders o
  WHERE o.customer_id = attendee_id
    AND o.event_id = p_event_id
    AND o.total = 0
    AND o.status IN ('pending', 'confirmed');
  IF attendee_reservation_count >= GREATEST(1, COALESCE(reservation_limit, 1)) THEN
    RAISE EXCEPTION 'Maximum reservations per account reached for this event';
  END IF;

  SELECT * INTO settings_row FROM public.platform_settings WHERE id = TRUE;
  IF NOT FOUND OR NOT settings_row.ticket_sales_enabled THEN
    RAISE EXCEPTION '%', COALESCE(NULLIF(settings_row.checkout_notice, ''), 'Ticket reservations are currently paused');
  END IF;

  SELECT * INTO tier_row
  FROM public.ticket_tiers t
  WHERE t.id = p_ticket_tier_id AND t.event_id = p_event_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'This ticket type is no longer available'; END IF;
  IF tier_row.price <> 0 OR COALESCE(tier_row.group_size, 1) <> 1 THEN
    RAISE EXCEPTION 'Only free, single-attendee ticket categories are available';
  END IF;
  IF tier_row.expires_at IS NOT NULL AND tier_row.expires_at < CURRENT_DATE THEN
    RAISE EXCEPTION 'This ticket type is no longer available';
  END IF;
  IF tier_row.sold >= tier_row.quantity THEN RAISE EXCEPTION 'This ticket type is sold out'; END IF;

  SELECT COUNT(*) INTO event_ticket_count FROM public.tickets t
  WHERE t.event_id = p_event_id AND t.status IN ('valid', 'used');
  IF event_ticket_count >= event_capacity THEN
    RAISE EXCEPTION 'This event has reached its ticket capacity';
  END IF;

  INSERT INTO public.orders (
    customer_id, event_id, organizer_id, status, subtotal, service_fee, total,
    payment_method, payment_provider, payment_reference, holder_name, holder_email, holder_phone
  ) VALUES (
    attendee_id, p_event_id, organizer_id, 'pending', 0, 0, 0,
    NULL, NULL, NULL, attendee_name, attendee_email, attendee_phone
  ) RETURNING id INTO created_order_id;

  INSERT INTO public.order_items (order_id, ticket_tier_id, quantity, unit_price, total_price, holder_details)
  VALUES (created_order_id, tier_row.id, 1, 0, 0, '[]'::jsonb);

  UPDATE public.orders
  SET status = 'confirmed', payment_provider = 'free',
      payment_reference = reservation_reference, payment_method = NULL
  WHERE id = created_order_id;

  INSERT INTO public.tickets (order_id, ticket_tier_id, event_id, holder_name, holder_email, holder_phone, status)
  VALUES (created_order_id, tier_row.id, p_event_id, attendee_name, attendee_email, attendee_phone, 'valid');

  PERFORM set_config('qpassa.free_reservation_write', 'on', TRUE);
  UPDATE public.ticket_tiers SET sold = tier_row.sold + 1 WHERE id = tier_row.id;
  RETURN created_order_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, UUID, TEXT)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, UUID, TEXT)
  TO authenticated;
COMMENT ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, UUID, TEXT) IS
  'Issues one free ticket per reservation request, up to the event-specific account limit. A unique request key makes retries idempotent.';

-- Keep the legacy RPC signature callable by existing clients. It delegates to
-- the idempotent implementation, so it remains subject to the same event cap.
REVOKE ALL ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, TEXT)
  TO authenticated;
COMMENT ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, TEXT) IS
  'Legacy free-ticket reservation signature; delegates to the idempotent event-limited reservation workflow.';
