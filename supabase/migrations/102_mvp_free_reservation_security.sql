-- QPassa MVP security boundary: attendee reservations, approved organizer
-- ownership, and platform-admin operations only. This is forward-only; do not
-- rewrite migrations that may already exist in a deployed database.

ALTER TABLE public.organizers
  ALTER COLUMN account_status SET DEFAULT 'pending';

CREATE OR REPLACE FUNCTION public.qpassa_protect_profile_role()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_platform_admin() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.role := 'customer';
    ELSIF NEW.role IS DISTINCT FROM OLD.role THEN
      RAISE EXCEPTION 'Only a platform administrator can change account roles';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS qpassa_profiles_role_guard ON public.profiles;
CREATE TRIGGER qpassa_profiles_role_guard
BEFORE INSERT OR UPDATE OF role ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.qpassa_protect_profile_role();

CREATE OR REPLACE FUNCTION public.qpassa_is_approved_organizer_owner(target_organizer_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.organizers o
    WHERE o.id = target_organizer_id
      AND o.user_id = auth.uid()
      AND o.account_status = 'approved'
  );
$$;

REVOKE ALL ON FUNCTION public.qpassa_is_approved_organizer_owner(UUID) FROM PUBLIC, anon;
-- The helper returns FALSE when auth.uid() is NULL, so it is safe for anon
-- event and ticket-tier policies to evaluate.
GRANT EXECUTE ON FUNCTION public.qpassa_is_approved_organizer_owner(UUID) TO anon, authenticated;
-- This SECURITY DEFINER predicate returns FALSE for anonymous visitors and
-- public RLS policies need permission to evaluate it.
GRANT EXECUTE ON FUNCTION public.is_platform_admin() TO anon, authenticated;

-- Clear legacy permissive policies before replacing them with an explicit set.
DO $$
DECLARE p RECORD;
BEGIN
  FOR p IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = ANY (ARRAY['profiles','organizers','events','ticket_tiers','orders','order_items','tickets','customers','notifications'])
  LOOP
    EXECUTE format('DROP POLICY %I ON %I.%I', p.policyname, p.schemaname, p.tablename);
  END LOOP;
END;
$$;

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organizers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ticket_tiers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

CREATE POLICY profiles_self_or_admin_select ON public.profiles
  FOR SELECT TO authenticated
  USING (id = auth.uid() OR public.is_platform_admin());
CREATE POLICY profiles_self_or_admin_insert ON public.profiles
  FOR INSERT TO authenticated
  WITH CHECK (id = auth.uid() OR public.is_platform_admin());
CREATE POLICY profiles_self_or_admin_update ON public.profiles
  FOR UPDATE TO authenticated
  USING (id = auth.uid() OR public.is_platform_admin())
  WITH CHECK (id = auth.uid() OR public.is_platform_admin());
CREATE POLICY profiles_self_or_admin_delete ON public.profiles
  FOR DELETE TO authenticated
  USING (id = auth.uid() OR public.is_platform_admin());
CREATE POLICY profiles_attendee_info_for_event_owner ON public.profiles
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.orders o
    WHERE o.customer_id = profiles.id
      AND public.qpassa_is_approved_organizer_owner(o.organizer_id)
  ));

CREATE POLICY organizers_approved_public_read ON public.organizers
  FOR SELECT TO anon, authenticated
  USING (account_status = 'approved' OR user_id = auth.uid() OR public.is_platform_admin());
CREATE POLICY organizers_admin_insert ON public.organizers
  FOR INSERT TO authenticated
  WITH CHECK (public.is_platform_admin());
CREATE POLICY organizers_owner_update ON public.organizers
  FOR UPDATE TO authenticated
  USING (public.qpassa_is_approved_organizer_owner(id) OR public.is_platform_admin())
  WITH CHECK ((public.qpassa_is_approved_organizer_owner(id) AND account_status = 'approved') OR public.is_platform_admin());
CREATE POLICY organizers_admin_delete ON public.organizers
  FOR DELETE TO authenticated
  USING (public.is_platform_admin());

