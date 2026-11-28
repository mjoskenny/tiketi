-- QPassa MVP: close legacy direct-attendee and organiser-paid issuance paths.
-- Historical orders, payment records and iHela integration code remain unchanged.
-- The 093/094 agent sale RPC is the only supported paid-ticket issuance path.

-- Discovery contract for public, privacy-safe agent selection.
CREATE OR REPLACE FUNCTION public.get_public_event_ticket_agents(
  p_event_id UUID,
  p_ticket_tier_id UUID,
  p_quantity INTEGER DEFAULT 1
)
RETURNS TABLE (
  assignment_id UUID,
  agent_name TEXT,
  agent_username TEXT,
  agent_avatar_url TEXT,
  organizer_name TEXT,
  organizer_phone TEXT,
  organizer_website TEXT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT a.id,
    COALESCE(NULLIF(BTRIM(pp.full_name), ''), NULLIF(BTRIM(pp.username), '')),
    NULLIF(BTRIM(pp.username), ''),
    COALESCE(pp.profile_image, pp.avatar_url),
    o.name,
    NULLIF(BTRIM(o.phone), ''),
    NULLIF(BTRIM(o.website), '')
  FROM public.agent_assignments a
  JOIN public.events e ON e.id = a.event_id AND e.organizer_id = a.organizer_id
  JOIN public.organizers o ON o.id = a.organizer_id
  JOIN public.public_profiles pp ON pp.id = a.user_id
  JOIN public.ticket_tiers t ON t.id = p_ticket_tier_id AND t.event_id = e.id
  JOIN public.platform_settings settings ON settings.id = TRUE
  WHERE p_event_id IS NOT NULL
    AND p_ticket_tier_id IS NOT NULL
    AND p_quantity BETWEEN 1 AND 10
    AND e.id = p_event_id
    AND e.status = 'published'
    AND public.is_approved_organizer(e.organizer_id)
    AND (COALESCE(e.end_date, e.date) + COALESCE(e.end_time, e.time, TIME '23:59:59')) >= NOW()
    AND settings.ticket_sales_enabled = TRUE
    AND t.price > 0
    AND (t.expires_at IS NULL OR t.expires_at >= CURRENT_DATE)
    AND t.sold + p_quantity * GREATEST(1, COALESCE(t.group_size, 1)) <= t.quantity
    AND a.status = 'active'
    AND a.can_sell = TRUE
    AND a.starts_at <= NOW()
    AND (a.ends_at IS NULL OR a.ends_at > NOW())
    AND (a.allow_all_ticket_types OR p_ticket_tier_id = ANY(a.ticket_tier_ids))
    AND (NULLIF(BTRIM(pp.full_name), '') IS NOT NULL OR NULLIF(BTRIM(pp.username), '') IS NOT NULL)
  ORDER BY COALESCE(NULLIF(BTRIM(pp.full_name), ''), pp.username), a.id;
$$;
REVOKE ALL ON FUNCTION public.get_public_event_ticket_agents(UUID, UUID, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_event_ticket_agents(UUID, UUID, INTEGER) TO anon, authenticated;

-- Legacy direct-order creation: retained as a closed compatibility stub.
CREATE OR REPLACE FUNCTION public.create_ticket_order(
  p_event_id UUID,
  p_organizer_id UUID,
  p_quantities JSONB,
  p_subtotal INTEGER,
  p_service_fee INTEGER,
  p_total INTEGER,
  p_payment_method TEXT,
  p_holder_name TEXT,
  p_holder_email TEXT,
  p_holder_phone TEXT
)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  RAISE EXCEPTION 'Direct attendee checkout is disabled; tickets must be issued by an authorized event agent';
END;
$$;
REVOKE ALL ON FUNCTION public.create_ticket_order(UUID, UUID, JSONB, INTEGER, INTEGER, INTEGER, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.create_pending_ticket_order(
  p_event_id UUID,
  p_organizer_id UUID,
  p_quantities JSONB,
  p_holder_name TEXT,
  p_holder_email TEXT,
  p_holder_phone TEXT
)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  RAISE EXCEPTION 'Direct attendee checkout is disabled; select an authorized event agent';
END;
$$;
REVOKE ALL ON FUNCTION public.create_pending_ticket_order(UUID, UUID, JSONB, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.create_pending_ticket_order(
  p_event_id UUID,
  p_organizer_id UUID,
  p_quantities JSONB,
  p_holder_name TEXT,
  p_holder_email TEXT,
  p_holder_phone TEXT,
  p_holder_details JSONB DEFAULT '{}'::jsonb
)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  RAISE EXCEPTION 'Direct attendee checkout is disabled; select an authorized event agent';
END;
$$;
REVOKE ALL ON FUNCTION public.create_pending_ticket_order(UUID, UUID, JSONB, TEXT, TEXT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;

-- Legacy free/paid test completion: no new order may be paid or issued here.
CREATE OR REPLACE FUNCTION public.complete_test_ticket_order(p_order_id UUID, p_payment_method TEXT DEFAULT 'card')
RETURNS TABLE (ticket_id UUID, qr_code TEXT, holder_name TEXT, holder_email TEXT, event_id UUID, ticket_tier_id UUID, created_at TIMESTAMPTZ)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  RAISE EXCEPTION 'Direct test checkout is disabled; only record_agent_manual_sale may issue tickets';
END;
$$;
REVOKE ALL ON FUNCTION public.complete_test_ticket_order(UUID, TEXT) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.confirm_paid_ticket_order(
  p_order_id UUID,
  p_payment_reference TEXT,
  p_provider TEXT
)
RETURNS TABLE (ticket_id UUID, qr_code TEXT, holder_name TEXT, holder_email TEXT, event_id UUID)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE order_row public.orders%ROWTYPE;
BEGIN
  SELECT * INTO order_row FROM public.orders WHERE id = p_order_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found'; END IF;
  IF order_row.status = 'confirmed' AND order_row.agent_assignment_id IS NOT NULL THEN
    RETURN QUERY SELECT t.id, t.qr_code, t.holder_name, t.holder_email, t.event_id
      FROM public.tickets t WHERE t.order_id = p_order_id;
    RETURN;
  END IF;
  RAISE EXCEPTION 'Direct payment confirmation is disabled; use the authorized agent sale workflow';
END;
$$;
REVOKE ALL ON FUNCTION public.confirm_paid_ticket_order(UUID, TEXT, TEXT) FROM PUBLIC, anon, authenticated;

-- Organisers manage events and reporting, but cannot issue paid tickets directly.
CREATE OR REPLACE FUNCTION public.record_organizer_ticket_sale(
  p_event_id UUID,
  p_ticket_tier_id UUID,
  p_quantity INTEGER,
  p_payment_method TEXT,
  p_holder_name TEXT,
  p_holder_email TEXT,
  p_amount INTEGER
)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  RAISE EXCEPTION 'Organiser direct ticket issuance is disabled; an authorized assigned agent must record the sale';
END;
$$;
REVOKE ALL ON FUNCTION public.record_organizer_ticket_sale(UUID, UUID, INTEGER, TEXT, TEXT, TEXT, INTEGER) FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION public.get_public_event_ticket_agents(UUID, UUID, INTEGER) IS
  'Public privacy-safe discovery of currently active can-sell agents for a priced event tier.';
