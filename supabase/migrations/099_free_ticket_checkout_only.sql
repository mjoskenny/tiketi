-- Attendees may book in-stock, zero-price tickets without enabling paid checkout.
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
SET search_path = public, pg_temp
AS $$
DECLARE
  attendee_id UUID := auth.uid();
  organizer_id UUID;
  tier_row public.ticket_tiers%ROWTYPE;
  settings_row public.platform_settings%ROWTYPE;
  created_order_id UUID;
  issued_quantity INTEGER;
BEGIN
  IF attendee_id IS NULL THEN RAISE EXCEPTION 'Sign in to reserve free tickets'; END IF;
  IF p_quantity IS NULL OR p_quantity < 1 OR p_quantity > 6 THEN
    RAISE EXCEPTION 'Choose between 1 and 6 tickets';
  END IF;
  IF NULLIF(BTRIM(p_holder_name), '') IS NULL OR LENGTH(BTRIM(p_holder_name)) < 2 THEN
    RAISE EXCEPTION 'Enter the lead attendee name';
  END IF;
  IF NULLIF(BTRIM(p_holder_email), '') IS NULL OR BTRIM(p_holder_email) !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$' THEN
    RAISE EXCEPTION 'Enter a valid email address';
  END IF;

  SELECT * INTO settings_row FROM public.platform_settings WHERE id = TRUE;
  IF NOT FOUND OR NOT settings_row.ticket_sales_enabled THEN
    RAISE EXCEPTION '%', COALESCE(NULLIF(settings_row.checkout_notice, ''), 'Ticket reservations are currently paused');
  END IF;

  SELECT e.organizer_id INTO organizer_id
  FROM public.events e
  WHERE e.id = p_event_id
    AND e.status = 'published'
    AND (COALESCE(e.end_date, e.date) + COALESCE(e.end_time, e.time, TIME '23:59:59')) >= NOW();
  IF NOT FOUND THEN RAISE EXCEPTION 'This event is no longer available'; END IF;

  SELECT * INTO tier_row
  FROM public.ticket_tiers t
  WHERE t.id = p_ticket_tier_id AND t.event_id = p_event_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'This ticket type is no longer available'; END IF;
  IF tier_row.price <> 0 THEN RAISE EXCEPTION 'Paid tickets are not available yet'; END IF;
  IF tier_row.expires_at IS NOT NULL AND tier_row.expires_at < CURRENT_DATE THEN
    RAISE EXCEPTION 'This ticket type is no longer available';
  END IF;

  issued_quantity := p_quantity * GREATEST(1, COALESCE(tier_row.group_size, 1));
  IF tier_row.sold + issued_quantity > tier_row.quantity THEN
    RAISE EXCEPTION 'There are not enough free tickets remaining';
  END IF;

  INSERT INTO public.orders (
    customer_id, event_id, organizer_id, status, subtotal, service_fee, total,
    payment_method, payment_provider, payment_reference, holder_name, holder_email, holder_phone
  ) VALUES (
    attendee_id, p_event_id, organizer_id, 'pending', 0, 0, 0,
    NULL, NULL, NULL, BTRIM(p_holder_name), LOWER(BTRIM(p_holder_email)), NULLIF(BTRIM(p_holder_phone), '')
  ) RETURNING id INTO created_order_id;

  INSERT INTO public.order_items (order_id, ticket_tier_id, quantity, unit_price, total_price, holder_details)
  VALUES (created_order_id, tier_row.id, issued_quantity, 0, 0, '[]'::jsonb);

  UPDATE public.orders
  SET status = 'confirmed', payment_provider = 'free',
      payment_reference = 'free-' || created_order_id::TEXT, payment_method = NULL
  WHERE id = created_order_id;

  INSERT INTO public.tickets (order_id, ticket_tier_id, event_id, holder_name, holder_email, holder_phone, status)
  SELECT created_order_id, tier_row.id, p_event_id, BTRIM(p_holder_name), LOWER(BTRIM(p_holder_email)), NULLIF(BTRIM(p_holder_phone), ''), 'valid'
  FROM generate_series(1, issued_quantity);

  UPDATE public.ticket_tiers SET sold = sold + issued_quantity WHERE id = tier_row.id;
  RETURN created_order_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, TEXT) TO authenticated;