ALTER TABLE public.events ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;
CREATE POLICY events_public_or_owner_read ON public.events
  FOR SELECT TO anon, authenticated
  USING (
    (status = 'published' AND deleted_at IS NULL)
    OR public.qpassa_is_approved_organizer_owner(organizer_id)
    OR public.is_platform_admin()
  );
CREATE POLICY events_approved_owner_insert ON public.events
  FOR INSERT TO authenticated
  WITH CHECK (public.qpassa_is_approved_organizer_owner(organizer_id) OR public.is_platform_admin());
CREATE POLICY events_approved_owner_update ON public.events
  FOR UPDATE TO authenticated
  USING (public.qpassa_is_approved_organizer_owner(organizer_id) OR public.is_platform_admin())
  WITH CHECK (public.qpassa_is_approved_organizer_owner(organizer_id) OR public.is_platform_admin());
CREATE POLICY events_admin_delete ON public.events
  FOR DELETE TO authenticated
  USING (public.is_platform_admin());

CREATE POLICY ticket_tiers_public_or_owner_read ON public.ticket_tiers
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.events e WHERE e.id = ticket_tiers.event_id
        AND e.status = 'published' AND e.deleted_at IS NULL
    )
    OR EXISTS (
      SELECT 1 FROM public.events e WHERE e.id = ticket_tiers.event_id
        AND (public.qpassa_is_approved_organizer_owner(e.organizer_id) OR public.is_platform_admin())
    )
  );
CREATE POLICY ticket_tiers_approved_owner_insert ON public.ticket_tiers
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.events e WHERE e.id = ticket_tiers.event_id
      AND (public.qpassa_is_approved_organizer_owner(e.organizer_id) OR public.is_platform_admin()))
  );
CREATE POLICY ticket_tiers_approved_owner_update ON public.ticket_tiers
  FOR UPDATE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.events e WHERE e.id = ticket_tiers.event_id
      AND (public.qpassa_is_approved_organizer_owner(e.organizer_id) OR public.is_platform_admin()))
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.events e WHERE e.id = ticket_tiers.event_id
      AND (public.qpassa_is_approved_organizer_owner(e.organizer_id) OR public.is_platform_admin()))
  );

CREATE POLICY orders_customer_or_owner_read ON public.orders
  FOR SELECT TO authenticated
  USING (
    customer_id = auth.uid()
    OR public.is_platform_admin()
    OR public.qpassa_is_approved_organizer_owner(organizer_id)
  );
CREATE POLICY order_items_customer_or_owner_read ON public.order_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.orders o WHERE o.id = order_items.order_id AND o.customer_id = auth.uid())
    OR public.is_platform_admin()
    OR EXISTS (SELECT 1 FROM public.orders o WHERE o.id = order_items.order_id
      AND public.qpassa_is_approved_organizer_owner(o.organizer_id))
  );
CREATE POLICY tickets_customer_or_owner_read ON public.tickets
  FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.orders o WHERE o.id = tickets.order_id AND o.customer_id = auth.uid())
    OR public.is_platform_admin()
    OR EXISTS (SELECT 1 FROM public.events e WHERE e.id = tickets.event_id
      AND public.qpassa_is_approved_organizer_owner(e.organizer_id))
  );
CREATE POLICY customers_approved_owner_read ON public.customers
  FOR SELECT TO authenticated
  USING (public.is_platform_admin() OR public.qpassa_is_approved_organizer_owner(organizer_id));

CREATE POLICY notifications_own_or_owner_read ON public.notifications
  FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR (organizer_id IS NOT NULL AND public.qpassa_is_approved_organizer_owner(organizer_id)) OR public.is_platform_admin());
CREATE POLICY notifications_own_or_owner_update ON public.notifications
  FOR UPDATE TO authenticated
  USING (user_id = auth.uid() OR (organizer_id IS NOT NULL AND public.qpassa_is_approved_organizer_owner(organizer_id)) OR public.is_platform_admin())
  WITH CHECK (user_id = auth.uid() OR (organizer_id IS NOT NULL AND public.qpassa_is_approved_organizer_owner(organizer_id)) OR public.is_platform_admin());
