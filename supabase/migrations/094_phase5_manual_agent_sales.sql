-- Compatibility bootstrap for databases that skipped migration 029.
-- This augments the existing order/payment structures; it does not replace them.
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS payment_provider TEXT,
  ADD COLUMN IF NOT EXISTS payment_reference TEXT,
  ADD COLUMN IF NOT EXISTS payment_checkout_url TEXT,
  ADD COLUMN IF NOT EXISTS payment_expires_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS public.payment_attempts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  provider TEXT NOT NULL,
  provider_reference TEXT,
  method TEXT NOT NULL CHECK (method IN ('card', 'mobile_money', 'cash')),
  amount INTEGER NOT NULL CHECK (amount >= 0),
  currency TEXT NOT NULL DEFAULT 'BIF',
  status TEXT NOT NULL DEFAULT 'created' CHECK (status IN ('created', 'pending', 'succeeded', 'failed', 'cancelled', 'expired')),
  checkout_url TEXT,
  raw_response JSONB,
  manual_collected_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  manual_collected_at TIMESTAMPTZ,
  manual_audit_metadata JSONB NOT NULL DEFAULT '{}'::JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (provider, provider_reference)
);

ALTER TABLE public.payment_attempts
  DROP CONSTRAINT IF EXISTS payment_attempts_method_check,
  ADD CONSTRAINT payment_attempts_method_check
    CHECK (method IN ('card', 'mobile_money', 'cash'));
ALTER TABLE public.payment_attempts
  ADD COLUMN IF NOT EXISTS manual_collected_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS manual_collected_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS manual_audit_metadata JSONB NOT NULL DEFAULT '{}'::JSONB;

CREATE INDEX IF NOT EXISTS payment_attempts_order_id_idx
  ON public.payment_attempts(order_id);
CREATE INDEX IF NOT EXISTS orders_payment_reference_idx
  ON public.orders(payment_provider, payment_reference)
  WHERE payment_reference IS NOT NULL;

ALTER TABLE public.payment_attempts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "payment_attempts_customer_read" ON public.payment_attempts;
CREATE POLICY "payment_attempts_customer_read" ON public.payment_attempts
FOR SELECT TO authenticated
USING (EXISTS (
  SELECT 1 FROM public.orders o
  WHERE o.id = payment_attempts.order_id AND o.customer_id = auth.uid()
));

DROP POLICY IF EXISTS "payment_attempts_organizer_read" ON public.payment_attempts;
CREATE POLICY "payment_attempts_organizer_read" ON public.payment_attempts
FOR SELECT TO authenticated
USING (EXISTS (
  SELECT 1 FROM public.orders o
  WHERE o.id = payment_attempts.order_id
    AND EXISTS (
      SELECT 1 FROM public.organizers org
      WHERE org.id = o.organizer_id AND org.user_id = auth.uid()
    )
));

CREATE OR REPLACE FUNCTION public.set_payment_attempt_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS set_payment_attempt_updated_at_on_payment_attempt ON public.payment_attempts;
CREATE TRIGGER set_payment_attempt_updated_at_on_payment_attempt
BEFORE UPDATE ON public.payment_attempts
FOR EACH ROW EXECUTE FUNCTION public.set_payment_attempt_updated_at();

-- QPassa Phase 5: atomic manual payments for assigned-agent sales.
-- Depends on 093_phase4_agent_management_validation.sql. Do not apply remotely
-- until migrations 088-093 are verified and reviewed in order.
-- Uses orders, order_items, tickets, agent_sales, commissions, transactions, and
-- payment_attempts; no parallel order or payment ledger is introduced.

-- Clients must never edit completed/manual payment records. Trusted payment
-- provider code continues using its server-side service role.
REVOKE ALL ON TABLE public.payment_attempts FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.payment_attempts TO authenticated;

DROP POLICY IF EXISTS "payment_attempts_agent_manager_read" ON public.payment_attempts;
CREATE POLICY "payment_attempts_agent_manager_read" ON public.payment_attempts
FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.orders o
    WHERE o.id = payment_attempts.order_id
      AND public.can_manage_organizer_agents(o.organizer_id)
  )
);

