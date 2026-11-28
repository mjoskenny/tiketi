-- QPassa Phase 7: refund-aware agent commission reversals.
-- Depends on migrations 060, 066, 090, 093, and 094. Additive only; preserve
-- original commissions and append refund-attributed reversal rows to the ledger.

ALTER TABLE public.commission_ledger
  ADD COLUMN IF NOT EXISTS refund_request_id UUID REFERENCES public.refund_requests(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS refund_transaction_id UUID REFERENCES public.transactions(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS refund_reference TEXT,
  ADD COLUMN IF NOT EXISTS refunded_ticket_quantity INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS cumulative_refunded_ticket_quantity INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS sale_amount_snapshot INTEGER,
  ADD COLUMN IF NOT EXISTS commission_amount_snapshot INTEGER,
  ADD COLUMN IF NOT EXISTS commission_rate_snapshot NUMERIC(5,2),
  ADD COLUMN IF NOT EXISTS actor_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS refund_processed_at TIMESTAMPTZ;

ALTER TABLE public.commission_ledger
  DROP CONSTRAINT IF EXISTS commission_ledger_refunded_ticket_quantity_check,
  ADD CONSTRAINT commission_ledger_refunded_ticket_quantity_check
    CHECK (refunded_ticket_quantity >= 0 AND cumulative_refunded_ticket_quantity >= refunded_ticket_quantity);

CREATE UNIQUE INDEX IF NOT EXISTS commission_ledger_refund_request_unique
  ON public.commission_ledger (refund_request_id)
  WHERE refund_request_id IS NOT NULL;

-- Keep client mutations on refund/commission records behind controlled RPCs.
-- SECURITY DEFINER refund and payment functions continue to write transactionally.
REVOKE INSERT, UPDATE, DELETE ON TABLE public.refund_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.refund_requests TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.commissions FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.commissions TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.commission_ledger FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.commission_ledger TO authenticated;
GRANT SELECT ON TABLE public.commission_ledger TO authenticated;

DROP POLICY IF EXISTS "commission_ledger_organizer_read" ON public.commission_ledger;
CREATE POLICY "commission_ledger_organizer_read" ON public.commission_ledger
FOR SELECT TO authenticated
USING (EXISTS (
  SELECT 1 FROM public.organizers o
  WHERE o.id = commission_ledger.organizer_id AND o.user_id = auth.uid()
));
DROP POLICY IF EXISTS "commission_ledger_admin_read" ON public.commission_ledger;
CREATE POLICY "commission_ledger_admin_read" ON public.commission_ledger
FOR SELECT TO authenticated
USING (public.is_platform_admin());

-- Apply the commission slice for one successfully processed ticket refund.
-- The cumulative ticket count and commission row lock serialize simultaneous
-- refunds on the same sale. Amounts are apportioned from the original stored
-- commission amount, never from the current assignment rate.
CREATE OR REPLACE FUNCTION public.apply_agent_commission_refund(p_refund_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  refund_row public.refund_requests%ROWTYPE;
  sale_row public.agent_sales%ROWTYPE;
  order_subtotal INTEGER;
  ticket_tier UUID;
  commission_row public.commissions%ROWTYPE;
  refunded_ticket_count INTEGER;
  already_reversed INTEGER;
  target_reversed INTEGER;
  reversal_amount INTEGER;
  refund_transaction_id UUID;
  refund_reference_value TEXT;
BEGIN
  SELECT * INTO refund_row
  FROM public.refund_requests rr
  WHERE rr.id = p_refund_request_id AND rr.status = 'processed';
  IF NOT FOUND THEN RAISE EXCEPTION 'Only processed refund requests can reverse agent commissions'; END IF;

  SELECT * INTO sale_row
  FROM public.agent_sales s
  WHERE s.order_id = refund_row.order_id;
  IF NOT FOUND THEN RETURN; END IF; -- Ordinary attendee orders have no agent commission.
  IF refund_row.ticket_id IS NULL THEN
    RAISE EXCEPTION 'Processed agent-sale refunds require a ticket reference for commission allocation';
  END IF;
  IF sale_row.quantity IS NULL OR sale_row.quantity < 1 THEN
    RAISE EXCEPTION 'Agent sale has no valid original ticket quantity';
  END IF;

  -- Match the wallet/payout locks so a payout cannot race a refund reversal.
  PERFORM pg_advisory_xact_lock(hashtextextended(sale_row.agent_user_id::TEXT, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended(sale_row.organizer_id::TEXT, 0));

  SELECT o.subtotal INTO order_subtotal
  FROM public.orders o
  WHERE o.id = refund_row.order_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Refund order is unavailable'; END IF;

  SELECT t.ticket_tier_id INTO ticket_tier
  FROM public.tickets t
  WHERE t.id = refund_row.ticket_id AND t.order_id = refund_row.order_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Refund ticket does not belong to the agent sale order'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.order_items oi
    WHERE oi.order_id = refund_row.order_id AND oi.ticket_tier_id = ticket_tier
  ) THEN RAISE EXCEPTION 'Refund ticket tier is missing from its original order'; END IF;
  IF (SELECT COALESCE(SUM(oi.quantity), 0)::INTEGER
      FROM public.order_items oi WHERE oi.order_id = refund_row.order_id) <> sale_row.quantity THEN
    RAISE EXCEPTION 'Agent sale quantity does not match the original order items';
  END IF;

  SELECT * INTO commission_row
  FROM public.commissions c
  WHERE c.sale_id = sale_row.id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Original agent commission is missing'; END IF;

  -- A historical refund may have been approved and processed before this migration.
  -- Count only refunds through this request's processing position for ordered backfill.
  SELECT COUNT(DISTINCT rr.ticket_id)::INTEGER INTO refunded_ticket_count
  FROM public.refund_requests rr
  WHERE rr.order_id = refund_row.order_id
    AND rr.status = 'processed'
    AND rr.ticket_id IS NOT NULL
    AND (COALESCE(rr.reviewed_at, rr.updated_at, rr.created_at), rr.id)
      <= (COALESCE(refund_row.reviewed_at, refund_row.updated_at, refund_row.created_at), refund_row.id);
  refunded_ticket_count := LEAST(refunded_ticket_count, sale_row.quantity);

  SELECT LEAST(commission_row.amount, GREATEST(0, COALESCE(-SUM(cl.amount), 0)))::INTEGER
  INTO already_reversed
  FROM public.commission_ledger cl
  WHERE cl.commission_id = commission_row.id AND cl.entry_type = 'reversal' AND cl.amount < 0;

  target_reversed := ROUND(
    commission_row.amount::NUMERIC * refunded_ticket_count::NUMERIC / sale_row.quantity::NUMERIC
  )::INTEGER;
  target_reversed := LEAST(commission_row.amount, GREATEST(0, target_reversed));
  reversal_amount := GREATEST(0, target_reversed - already_reversed);
  refund_reference_value := 'refund-' || refund_row.id::TEXT;

  SELECT tx.id INTO refund_transaction_id
  FROM public.transactions tx
  WHERE tx.type = 'refund' AND tx.reference = refund_reference_value
  ORDER BY tx.created_at DESC
  LIMIT 1;

  INSERT INTO public.commission_ledger (
    agent_user_id, organizer_id, commission_id, entry_type, amount, idempotency_key,
    refund_request_id, refund_transaction_id, refund_reference,
    refunded_ticket_quantity, cumulative_refunded_ticket_quantity,
    sale_amount_snapshot, commission_amount_snapshot, commission_rate_snapshot,
    actor_user_id, refund_processed_at, created_at
  ) VALUES (
    sale_row.agent_user_id, sale_row.organizer_id, commission_row.id, 'reversal', -reversal_amount,
    'agent-commission-refund:' || refund_row.id::TEXT,
    refund_row.id, refund_transaction_id, refund_reference_value,
    1, refunded_ticket_count,
    order_subtotal, commission_row.amount, commission_row.rate,
    refund_row.reviewed_by, COALESCE(refund_row.reviewed_at, refund_row.updated_at, NOW()),
    COALESCE(refund_row.reviewed_at, refund_row.updated_at, NOW())
  ) ON CONFLICT (idempotency_key) DO NOTHING;

  IF refunded_ticket_count >= sale_row.quantity THEN
    UPDATE public.agent_sales SET status = 'refunded' WHERE id = sale_row.id AND status = 'paid';
  END IF;
  IF already_reversed + reversal_amount >= commission_row.amount AND commission_row.amount > 0 THEN
    UPDATE public.commissions SET status = 'reversed' WHERE id = commission_row.id AND status <> 'reversed';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.apply_agent_commission_refund(UUID) FROM PUBLIC, anon, authenticated;

-- Reuse the existing successful-refund transaction trigger. The organizer refund
-- transaction and agent commission reversal commit or roll back together.
CREATE OR REPLACE FUNCTION public.record_processed_refund_transaction()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  refund_amount INTEGER;
  refund_reference_value TEXT;
BEGIN
  IF NEW.status <> 'processed' OR OLD.status IS NOT DISTINCT FROM NEW.status THEN
    RETURN NEW;
  END IF;

  refund_reference_value := 'refund-' || NEW.id::TEXT;
  SELECT oi.unit_price INTO refund_amount
  FROM public.tickets t
  JOIN public.order_items oi
    ON oi.order_id = NEW.order_id AND oi.ticket_tier_id = t.ticket_tier_id
  WHERE t.id = NEW.ticket_id AND t.order_id = NEW.order_id
  LIMIT 1;

  IF COALESCE(refund_amount, 0) > 0 THEN
    INSERT INTO public.transactions (order_id, organizer_id, type, amount, currency, status, reference)
    SELECT NEW.order_id, NEW.organizer_id, 'refund', refund_amount, 'BIF', 'completed', refund_reference_value
    WHERE NOT EXISTS (
      SELECT 1 FROM public.transactions WHERE type = 'refund' AND reference = refund_reference_value
    );
  END IF;

  IF EXISTS (SELECT 1 FROM public.agent_sales s WHERE s.order_id = NEW.order_id) THEN
    PERFORM public.apply_agent_commission_refund(NEW.id);
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.record_processed_refund_transaction() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS record_processed_refund_transaction_on_request ON public.refund_requests;
CREATE TRIGGER record_processed_refund_transaction_on_request
AFTER UPDATE OF status ON public.refund_requests
FOR EACH ROW EXECUTE FUNCTION public.record_processed_refund_transaction();

-- Bring any previously processed agent refunds through the same idempotent
-- helper, in processing order. Existing transaction and commission rows remain.
DO $$
DECLARE
  refund_row RECORD;
BEGIN
  FOR refund_row IN
    SELECT rr.id
    FROM public.refund_requests rr
    JOIN public.agent_sales s ON s.order_id = rr.order_id
    WHERE rr.status = 'processed' AND rr.ticket_id IS NOT NULL
    ORDER BY COALESCE(rr.reviewed_at, rr.updated_at, rr.created_at), rr.id
  LOOP
    PERFORM public.apply_agent_commission_refund(refund_row.id);
  END LOOP;
END;
$$;

-- Keep the existing order-status full-reversal path, but only reverse the
-- un-reversed remainder after any ticket-level refund entries.
CREATE OR REPLACE FUNCTION public.record_agent_sale_after_payment()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  sale_row public.agent_sales%ROWTYPE;
  assignment_rate NUMERIC(5,2);
  commission_amount INTEGER;
  commission_row public.commissions%ROWTYPE;
  reversed_amount INTEGER;
  remaining_amount INTEGER;
BEGIN
  IF NEW.agent_assignment_id IS NULL THEN RETURN NEW; END IF;
  SELECT * INTO sale_row FROM public.agent_sales s WHERE s.order_id = NEW.id FOR UPDATE;
  IF NOT FOUND THEN RETURN NEW; END IF;

  IF NEW.status = 'confirmed' AND OLD.status IS DISTINCT FROM NEW.status THEN
    IF sale_row.status <> 'paid' THEN
      assignment_rate := COALESCE(sale_row.commission_rate_snapshot, (
        SELECT a.commission_rate FROM public.agent_assignments a WHERE a.id = sale_row.assignment_id
      ));
      IF assignment_rate IS NULL THEN RAISE EXCEPTION 'Agent commission rate is unavailable'; END IF;
      commission_amount := ROUND(NEW.subtotal * assignment_rate / 100.0)::INTEGER;
      UPDATE public.agent_sales SET status = 'paid', paid_at = COALESCE(paid_at, NOW()) WHERE id = sale_row.id;
      INSERT INTO public.commissions (sale_id, assignment_id, agent_user_id, organizer_id, rate, amount)
      VALUES (sale_row.id, sale_row.assignment_id, sale_row.agent_user_id, sale_row.organizer_id, assignment_rate, commission_amount)
      ON CONFLICT (sale_id) DO NOTHING;
      SELECT * INTO commission_row FROM public.commissions c WHERE c.sale_id = sale_row.id;
      INSERT INTO public.commission_ledger (agent_user_id, organizer_id, commission_id, entry_type, amount, idempotency_key)
      VALUES (commission_row.agent_user_id, commission_row.organizer_id, commission_row.id, 'commission', commission_row.amount,
        'agent-commission:' || sale_row.id::TEXT)
      ON CONFLICT (idempotency_key) DO NOTHING;
      INSERT INTO public.notifications (user_id, organizer_id, type, title, body)
      VALUES (sale_row.agent_user_id, sale_row.organizer_id, 'payment', 'Agent sale completed', 'Your agent sale has been paid and your commission is pending.')
      ON CONFLICT DO NOTHING;
    END IF;
  ELSIF NEW.status IN ('refunded', 'cancelled') AND OLD.status IS DISTINCT FROM NEW.status THEN
    UPDATE public.agent_sales
    SET status = CASE WHEN NEW.status = 'refunded' THEN 'refunded' ELSE 'cancelled' END
    WHERE id = sale_row.id AND status IN ('awaiting_payment', 'paid');
    IF sale_row.status = 'paid' THEN
      PERFORM pg_advisory_xact_lock(hashtextextended(sale_row.agent_user_id::TEXT, 0));
      PERFORM pg_advisory_xact_lock(hashtextextended(sale_row.organizer_id::TEXT, 0));
      SELECT * INTO commission_row FROM public.commissions c WHERE c.sale_id = sale_row.id FOR UPDATE;
      IF FOUND THEN
        SELECT LEAST(commission_row.amount, GREATEST(0, COALESCE(-SUM(cl.amount), 0)))::INTEGER
        INTO reversed_amount
        FROM public.commission_ledger cl
        WHERE cl.commission_id = commission_row.id AND cl.entry_type = 'reversal' AND cl.amount < 0;
        remaining_amount := GREATEST(0, commission_row.amount - COALESCE(reversed_amount, 0));
        IF remaining_amount > 0 THEN
          INSERT INTO public.commission_ledger (agent_user_id, organizer_id, commission_id, entry_type, amount, idempotency_key)
          VALUES (commission_row.agent_user_id, commission_row.organizer_id, commission_row.id, 'reversal', -remaining_amount,
            'agent-commission-reversal:' || sale_row.id::TEXT)
          ON CONFLICT (idempotency_key) DO NOTHING;
        END IF;
        UPDATE public.commissions SET status = 'reversed' WHERE id = commission_row.id AND status <> 'reversed';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.record_agent_sale_after_payment() FROM PUBLIC, anon, authenticated;

-- Organizer and agent withdrawal checks must subtract ledgered partial reversals
-- while commissions.amount remains the immutable original amount.
CREATE OR REPLACE FUNCTION public.request_agent_withdrawal(
  p_amount INTEGER,
  p_payment_method TEXT,
  p_payment_reference TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  withdrawal_id UUID;
  available_balance INTEGER;
  outstanding_amount INTEGER;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'You must be signed in'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'Withdrawal amount must be greater than zero'; END IF;
  IF p_payment_method NOT IN ('mobile_money', 'bank') THEN RAISE EXCEPTION 'Invalid payment method'; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(auth.uid()::TEXT, 0));
  PERFORM public.release_matured_agent_commissions();

  SELECT COALESCE(SUM(GREATEST(0, c.amount + COALESCE(r.reversed_amount, 0))), 0)::INTEGER
  INTO available_balance
  FROM public.commissions c
  LEFT JOIN (
    SELECT cl.commission_id, SUM(cl.amount)::INTEGER AS reversed_amount
    FROM public.commission_ledger cl
    WHERE cl.entry_type = 'reversal' AND cl.amount < 0
    GROUP BY cl.commission_id
  ) r ON r.commission_id = c.id
  WHERE c.agent_user_id = auth.uid() AND c.status = 'available';

  SELECT COALESCE(SUM(amount), 0)::INTEGER INTO outstanding_amount
  FROM public.agent_withdrawals
  WHERE agent_user_id = auth.uid() AND status IN ('requested', 'processing');
  IF p_amount > available_balance - outstanding_amount THEN
    RAISE EXCEPTION 'Withdrawal amount exceeds available commission balance';
  END IF;

  INSERT INTO public.agent_withdrawals (agent_user_id, amount, payment_method, payment_reference, status)
  VALUES (auth.uid(), p_amount, p_payment_method, NULLIF(TRIM(p_payment_reference), ''), 'requested')
  RETURNING id INTO withdrawal_id;
  RETURN withdrawal_id;
END;
$$;
REVOKE ALL ON FUNCTION public.request_agent_withdrawal(INTEGER, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.request_agent_withdrawal(INTEGER, TEXT, TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.request_organizer_withdrawal(
  p_amount INTEGER,
  p_payment_method TEXT,
  p_payment_reference TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  organizer_row public.organizers%ROWTYPE;
  withdrawal_id UUID;
  ledger_balance INTEGER := 0;
  agent_commissions INTEGER := 0;
  available_balance INTEGER := 0;
  normalized_reference TEXT;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'You must be signed in'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'Withdrawal amount must be greater than zero'; END IF;
  IF p_payment_method NOT IN ('mobile_money', 'bank') THEN RAISE EXCEPTION 'Choose Mobile Money or bank transfer'; END IF;
  normalized_reference := NULLIF(TRIM(COALESCE(p_payment_reference, '')), '');
  IF normalized_reference IS NULL THEN RAISE EXCEPTION 'Enter the receiving phone number or bank account reference'; END IF;

  SELECT * INTO organizer_row FROM public.organizers WHERE user_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Only the organizer owner can request a withdrawal'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(organizer_row.id::TEXT, 0));

  SELECT COALESCE(SUM(CASE
    WHEN type = 'payment' AND status = 'completed' THEN amount
    WHEN type IN ('fee', 'refund') AND status = 'completed' THEN -amount
    WHEN type = 'payout' AND status IN ('pending', 'completed') THEN -amount
    ELSE 0 END), 0)::INTEGER
  INTO ledger_balance
  FROM public.transactions WHERE organizer_id = organizer_row.id;

  SELECT COALESCE(SUM(GREATEST(0, c.amount + COALESCE(r.reversed_amount, 0))), 0)::INTEGER
  INTO agent_commissions
  FROM public.commissions c
  LEFT JOIN (
    SELECT cl.commission_id, SUM(cl.amount)::INTEGER AS reversed_amount
    FROM public.commission_ledger cl
    WHERE cl.entry_type = 'reversal' AND cl.amount < 0
    GROUP BY cl.commission_id
  ) r ON r.commission_id = c.id
  WHERE c.organizer_id = organizer_row.id AND c.status IN ('pending', 'available', 'paid');

  available_balance := GREATEST(0, ledger_balance - agent_commissions);
  IF p_amount > available_balance THEN
    RAISE EXCEPTION 'Withdrawal amount exceeds your available balance of % BIF', available_balance;
  END IF;

  INSERT INTO public.organizer_withdrawals (organizer_id, requested_by, amount, payment_method, payment_reference, status)
  VALUES (organizer_row.id, auth.uid(), p_amount, p_payment_method, normalized_reference, 'requested')
  RETURNING id INTO withdrawal_id;
  INSERT INTO public.transactions (organizer_id, organizer_withdrawal_id, type, amount, currency, status, reference)
  VALUES (organizer_row.id, withdrawal_id, 'payout', p_amount, 'BIF', 'pending', 'withdrawal-' || withdrawal_id::TEXT);
  RETURN withdrawal_id;
END;
$$;
REVOKE ALL ON FUNCTION public.request_organizer_withdrawal(INTEGER, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.request_organizer_withdrawal(INTEGER, TEXT, TEXT) TO authenticated;

-- An agent with an order-management grant must not review or process their own sale's refund.
CREATE OR REPLACE FUNCTION public.review_ticket_refund(p_request_id UUID, p_status TEXT, p_note TEXT DEFAULT NULL)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  request_row public.refund_requests%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'You must be signed in'; END IF;
  IF p_status NOT IN ('approved', 'rejected') THEN RAISE EXCEPTION 'Invalid refund decision'; END IF;
  SELECT * INTO request_row FROM public.refund_requests WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Refund request not found'; END IF;
  IF EXISTS (SELECT 1 FROM public.agent_sales s WHERE s.order_id = request_row.order_id AND s.agent_user_id = auth.uid()) THEN
    RAISE EXCEPTION 'Agents cannot review their own sale refunds';
  END IF;
  IF NOT public.has_organizer_permission(request_row.organizer_id, 'orders') THEN RAISE EXCEPTION 'Refund review permission required'; END IF;
  IF request_row.status <> 'pending' THEN RAISE EXCEPTION 'This refund request has already been reviewed'; END IF;

  UPDATE public.refund_requests
  SET status = p_status, organizer_note = NULLIF(TRIM(p_note), ''), reviewed_by = auth.uid(), reviewed_at = NOW()
  WHERE id = p_request_id;
  INSERT INTO public.notifications (user_id, type, title, body, ticket_id)
  VALUES (
    request_row.customer_id, 'payment',
    CASE WHEN p_status = 'approved' THEN 'Refund request approved' ELSE 'Refund request declined' END,
    CASE WHEN p_status = 'approved' THEN 'The organizer approved your refund request. Tiketi support will complete the payment-provider step.' ELSE COALESCE(NULLIF(TRIM(p_note), ''), 'The organizer declined your refund request.') END,
    request_row.ticket_id
  ) ON CONFLICT DO NOTHING;
  RETURN TRUE;
END;
$$;
REVOKE ALL ON FUNCTION public.review_ticket_refund(UUID, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.review_ticket_refund(UUID, TEXT, TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_review_ticket_refund(
  p_request_id UUID,
  p_status TEXT,
  p_note TEXT DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  request_row public.refund_requests%ROWTYPE;
  normalized_note TEXT := NULLIF(BTRIM(COALESCE(p_note, '')), '');
BEGIN
  PERFORM public.require_platform_permission('orders.support');
  IF p_status NOT IN ('approved', 'rejected', 'processed') THEN RAISE EXCEPTION 'Choose approved, rejected, or processed'; END IF;
  SELECT * INTO request_row FROM public.refund_requests WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Refund request not found'; END IF;
  IF EXISTS (SELECT 1 FROM public.agent_sales s WHERE s.order_id = request_row.order_id AND s.agent_user_id = auth.uid()) THEN
    RAISE EXCEPTION 'Agents cannot review their own sale refunds';
  END IF;
  IF request_row.status = 'pending' AND p_status NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'Review the request before marking a refund processed';
  END IF;
  IF request_row.status = 'approved' AND p_status <> 'processed' THEN RAISE EXCEPTION 'An approved refund can only be marked processed'; END IF;
  IF request_row.status NOT IN ('pending', 'approved') THEN RAISE EXCEPTION 'This refund request has already been finalized'; END IF;
  IF p_status IN ('rejected', 'processed') AND normalized_note IS NULL THEN
    RAISE EXCEPTION 'Add a note explaining the refund decision or payment reference';
  END IF;

  UPDATE public.refund_requests
  SET status = p_status, organizer_note = normalized_note, reviewed_by = auth.uid(), reviewed_at = NOW(), updated_at = NOW()
  WHERE id = request_row.id;
  PERFORM public.record_platform_audit_event(
    'refund_request_reviewed', 'refund_request', p_request_id::TEXT,
    request_row.organizer_id, request_row.event_id,
    jsonb_build_object('previous_status', request_row.status, 'new_status', p_status, 'note', normalized_note)
  );
  INSERT INTO public.notifications (user_id, type, title, body, ticket_id)
  VALUES (
    request_row.customer_id, 'payment',
    CASE WHEN p_status = 'approved' THEN 'Refund request approved' WHEN p_status = 'processed' THEN 'Refund processed' ELSE 'Refund request declined' END,
    CASE WHEN p_status = 'approved' THEN 'Your refund request was approved and is awaiting payment processing.'
         WHEN p_status = 'processed' THEN 'Your refund has been processed. ' || normalized_note ELSE normalized_note END,
    request_row.ticket_id
  );
  RETURN TRUE;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_review_ticket_refund(UUID, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_review_ticket_refund(UUID, TEXT, TEXT) TO authenticated;