REVOKE UPDATE ON public.notifications FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.notifications TO authenticated;
GRANT UPDATE (read_at) ON public.notifications TO authenticated;

-- RLS and SQL privileges both block direct order/ticket writes. Only the
-- SECURITY DEFINER reservation/check-in/admin functions may change these rows.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.orders FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.order_items FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.tickets FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.orders, public.order_items, public.tickets TO authenticated;
REVOKE INSERT, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.events FROM PUBLIC, anon, authenticated;
REVOKE INSERT, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.organizers FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.events TO authenticated;
GRANT SELECT ON public.events TO anon;
GRANT SELECT, UPDATE ON public.organizers TO authenticated;
GRANT SELECT ON public.organizers TO anon;
REVOKE ALL ON public.ticket_tiers FROM PUBLIC, anon, authenticated;
REVOKE DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.ticket_tiers FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.ticket_tiers TO anon, authenticated;
GRANT INSERT (event_id, name, price, description, quantity, ticket_type, extra_info, expires_at, group_size, consumable_amount)
  ON public.ticket_tiers TO authenticated;
GRANT UPDATE (event_id, name, price, description, quantity, ticket_type, extra_info, expires_at, group_size, consumable_amount)
  ON public.ticket_tiers TO authenticated;

CREATE OR REPLACE FUNCTION public.qpassa_enforce_free_ticket_tiers()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  event_capacity INTEGER;
  other_inventory BIGINT;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.event_id IS DISTINCT FROM OLD.event_id THEN
    RAISE EXCEPTION 'Ticket categories cannot be moved between events';
  END IF;
  IF NEW.price IS DISTINCT FROM 0 OR COALESCE(NEW.group_size, 1) <> 1 THEN
    RAISE EXCEPTION 'The MVP supports only zero-price, single-attendee ticket categories';
  END IF;
  IF NEW.quantity IS NULL OR NEW.quantity < 0 OR NEW.quantity < COALESCE(NEW.sold, 0) THEN
    RAISE EXCEPTION 'Ticket inventory cannot be less than the number already issued';
  END IF;
  IF TG_OP = 'INSERT' AND COALESCE(NEW.sold, 0) <> 0 THEN
    RAISE EXCEPTION 'New ticket categories must start with zero issued tickets';
  END IF;
  IF TG_OP = 'UPDATE'
    AND NEW.sold IS DISTINCT FROM OLD.sold
    AND COALESCE(current_setting('qpassa.free_reservation_write', TRUE), '') <> 'on' THEN
    RAISE EXCEPTION 'Ticket issuance is only available through the reservation workflow';
  END IF;

  SELECT e.capacity INTO event_capacity
  FROM public.events e WHERE e.id = NEW.event_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Event not found'; END IF;
  IF event_capacity IS NULL OR event_capacity < 1 THEN
    RAISE EXCEPTION 'Event capacity must be a positive number';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    SELECT COALESCE(SUM(t.quantity), 0) INTO other_inventory
    FROM public.ticket_tiers t WHERE t.event_id = NEW.event_id AND t.id <> NEW.id;
  ELSE
    SELECT COALESCE(SUM(t.quantity), 0) INTO other_inventory
    FROM public.ticket_tiers t WHERE t.event_id = NEW.event_id;
  END IF;
  IF other_inventory + NEW.quantity > event_capacity THEN
    RAISE EXCEPTION 'Combined ticket inventory cannot exceed event capacity';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS qpassa_ticket_tier_mvp_guard ON public.ticket_tiers;
CREATE TRIGGER qpassa_ticket_tier_mvp_guard
BEFORE INSERT OR UPDATE ON public.ticket_tiers
FOR EACH ROW EXECUTE FUNCTION public.qpassa_enforce_free_ticket_tiers();

CREATE OR REPLACE FUNCTION public.qpassa_enforce_event_capacity()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  configured_inventory BIGINT;
  issued_tickets BIGINT;