CREATE TABLE IF NOT EXISTS public.agent_cash_handovers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  organizer_id UUID NOT NULL REFERENCES public.organizers(id) ON DELETE RESTRICT,
  event_id UUID NOT NULL REFERENCES public.events(id) ON DELETE RESTRICT,
  agent_user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  amount INTEGER NOT NULL CHECK (amount > 0),
  currency TEXT NOT NULL DEFAULT 'BIF' CHECK (currency = 'BIF'),
  client_request_id UUID NOT NULL,
  reference TEXT,
  note TEXT,
  recorded_by UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  received_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS agent_cash_handovers_scope_idx
  ON public.agent_cash_handovers (organizer_id, event_id, agent_user_id, received_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS agent_cash_handovers_request_unique
  ON public.agent_cash_handovers (organizer_id, client_request_id);
ALTER TABLE public.agent_cash_handovers ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.agent_cash_handovers FROM PUBLIC, anon, authenticated;

-- This RPC provides a trusted server-calculated preview only. The sale RPC
-- independently repeats all checks and calculations while holding inventory locks.
CREATE OR REPLACE FUNCTION public.quote_agent_manual_sale(
  p_assignment_id UUID,
  p_ticket_tier_id UUID,
  p_quantity INTEGER
)
RETURNS TABLE (subtotal INTEGER, service_fee INTEGER, total INTEGER, currency TEXT, ticket_count INTEGER)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  assignment_row public.agent_assignments%ROWTYPE;
  event_row public.events%ROWTYPE;
  tier_row public.ticket_tiers%ROWTYPE;
  settings_row public.platform_settings%ROWTYPE;
  unit_count INTEGER;
  calculated_subtotal INTEGER;
  calculated_fee INTEGER;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO assignment_row FROM public.agent_assignments a
  WHERE a.id = p_assignment_id AND a.user_id = auth.uid() AND a.status = 'active'
    AND a.can_sell = TRUE AND a.starts_at <= NOW()
    AND (a.ends_at IS NULL OR a.ends_at > NOW());
  IF NOT FOUND THEN RAISE EXCEPTION 'Active sales assignment required'; END IF;
  IF NOT public.is_approved_organizer(assignment_row.organizer_id) THEN RAISE EXCEPTION 'This organization is not currently approved'; END IF;
  SELECT * INTO event_row FROM public.events e
  WHERE e.id = assignment_row.event_id AND e.organizer_id = assignment_row.organizer_id;
  IF NOT FOUND OR event_row.status <> 'published'
    OR (COALESCE(event_row.end_date, event_row.date) + COALESCE(event_row.end_time, event_row.time, '23:59:59')::TIME) < NOW() THEN
    RAISE EXCEPTION 'This event is not available for sale';
  END IF;
  SELECT * INTO tier_row FROM public.ticket_tiers t
  WHERE t.id = p_ticket_tier_id AND t.event_id = assignment_row.event_id;
  IF NOT FOUND OR (NOT assignment_row.allow_all_ticket_types AND NOT (p_ticket_tier_id = ANY(assignment_row.ticket_tier_ids))) THEN
    RAISE EXCEPTION 'Ticket type is not assigned';
  END IF;
  IF p_quantity IS NULL OR p_quantity < 1 THEN RAISE EXCEPTION 'Choose a valid quantity'; END IF;
  SELECT * INTO settings_row FROM public.platform_settings WHERE id = TRUE;
  IF NOT FOUND OR NOT settings_row.ticket_sales_enabled THEN RAISE EXCEPTION 'Ticket sales are currently paused'; END IF;
  unit_count := GREATEST(1, COALESCE(tier_row.group_size, 1));
  calculated_subtotal := tier_row.price * p_quantity;
  calculated_fee := ROUND(calculated_subtotal * CASE
    WHEN tier_row.price <= 0 THEN settings_row.service_fee_free_percent
    WHEN unit_count > 1 OR tier_row.name ILIKE '%table%' THEN settings_row.service_fee_table_percent
    WHEN tier_row.ticket_type = 'consumable' THEN settings_row.service_fee_consumable_percent
    ELSE settings_row.service_fee_percent END / 100.0)::INTEGER;
  RETURN QUERY SELECT calculated_subtotal, calculated_fee,
    calculated_subtotal, 'BIF'::TEXT, p_quantity * unit_count;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_agent_manual_sale(
  p_assignment_id UUID,
  p_ticket_tier_id UUID,
  p_quantity INTEGER,
  p_holder_name TEXT,
  p_holder_email TEXT,
  p_holder_phone TEXT,
  p_payment_method TEXT,
  p_payment_received BOOLEAN,
  p_client_request_id UUID,
  p_payment_reference TEXT DEFAULT NULL
)
RETURNS TABLE (order_id UUID, amount INTEGER, currency TEXT, ticket_count INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  assignment_row public.agent_assignments%ROWTYPE;
  tier_row public.ticket_tiers%ROWTYPE;
  event_row public.events%ROWTYPE;
  settings_row public.platform_settings%ROWTYPE;
  existing_order_id UUID;
  existing_request_matches BOOLEAN;
  created_order_id UUID;
  buyer_user_id UUID;
  unit_count INTEGER;
  ticket_quantity INTEGER;
  sold_count INTEGER;
  sold_sales_count INTEGER;
  subtotal_value INTEGER;
  fee_value INTEGER;
  total_value INTEGER;
  mobile_reference TEXT := NULLIF(BTRIM(p_payment_reference), '');
  payment_attempt_id UUID;
  item_row RECORD;
  holder_index INTEGER;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_client_request_id IS NULL THEN RAISE EXCEPTION 'A sale retry key is required'; END IF;
  IF p_payment_received IS DISTINCT FROM TRUE THEN RAISE EXCEPTION 'Confirm that the customer payment was actually received'; END IF;
  IF p_payment_method NOT IN ('cash', 'mobile_money') THEN RAISE EXCEPTION 'Unsupported manual payment method'; END IF;
  IF p_payment_method <> 'mobile_money' AND mobile_reference IS NOT NULL THEN
    RAISE EXCEPTION 'A transaction reference is only accepted for Mobile Money';
  END IF;
  IF mobile_reference IS NOT NULL AND length(mobile_reference) > 160 THEN RAISE EXCEPTION 'Payment reference is too long'; END IF;
  IF NULLIF(BTRIM(p_holder_name), '') IS NULL THEN RAISE EXCEPTION 'Buyer name is required'; END IF;
  IF NULLIF(BTRIM(p_holder_email), '') IS NULL OR BTRIM(p_holder_email) !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' THEN
    RAISE EXCEPTION 'A valid buyer email is required';
  END IF;
  IF NULLIF(BTRIM(p_holder_phone), '') IS NULL THEN RAISE EXCEPTION 'Buyer phone is required'; END IF;
  IF p_quantity IS NULL OR p_quantity < 1 THEN RAISE EXCEPTION 'Choose a valid quantity'; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(auth.uid()::TEXT || p_client_request_id::TEXT, 0));
  SELECT s.order_id INTO existing_order_id FROM public.agent_sales s
  WHERE s.agent_user_id = auth.uid() AND s.client_request_id = p_client_request_id;
  IF existing_order_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.agent_sales s
      JOIN public.orders o ON o.id = s.order_id
      JOIN public.payment_attempts pa ON pa.order_id = o.id
      WHERE s.order_id = existing_order_id
        AND s.assignment_id = p_assignment_id
        AND pa.provider = 'manual'
        AND pa.method = p_payment_method
        AND pa.provider_reference IS NOT DISTINCT FROM mobile_reference
        AND lower(o.holder_email) = lower(BTRIM(p_holder_email))
        AND BTRIM(o.holder_name) = BTRIM(p_holder_name)
        AND BTRIM(o.holder_phone) = BTRIM(p_holder_phone)
        AND pa.manual_audit_metadata ->> 'ticket_tier_id' = p_ticket_tier_id::TEXT
        AND (pa.manual_audit_metadata ->> 'quantity')::INTEGER = p_quantity
    ) INTO existing_request_matches;
    IF NOT existing_request_matches THEN
      RAISE EXCEPTION 'This sale retry key was already used for a different request';
    END IF;
    SELECT o.total, COALESCE(SUM(oi.quantity), 0)::INTEGER INTO total_value, ticket_quantity
    FROM public.orders o LEFT JOIN public.order_items oi ON oi.order_id = o.id
    WHERE o.id = existing_order_id
    GROUP BY o.id;
    IF total_value IS NULL THEN RAISE EXCEPTION 'The previous sale request did not complete'; END IF;
    RETURN QUERY SELECT existing_order_id, total_value, 'BIF'::TEXT, ticket_quantity;
    RETURN;
  END IF;

  SELECT * INTO assignment_row FROM public.agent_assignments a
  WHERE a.id = p_assignment_id AND a.user_id = auth.uid() AND a.status = 'active'
    AND a.can_sell = TRUE AND a.starts_at <= NOW()
    AND (a.ends_at IS NULL OR a.ends_at > NOW())
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active sales assignment required'; END IF;
  IF NOT public.is_approved_organizer(assignment_row.organizer_id) THEN RAISE EXCEPTION 'This organization is not currently approved'; END IF;

  SELECT * INTO event_row FROM public.events e
  WHERE e.id = assignment_row.event_id AND e.organizer_id = assignment_row.organizer_id
  FOR SHARE;
  IF NOT FOUND OR event_row.status <> 'published'
    OR (COALESCE(event_row.end_date, event_row.date) + COALESCE(event_row.end_time, event_row.time, '23:59:59')::TIME) < NOW() THEN
    RAISE EXCEPTION 'This event is not available for sale';
  END IF;
  SELECT * INTO settings_row FROM public.platform_settings WHERE id = TRUE;
  IF NOT FOUND OR NOT settings_row.ticket_sales_enabled THEN RAISE EXCEPTION 'Ticket sales are currently paused'; END IF;

  SELECT * INTO tier_row FROM public.ticket_tiers t
  WHERE t.id = p_ticket_tier_id AND t.event_id = assignment_row.event_id
  FOR UPDATE;
  IF NOT FOUND OR (NOT assignment_row.allow_all_ticket_types AND NOT (p_ticket_tier_id = ANY(assignment_row.ticket_tier_ids))) THEN
    RAISE EXCEPTION 'Ticket type is not assigned';
  END IF;
  IF tier_row.expires_at IS NOT NULL AND tier_row.expires_at < CURRENT_DATE THEN RAISE EXCEPTION 'Ticket tier has expired'; END IF;

  unit_count := GREATEST(1, COALESCE(tier_row.group_size, 1));
  ticket_quantity := p_quantity * unit_count;
  IF settings_row.max_tickets_per_order IS NOT NULL AND ticket_quantity > settings_row.max_tickets_per_order THEN
    RAISE EXCEPTION 'The maximum ticket quantity per order is %', settings_row.max_tickets_per_order;
  END IF;
  IF tier_row.sold + ticket_quantity > tier_row.quantity THEN RAISE EXCEPTION 'Ticket inventory limit exceeded'; END IF;
  SELECT COALESCE(SUM(s.quantity), 0)::INTEGER INTO sold_count
  FROM public.agent_sales s WHERE s.assignment_id = assignment_row.id AND s.status IN ('awaiting_payment', 'paid');
  IF assignment_row.ticket_limit IS NOT NULL AND sold_count + ticket_quantity > assignment_row.ticket_limit THEN RAISE EXCEPTION 'Agent ticket limit exceeded'; END IF;
  SELECT COUNT(*)::INTEGER INTO sold_sales_count
  FROM public.agent_sales s WHERE s.assignment_id = assignment_row.id AND s.status IN ('awaiting_payment', 'paid');
  IF assignment_row.sales_limit IS NOT NULL AND sold_sales_count + 1 > assignment_row.sales_limit THEN RAISE EXCEPTION 'Agent sales limit exceeded'; END IF;

  subtotal_value := tier_row.price * p_quantity;
  IF subtotal_value <= 0 THEN RAISE EXCEPTION 'Manual agent sales require a positive payment amount'; END IF;
  fee_value := ROUND(subtotal_value * CASE
    WHEN tier_row.price <= 0 THEN settings_row.service_fee_free_percent
    WHEN unit_count > 1 OR tier_row.name ILIKE '%table%' THEN settings_row.service_fee_table_percent
    WHEN tier_row.ticket_type = 'consumable' THEN settings_row.service_fee_consumable_percent
    ELSE settings_row.service_fee_percent END / 100.0)::INTEGER;
  -- Existing organizer-funded fee policy: the buyer pays ticket value only;
  -- the configured platform fee is retained from organizer proceeds.
  total_value := subtotal_value;
  IF total_value <= 0 THEN RAISE EXCEPTION 'Manual sale total must be positive'; END IF;

  SELECT p.id INTO buyer_user_id FROM public.profiles p
  JOIN auth.users u ON u.id = p.id AND u.email_confirmed_at IS NOT NULL
  WHERE lower(p.email) = lower(BTRIM(p_holder_email)) LIMIT 1;
  INSERT INTO public.orders (
    customer_id, event_id, organizer_id, agent_assignment_id, status,
    subtotal, service_fee, total, payment_method, holder_name, holder_email, holder_phone,
    payment_provider
  ) VALUES (
    COALESCE(buyer_user_id, auth.uid()), assignment_row.event_id, assignment_row.organizer_id,
    assignment_row.id, 'pending', subtotal_value, fee_value, total_value, p_payment_method,
    NULLIF(BTRIM(p_holder_name), ''), lower(BTRIM(p_holder_email)), NULLIF(BTRIM(p_holder_phone), ''), 'manual'
  ) RETURNING id INTO created_order_id;

  INSERT INTO public.order_items (order_id, ticket_tier_id, quantity, unit_price, total_price)
  VALUES (created_order_id, tier_row.id, ticket_quantity, tier_row.price, subtotal_value);
  INSERT INTO public.agent_sales (
    order_id, assignment_id, agent_user_id, organizer_id, quantity, payment_mode,
    client_request_id, commission_rate_snapshot
  ) VALUES (
    created_order_id, assignment_row.id, auth.uid(), assignment_row.organizer_id,
    ticket_quantity, p_payment_method, p_client_request_id, assignment_row.commission_rate
  );

  INSERT INTO public.payment_attempts (
    order_id, provider, provider_reference, method, amount, currency, status,
    manual_collected_by, manual_collected_at, manual_audit_metadata
  ) VALUES (
    created_order_id, 'manual', mobile_reference, p_payment_method, total_value, 'BIF', 'succeeded',
    auth.uid(), NOW(), jsonb_build_object(
      'workflow', 'agent_assisted_manual_sale', 'assignment_id', assignment_row.id,
      'event_id', assignment_row.event_id, 'ticket_tier_id', tier_row.id,
      'quantity', p_quantity, 'ticket_count', ticket_quantity,
      'payment_received_confirmed', TRUE
    )
  ) RETURNING id INTO payment_attempt_id;

  UPDATE public.orders SET
    status = 'confirmed',
    payment_reference = COALESCE(mobile_reference, 'manual-' || created_order_id::TEXT)
  WHERE id = created_order_id;

  -- Locking the tier above serializes the final ticket. This issuance is in the
  -- same transaction as the successful payment record, order, sale, and triggers.
  FOR item_row IN
    SELECT oi.ticket_tier_id, oi.quantity
    FROM public.order_items oi WHERE oi.order_id = created_order_id
  LOOP
    holder_index := 0;
    WHILE holder_index < item_row.quantity LOOP
      INSERT INTO public.tickets (
        order_id, ticket_tier_id, event_id, holder_name, holder_email, holder_phone, status
      ) VALUES (
        created_order_id, item_row.ticket_tier_id, event_row.id,
        NULLIF(BTRIM(p_holder_name), ''), lower(BTRIM(p_holder_email)), NULLIF(BTRIM(p_holder_phone), ''), 'valid'
      );
      holder_index := holder_index + 1;
    END LOOP;
    UPDATE public.ticket_tiers SET sold = sold + item_row.quantity WHERE id = item_row.ticket_tier_id;
  END LOOP;

  INSERT INTO public.agent_access_audit (actor_user_id, organizer_id, assignment_id, action, metadata)
  VALUES (auth.uid(), assignment_row.organizer_id, assignment_row.id, 'agent_manual_sale_confirmed',
    jsonb_build_object(
      'order_id', created_order_id, 'payment_attempt_id', payment_attempt_id,
      'event_id', event_row.id, 'ticket_tier_id', tier_row.id,
      'quantity', p_quantity, 'ticket_count', ticket_quantity,
      'amount', total_value, 'currency', 'BIF', 'payment_method', p_payment_method,
      'payment_reference_present', mobile_reference IS NOT NULL
    )
  );

  RETURN QUERY SELECT created_order_id, total_value, 'BIF'::TEXT, ticket_quantity;