BEGIN
  SELECT COALESCE(SUM(t.quantity), 0) INTO configured_inventory
  FROM public.ticket_tiers t WHERE t.event_id = NEW.id;
  SELECT COUNT(*) INTO issued_tickets FROM public.tickets t
  WHERE t.event_id = NEW.id AND t.status IN ('valid', 'used');

  IF COALESCE(NEW.capacity, 0) < 1 THEN
    RAISE EXCEPTION 'Event capacity must be a positive number';
  END IF;
  IF configured_inventory > NEW.capacity OR issued_tickets > NEW.capacity THEN
    RAISE EXCEPTION 'Event capacity cannot be lower than its configured or issued ticket inventory';
  END IF;
  IF NEW.status = 'published' AND EXISTS (
    SELECT 1 FROM public.ticket_tiers t
    WHERE t.event_id = NEW.id AND (t.price <> 0 OR COALESCE(t.group_size, 1) <> 1)
  ) THEN
    RAISE EXCEPTION 'Published MVP events can only contain free, single-attendee ticket categories';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS qpassa_event_mvp_capacity_guard ON public.events;
CREATE TRIGGER qpassa_event_mvp_capacity_guard
BEFORE INSERT OR UPDATE OF capacity, status ON public.events
FOR EACH ROW EXECUTE FUNCTION public.qpassa_enforce_event_capacity();

CREATE OR REPLACE FUNCTION public.create_free_ticket_order(
  p_event_id UUID,
  p_ticket_tier_id UUID,
  p_quantity INTEGER,
  p_holder_name TEXT,
  p_holder_email TEXT,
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
  tier_row public.ticket_tiers%ROWTYPE;
  settings_row public.platform_settings%ROWTYPE;
  created_order_id UUID;
  event_ticket_count BIGINT;
  tier_ticket_count BIGINT;
BEGIN
  IF attendee_id IS NULL THEN RAISE EXCEPTION 'Sign in to reserve a free ticket'; END IF;
  IF p_quantity IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'Only one ticket per attendee is available'; END IF;

  SELECT lower(u.email), NULLIF(BTRIM(p.full_name), ''), NULLIF(BTRIM(p.phone), '')
    INTO attendee_email, attendee_name, attendee_phone
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = attendee_id AND u.email_confirmed_at IS NOT NULL;
  IF attendee_email IS NULL THEN RAISE EXCEPTION 'Confirm your account email before reserving a ticket'; END IF;
  attendee_name := COALESCE(attendee_name, NULLIF(BTRIM(p_holder_name), ''), 'QPassa attendee');
  attendee_phone := COALESCE(attendee_phone, NULLIF(BTRIM(p_holder_phone), ''));

  PERFORM pg_advisory_xact_lock(hashtextextended(attendee_id::TEXT || ':' || p_event_id::TEXT, 0));
  SELECT o.id INTO created_order_id
  FROM public.orders o
  WHERE o.customer_id = attendee_id AND o.event_id = p_event_id
  ORDER BY o.created_at DESC
  LIMIT 1;
  IF created_order_id IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM public.orders o WHERE o.id = created_order_id AND o.status = 'confirmed') THEN
      RETURN created_order_id;
    END IF;
    RAISE EXCEPTION 'You have already reserved a ticket for this event';
  END IF;

  SELECT e.organizer_id, e.capacity INTO organizer_id, event_capacity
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

  SELECT COUNT(*) INTO tier_ticket_count FROM public.tickets t
  WHERE t.ticket_tier_id = tier_row.id AND t.status IN ('valid', 'used');
  IF tier_ticket_count >= tier_row.quantity THEN RAISE EXCEPTION 'There are no free tickets remaining'; END IF;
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
      payment_reference = 'free-' || created_order_id::TEXT, payment_method = NULL
  WHERE id = created_order_id;

  INSERT INTO public.tickets (order_id, ticket_tier_id, event_id, holder_name, holder_email, holder_phone, status)
  VALUES (created_order_id, tier_row.id, p_event_id, attendee_name, attendee_email, attendee_phone, 'valid');

  PERFORM set_config('qpassa.free_reservation_write', 'on', TRUE);
  UPDATE public.ticket_tiers SET sold = tier_row.sold + 1 WHERE id = tier_row.id;
  RETURN created_order_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.cancel_my_free_ticket_order(p_order_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  order_row public.orders%ROWTYPE;
  ticket_count INTEGER;
  tier_row RECORD;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in to cancel a reservation'; END IF;
  SELECT * INTO order_row FROM public.orders o
  WHERE o.id = p_order_id AND o.customer_id = auth.uid()
  FOR UPDATE;
  IF NOT FOUND OR order_row.status <> 'confirmed' OR COALESCE(order_row.total, 0) <> 0 THEN
    RAISE EXCEPTION 'This free reservation cannot be cancelled';
  END IF;

  PERFORM 1 FROM public.events e
  WHERE e.id = order_row.event_id
    AND (e.date + COALESCE(e.time, TIME '00:00')) > NOW()
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Reservations can only be cancelled before the event starts'; END IF;

  SELECT COUNT(*)::INTEGER INTO ticket_count FROM public.tickets t
  WHERE t.order_id = p_order_id AND t.status = 'valid';
  IF ticket_count < 1 THEN RAISE EXCEPTION 'There are no active tickets to cancel'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.tickets t JOIN public.ticket_tiers tt ON tt.id = t.ticket_tier_id
    WHERE t.order_id = p_order_id AND (tt.price <> 0 OR COALESCE(tt.group_size, 1) <> 1)
  ) THEN RAISE EXCEPTION 'Only free single-attendee reservations can be cancelled here'; END IF;

  PERFORM set_config('qpassa.free_reservation_write', 'on', TRUE);
  FOR tier_row IN
    WITH cancelled_tickets AS (
      UPDATE public.tickets SET status = 'cancelled'
      WHERE order_id = p_order_id AND status = 'valid'
      RETURNING ticket_tier_id
    )
    SELECT ticket_tier_id, COUNT(*)::INTEGER AS cancelled_count
    FROM cancelled_tickets WHERE ticket_tier_id IS NOT NULL GROUP BY ticket_tier_id
  LOOP
    UPDATE public.ticket_tiers
    SET sold = GREATEST(0, sold - tier_row.cancelled_count)
    WHERE id = tier_row.ticket_tier_id;
  END LOOP;
  UPDATE public.orders SET status = 'cancelled' WHERE id = p_order_id;