END;
$$;

-- Stop creating new gateway-dependent agent orders. Historical orders and
-- provider/payment APIs for attendee checkout remain untouched.
REVOKE ALL ON FUNCTION public.create_agent_sale_idempotent(UUID, UUID, INTEGER, TEXT, TEXT, TEXT, TEXT, UUID)
  FROM PUBLIC, anon, authenticated;

-- Guest buyers initially receive tickets through the submitted email. Once they
-- create/sign into a verified QPassa account with that same email, allow them to
-- claim the matching manual-sale orders from the agent's temporary ownership.
CREATE OR REPLACE FUNCTION public.claim_my_agent_manual_tickets()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  verified_email TEXT;
  claimed_order RECORD;
  claimed_count INTEGER := 0;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT lower(u.email) INTO verified_email FROM auth.users u
  WHERE u.id = auth.uid() AND u.email_confirmed_at IS NOT NULL;
  IF verified_email IS NULL THEN RAISE EXCEPTION 'Verify your email address before claiming tickets'; END IF;

  FOR claimed_order IN
    WITH claimed AS (
      UPDATE public.orders o
      SET customer_id = auth.uid()
      FROM public.agent_sales s
      WHERE s.order_id = o.id AND s.agent_user_id = o.customer_id
        AND o.agent_assignment_id = s.assignment_id
        AND o.payment_provider = 'manual' AND o.status = 'confirmed'
        AND s.status = 'paid' AND lower(o.holder_email) = verified_email
      RETURNING o.id, o.organizer_id
    )
    SELECT id, organizer_id FROM claimed
  LOOP
    claimed_count := claimed_count + 1;
    INSERT INTO public.agent_access_audit (actor_user_id, organizer_id, action, metadata)
    VALUES (auth.uid(), claimed_order.organizer_id, 'agent_manual_tickets_claimed',
      jsonb_build_object('order_id', claimed_order.id));
  END LOOP;
  RETURN claimed_count;
END;
$$;

-- Reconciliation reports separate agent-reported receipts from organizer-confirmed
-- handovers. A confirmed sale does not imply the cash has reached the organizer.
CREATE OR REPLACE FUNCTION public.get_agent_cash_reconciliation(p_organizer_id UUID)
RETURNS TABLE (
  event_id UUID, event_title TEXT, agent_user_id UUID, agent_name TEXT,
  cash_collected INTEGER, cash_handed_over INTEGER, discrepancy INTEGER
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.can_manage_organizer_agents(p_organizer_id) THEN RAISE EXCEPTION 'Agent management permission required'; END IF;
  RETURN QUERY
  WITH collected AS (
    SELECT o.event_id, s.agent_user_id, SUM(pa.amount)::INTEGER AS amount
    FROM public.payment_attempts pa
    JOIN public.orders o ON o.id = pa.order_id
    JOIN public.agent_sales s ON s.order_id = o.id
    WHERE o.organizer_id = p_organizer_id AND o.status = 'confirmed'
      AND s.status = 'paid' AND pa.provider = 'manual' AND pa.method = 'cash' AND pa.status = 'succeeded'
    GROUP BY o.event_id, s.agent_user_id
  ), handed AS (
    SELECT h.event_id, h.agent_user_id, SUM(h.amount)::INTEGER AS amount
    FROM public.agent_cash_handovers h WHERE h.organizer_id = p_organizer_id
    GROUP BY h.event_id, h.agent_user_id
  ), scopes AS (
    SELECT event_id, agent_user_id FROM collected
    UNION SELECT event_id, agent_user_id FROM handed
  )
  SELECT scopes.event_id, e.title, scopes.agent_user_id,
    COALESCE(NULLIF(BTRIM(p.full_name), ''), p.email, 'Agent'),
    COALESCE(collected.amount, 0), COALESCE(handed.amount, 0),
    COALESCE(collected.amount, 0) - COALESCE(handed.amount, 0)
  FROM scopes
  JOIN public.events e ON e.id = scopes.event_id AND e.organizer_id = p_organizer_id
  JOIN public.profiles p ON p.id = scopes.agent_user_id
  LEFT JOIN collected ON collected.event_id = scopes.event_id AND collected.agent_user_id = scopes.agent_user_id
  LEFT JOIN handed ON handed.event_id = scopes.event_id AND handed.agent_user_id = scopes.agent_user_id
  ORDER BY e.title, p.full_name;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_agent_cash_handover(
  p_organizer_id UUID,
  p_event_id UUID,
  p_agent_user_id UUID,
  p_amount INTEGER,
  p_client_request_id UUID,
  p_reference TEXT DEFAULT NULL,
  p_note TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  collected_amount INTEGER;
  handed_amount INTEGER;
  handover_id UUID;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.can_manage_organizer_agents(p_organizer_id) THEN RAISE EXCEPTION 'Agent management permission required'; END IF;
  IF p_amount IS NULL OR p_amount < 1 THEN RAISE EXCEPTION 'Handover amount must be a positive whole number'; END IF;
  IF p_client_request_id IS NULL THEN RAISE EXCEPTION 'A handover retry key is required'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.events e WHERE e.id = p_event_id AND e.organizer_id = p_organizer_id) THEN
    RAISE EXCEPTION 'Event does not belong to this organization';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.agent_sales s
    WHERE s.organizer_id = p_organizer_id AND s.agent_user_id = p_agent_user_id
      AND EXISTS (SELECT 1 FROM public.orders o WHERE o.id = s.order_id AND o.event_id = p_event_id)
  ) THEN RAISE EXCEPTION 'Agent has no sales for this event'; END IF;
  IF length(COALESCE(p_reference, '')) > 160 OR length(COALESCE(p_note, '')) > 1000 THEN RAISE EXCEPTION 'Handover reference or note is too long'; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    p_organizer_id::TEXT || p_event_id::TEXT || p_agent_user_id::TEXT, 1
  ));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    p_organizer_id::TEXT || p_client_request_id::TEXT, 2
  ));
  SELECT h.id INTO handover_id FROM public.agent_cash_handovers h
  WHERE h.organizer_id = p_organizer_id AND h.client_request_id = p_client_request_id;
  IF handover_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.agent_cash_handovers h
      WHERE h.id = handover_id AND h.event_id = p_event_id
        AND h.agent_user_id = p_agent_user_id AND h.amount = p_amount
    ) THEN RAISE EXCEPTION 'This handover retry key was already used for a different request'; END IF;
    RETURN handover_id;
  END IF;
  SELECT COALESCE(SUM(pa.amount), 0)::INTEGER INTO collected_amount
  FROM public.payment_attempts pa
  JOIN public.orders o ON o.id = pa.order_id
  JOIN public.agent_sales s ON s.order_id = o.id
  WHERE o.organizer_id = p_organizer_id AND o.event_id = p_event_id
    AND s.agent_user_id = p_agent_user_id AND o.status = 'confirmed' AND s.status = 'paid'
    AND pa.provider = 'manual' AND pa.method = 'cash' AND pa.status = 'succeeded';
  SELECT COALESCE(SUM(h.amount), 0)::INTEGER INTO handed_amount
  FROM public.agent_cash_handovers h
  WHERE h.organizer_id = p_organizer_id AND h.event_id = p_event_id AND h.agent_user_id = p_agent_user_id;
  IF p_amount > collected_amount - handed_amount THEN RAISE EXCEPTION 'Handover exceeds the outstanding cash balance'; END IF;

  INSERT INTO public.agent_cash_handovers (
    organizer_id, event_id, agent_user_id, amount, client_request_id, reference, note, recorded_by
  ) VALUES (
    p_organizer_id, p_event_id, p_agent_user_id, p_amount, p_client_request_id,
    NULLIF(BTRIM(p_reference), ''), NULLIF(BTRIM(p_note), ''), auth.uid()
  ) RETURNING id INTO handover_id;
  INSERT INTO public.agent_access_audit (actor_user_id, organizer_id, action, metadata)
  VALUES (auth.uid(), p_organizer_id, 'agent_cash_handover_recorded', jsonb_build_object(
    'handover_id', handover_id, 'client_request_id', p_client_request_id,
    'event_id', p_event_id, 'agent_user_id', p_agent_user_id,
    'amount', p_amount, 'currency', 'BIF', 'reference_present', NULLIF(BTRIM(p_reference), '') IS NOT NULL
  ));
  RETURN handover_id;
END;
$$;

REVOKE ALL ON FUNCTION public.quote_agent_manual_sale(UUID, UUID, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.quote_agent_manual_sale(UUID, UUID, INTEGER) TO authenticated;
REVOKE ALL ON FUNCTION public.record_agent_manual_sale(UUID, UUID, INTEGER, TEXT, TEXT, TEXT, TEXT, BOOLEAN, UUID, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_agent_manual_sale(UUID, UUID, INTEGER, TEXT, TEXT, TEXT, TEXT, BOOLEAN, UUID, TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.claim_my_agent_manual_tickets() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_my_agent_manual_tickets() TO authenticated;
REVOKE ALL ON FUNCTION public.get_agent_cash_reconciliation(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_agent_cash_reconciliation(UUID) TO authenticated;
REVOKE ALL ON FUNCTION public.record_agent_cash_handover(UUID, UUID, UUID, INTEGER, UUID, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_agent_cash_handover(UUID, UUID, UUID, INTEGER, UUID, TEXT, TEXT) TO authenticated;