END;
$$;
REVOKE ALL ON FUNCTION public.cancel_my_free_ticket_order(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_my_free_ticket_order(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.organizer_remove_event(p_event_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE organizer_id UUID;
BEGIN
  SELECT e.organizer_id INTO organizer_id FROM public.events e WHERE e.id = p_event_id FOR UPDATE;
  IF NOT FOUND OR NOT (public.qpassa_is_approved_organizer_owner(organizer_id) OR public.is_platform_admin()) THEN
    RAISE EXCEPTION 'You are not authorized to remove this event';
  END IF;
  PERFORM set_config('qpassa.event_archive_write', 'on', TRUE);
  UPDATE public.events SET deleted_at = NOW(), status = 'cancelled', updated_at = NOW()
  WHERE id = p_event_id AND deleted_at IS NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.organizer_remove_event(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.organizer_remove_event(UUID) TO authenticated;

CREATE TABLE IF NOT EXISTS public.ticket_email_delivery_limits (
  order_id UUID PRIMARY KEY REFERENCES public.orders(id) ON DELETE CASCADE,
  customer_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  last_attempt_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.ticket_email_delivery_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ticket_email_delivery_limits FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.claim_my_ticket_email(p_order_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.orders o
    WHERE o.id = p_order_id AND o.customer_id = auth.uid() AND o.status = 'confirmed'
  ) THEN
    RAISE EXCEPTION 'Confirmed ticket order not found';
  END IF;

  INSERT INTO public.ticket_email_delivery_limits(order_id, customer_id, last_attempt_at)
  VALUES (p_order_id, auth.uid(), NOW())
  ON CONFLICT (order_id) DO UPDATE
    SET last_attempt_at = NOW()
    WHERE public.ticket_email_delivery_limits.customer_id = auth.uid()
      AND public.ticket_email_delivery_limits.last_attempt_at < NOW() - INTERVAL '10 minutes';
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.claim_my_ticket_email(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_my_ticket_email(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_restore_event(p_event_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_platform_admin() THEN RAISE EXCEPTION 'Platform administrator access is required'; END IF;
  PERFORM set_config('qpassa.event_archive_write', 'on', TRUE);
  UPDATE public.events SET deleted_at = NULL, status = 'draft', updated_at = NOW() WHERE id = p_event_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Event not found'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_restore_event(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_restore_event(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.qpassa_guard_event_archive()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.deleted_at IS DISTINCT FROM OLD.deleted_at
    AND auth.uid() IS NOT NULL
    AND NOT public.is_platform_admin()
    AND COALESCE(current_setting('qpassa.event_archive_write', TRUE), '') <> 'on' THEN
    RAISE EXCEPTION 'Use the authorized event archive workflow';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS qpassa_events_archive_guard ON public.events;
CREATE TRIGGER qpassa_events_archive_guard
BEFORE UPDATE OF deleted_at ON public.events
FOR EACH ROW EXECUTE FUNCTION public.qpassa_guard_event_archive();

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.customers FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.customers TO authenticated;

-- Disable every agent, manual sale, paid-payment, commission, refund, and
-- withdrawal RPC while preserving historical schema and rows.
DO $$
DECLARE fn RECORD;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = ANY (ARRAY[
        'get_public_event_ticket_agents','create_agent_invitation','accept_agent_invitation_token',
        'revoke_agent_invitation','update_agent_assignment','assign_agent_to_event',
        'create_agent_sale_idempotent','respond_to_agent_invitation','validate_agent_ticket',
        'quote_agent_manual_sale','record_agent_manual_sale','claim_my_agent_manual_tickets',
        'get_agent_cash_reconciliation','record_agent_cash_handover','apply_agent_commission_refund',
        'request_agent_withdrawal','request_organizer_withdrawal','review_ticket_refund',
        'admin_review_ticket_refund','complete_test_ticket_order','confirm_paid_ticket_order',
        'record_organizer_ticket_sale','create_ticket_order','create_pending_ticket_order'
      ])
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', fn.signature);
  END LOOP;
END;
$$;

-- Disable old team, agent, payment, refund and payout table APIs. Historical
-- records remain in place; platform workflows must use reviewed admin RPCs.
DO $$
DECLARE t TEXT;
DECLARE p RECORD;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'organizer_members','organizer_roles','subscriptions','transactions','agent_invitations','agent_assignments',
    'agent_sales','commissions','organizer_withdrawals','refund_requests','payment_attempts'
  ] LOOP
    IF to_regclass(format('public.%I', t)) IS NOT NULL THEN
      FOR p IN SELECT policyname FROM pg_policies WHERE schemaname = 'public' AND tablename = t LOOP
        EXECUTE format('DROP POLICY %I ON public.%I', p.policyname, t);
      END LOOP;
      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
      EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
      IF t NOT IN ('payment_attempts') THEN
        EXECUTE format('GRANT SELECT ON public.%I TO authenticated', t);
      END IF;
    END IF;
  END LOOP;
END;
$$;

-- The legacy settings CHECK requires at least one paid provider to be enabled.
-- Free-only MVP mode must permit both providers to be off.
ALTER TABLE public.platform_settings
  DROP CONSTRAINT IF EXISTS platform_settings_check;

UPDATE public.platform_settings
SET card_payments_enabled = FALSE,
    mobile_money_enabled = FALSE,
    refund_requests_enabled = FALSE,
    max_tickets_per_order = 1
WHERE id = TRUE;

COMMENT ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, TEXT) IS
  'MVP free-ticket reservation: one verified attendee, one event, one zero-price ticket, capacity-locked and idempotent.';
